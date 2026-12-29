package com.m5ham3ds.raven23.downloads

import android.content.Context
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.format.Formatter
import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.util.Clock
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSourceBitmapLoader
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.transformer.AssetLoader
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultAssetLoaderFactory
import androidx.media3.transformer.DefaultDecoderFactory
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.InAppMp4Muxer
import androidx.media3.transformer.InAppFragmentedMp4Muxer
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import java.io.File
import java.io.IOException
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors

internal const val OFFLINE_EXPORT_TIMEOUT_MS = 30L * 60L * 1000L

/**
 * Cache-only export intentionally waits between downloaded spans. Transformer’s
 * default muxer-sample timeout treats these expected cache gaps as a dead
 * pipeline. Keep the explicit application watchdog above, but remove that
 * shorter per-sample timeout for this offline cache reader.
 */
internal fun offlineExportMaxDelayBetweenMuxerSamplesUs(): Long = C.TIME_UNSET

internal enum class OfflineExportRecoveryDecision {
    WAIT_FOR_SOURCE,
    FINALIZE_STAGED_EXPORT,
    REBUILD_FROM_COMPLETED_CACHE,
    FAIL,
}

internal fun shouldWaitForOfflineExportRecovery(downloadState: Int): Boolean =
    downloadState in setOf(
        Download.STATE_QUEUED,
        Download.STATE_STOPPED,
        Download.STATE_DOWNLOADING,
        Download.STATE_RESTARTING,
    )

internal fun offlineExportRecoveryDecision(
    downloadState: Int,
    stagedExportIsComplete: Boolean,
): OfflineExportRecoveryDecision = when {
    shouldWaitForOfflineExportRecovery(downloadState) ->
        OfflineExportRecoveryDecision.WAIT_FOR_SOURCE
    downloadState == Download.STATE_COMPLETED && stagedExportIsComplete ->
        OfflineExportRecoveryDecision.FINALIZE_STAGED_EXPORT
    downloadState == Download.STATE_COMPLETED ->
        OfflineExportRecoveryDecision.REBUILD_FROM_COMPLETED_CACHE
    else -> OfflineExportRecoveryDecision.FAIL
}


internal enum class OfflineExportCompletionDecision {
    WAIT_FOR_DOWNLOAD,
    FINALIZE_STAGED_EXPORT,
    FAIL_WITHOUT_STAGED_EXPORT,
}

internal fun offlineExportCompletionDecision(
    downloadState: Int,
    hasStagedExport: Boolean,
): OfflineExportCompletionDecision = when {
    downloadState != Download.STATE_COMPLETED ->
        OfflineExportCompletionDecision.WAIT_FOR_DOWNLOAD
    hasStagedExport -> OfflineExportCompletionDecision.FINALIZE_STAGED_EXPORT
    else -> OfflineExportCompletionDecision.FAIL_WITHOUT_STAGED_EXPORT
}


internal fun isOfflineExportTimedOut(
    startedAtMs: Long,
    nowMs: Long,
    timeoutMs: Long,
): Boolean =
    timeoutMs > 0L &&
        nowMs >= startedAtMs &&
        nowMs - startedAtMs >= timeoutMs

internal fun isOfflineExportDurationComplete(
    actualDurationMs: Long,
    expectedDurationMs: Long,
): Boolean {
    // A readable container cannot prove completeness without a trusted runtime.
    if (actualDurationMs <= 0L || expectedDurationMs <= 0L) return false
    val minimumDurationMs = maxOf(
        (expectedDurationMs * 0.90).toLong(),
        expectedDurationMs - 2L * 60L * 1000L,
    )
    return actualDurationMs >= minimumDurationMs
}

internal fun isOfflineExportTrackSetComplete(
    hasVideo: Boolean,
    hasAudio: Boolean,
): Boolean = hasVideo && hasAudio

internal fun canFinalizeOfflineExport(downloadState: Int): Boolean =
    downloadState == Download.STATE_COMPLETED

internal fun canPrepareOfflineVideo(state: Int, bytesDownloaded: Long): Boolean =
    bytesDownloaded > 0L && state in setOf(
        Download.STATE_QUEUED,
        Download.STATE_STOPPED,
        Download.STATE_DOWNLOADING,
        Download.STATE_COMPLETED,
        Download.STATE_RESTARTING,
    )

@UnstableApi
class StreamDownloadExporter(
    context: Context,
    private val store: StreamDownloadStore,
) {
    private val appContext = context.applicationContext
    // Exported files are user-visible artifacts and must survive app restarts
    // and Android cache cleanup. The download cache itself remains private,
    // while this directory keeps completed conversion work reusable.
    private val exportDirectory = File(appContext.filesDir, "offline_exports")
    private val exportJournal = OfflineExportJournal(File(appContext.filesDir, OfflineExportKeepAliveService.JOURNAL_FILE_NAME))
    @Volatile
    private var activeExportId: String? = null
    private var activeTransformer: Transformer? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val callbacks = mutableListOf<(Result<File>) -> Unit>()
    private var exportStartedAtMs = 0L
    private var exportTimeoutRunnable: Runnable? = null
    private var exportTimeoutSuspended = false
    private var awaitingDownloadCompletion = false
    private var waitingExportDiagnostic: String? = null
    private var retryWithInAppMuxerOnCompletion = false
    private val exportExecutor = Executors.newSingleThreadExecutor()
    private val queuedExportIds = mutableSetOf<String>()
    private val readyExportIds = mutableSetOf<String>()
    private val failedExports = mutableMapOf<String, String>()

    fun isBusy(): Boolean = activeExportId != null

    fun markQueued(downloadId: String) {
        if (activeExportId == downloadId || downloadId in readyExportIds) return
        failedExports.remove(downloadId)
        queuedExportIds.add(downloadId)
    }

    private fun failBeforeStart(
        downloadId: String,
        error: Exception,
        callback: (Result<File>) -> Unit,
    ) {
        queuedExportIds.remove(downloadId)
        readyExportIds.remove(downloadId)
        failedExports[downloadId] = error.message ?: "Could not prepare this video."
        callback(Result.failure(error))
    }

    fun export(downloadId: String, callback: (Result<File>) -> Unit) {
        val download = store.getDownload(downloadId)
        if (download == null) {
            failBeforeStart(
                downloadId,
                IllegalStateException("The download was not found."),
                callback,
            )
            return
        }

        // A validated export is a durable cache hit. Opening the player again
        // must never schedule another Transformer run.
        existingExport(downloadId)?.let { ready ->
            callback(Result.success(ready))
            return
        }
        terminalFailureMessage(downloadId)?.let { message ->
            callback(Result.failure(StreamDownloadExportException("EXPORT_INCOMPLETE", message, null)))
            return
        }
        if (!canPrepareOfflineVideo(download.state, download.bytesDownloaded)) {
            failBeforeStart(
                downloadId,
                IllegalStateException("The download has not received enough data to prepare offline playback."),
                callback,
            )
            return
        }

        // Duplicate callers join the active job. Another video's request must
        // be rejected before touching any of the current video's staging files.
        if (activeExportId == downloadId) {
            callbacks.add(callback)
            return
        }
        if (activeExportId != null) {
            failBeforeStart(
                downloadId,
                IllegalStateException("Another video is already being prepared."),
                callback,
            )
            return
        }

        if (!exportDirectory.exists() && !exportDirectory.mkdirs()) {
            failBeforeStart(
                downloadId,
                IllegalStateException("Could not create the video export directory."),
                callback,
            )
            return
        }
        if (!hasSpaceFor(download)) {
            failBeforeStart(downloadId, notEnoughStorage(download, cause = null), callback)
            return
        }

        val output = outputFile(download)
        val temporary = temporaryFile(output)
        val recovery = legacyRecoveryTemporaryFile(output)
        val stagedBeforeStart = bestStagedExport(output)

        // A retry must not discard the last playable prefix. Preserve the
        // longest verified file by moving the current staging generation into
        // the recovery slot before rebuilding from the durable Media3 cache.
        if (stagedBeforeStart == temporary) {
            recovery.delete()
            if (!temporary.renameTo(recovery)) {
                failBeforeStart(
                    downloadId,
                    IOException("Could not preserve the last playable offline video prefix."),
                    callback,
                )
                return
            }
        } else if (stagedBeforeStart == null) {
            temporary.delete()
            recovery.delete()
        } else {
            temporary.delete()
        }

        try {
            exportJournal.save(downloadId)
        } catch (error: Exception) {
            failBeforeStart(downloadId, error, callback)
            return
        }

        queuedExportIds.remove(downloadId)
        readyExportIds.remove(downloadId)
        failedExports.remove(downloadId)
        activeExportId = downloadId
        callbacks.add(callback)
        waitingExportDiagnostic = null
        retryWithInAppMuxerOnCompletion = false
        exportTimeoutSuspended = download.state != Download.STATE_COMPLETED
        runCatching { OfflineExportKeepAliveService.ensureRunning(appContext) }
            .onFailure { error ->
                Log.w(TAG, "Could not start the offline-export keep-alive service.", error)
            }
        exportStartedAtMs = SystemClock.elapsedRealtime()
        if (!exportTimeoutSuspended) scheduleExportTimeout(downloadId, temporary)

        // Reuse a staged file only when it already covers the full source.
        // A shorter prefix is retained while the complete local cache is remuxed.
        val stagedAfterStart = bestStagedExport(output)
        if (download.state == Download.STATE_COMPLETED &&
            stagedAfterStart != null &&
            validateExport(download, stagedAfterStart) == null
        ) {
            finalizeExport(download, stagedAfterStart, output)
            return
        }

        val canCopyProgressiveMp4 = canCopyProgressiveMp4FromCache(
            state = download.state,
            mimeType = download.request.mimeType,
            contentLength = download.contentLength,
            bytesDownloaded = download.bytesDownloaded,
        )
        if (canCopyProgressiveMp4) {
            exportExecutor.execute {
                val copied = runCatching {
                    store.copyCompletedProgressiveMp4To(download, temporary)
                }.getOrDefault(false)
                mainHandler.post {
                    if (activeExportId != downloadId) {
                        temporary.delete()
                        return@post
                    }
                    if (copied && validateExport(download, temporary) == null) {
                        finalizeExport(download, temporary, output)
                    } else {
                        temporary.delete()
                        startTransformer(download, temporary, output, inAppMuxer = false)
                    }
                }
            }
        } else {
            startTransformer(download, temporary, output, inAppMuxer = false)
        }
    }

    fun onDownloadStateChanged(download: Download) {
        if (activeExportId != download.request.id) return
        if (awaitingDownloadCompletion) {
            when (download.state) {
                Download.STATE_COMPLETED -> {
                    awaitingDownloadCompletion = false
                    exportTimeoutSuspended = false
                    val output = outputFile(download)
                    val staged = bestStagedExport(output)
                    when (
                        offlineExportRecoveryDecision(
                            download.state,
                            staged != null && validateExport(download, staged) == null,
                        )
                    ) {
                        OfflineExportRecoveryDecision.FINALIZE_STAGED_EXPORT -> {
                            finalizeExport(download, checkNotNull(staged), output)
                        }
                        OfflineExportRecoveryDecision.REBUILD_FROM_COMPLETED_CACHE -> {
                            // The incremental export ended early or failed
                            // during a cache gap. Retain its playable prefix,
                            // then remux once from the complete local cache.
                            val temporary = temporaryFile(output)
                            val recovery = legacyRecoveryTemporaryFile(output)
                            if (staged == temporary) {
                                recovery.delete()
                                if (!temporary.renameTo(recovery)) {
                                    finish(
                                        Result.failure(
                                            IOException("The last partial export could not be preserved before the local-cache retry."),
                                        ),
                                    )
                                    return
                                }
                            } else {
                                temporary.delete()
                            }
                            val inAppMuxer = retryWithInAppMuxerOnCompletion
                            retryWithInAppMuxerOnCompletion = false
                            waitingExportDiagnostic = null
                            exportStartedAtMs = SystemClock.elapsedRealtime()
                            scheduleExportTimeout(download.request.id, temporary)
                            startTransformer(download, temporary, output, inAppMuxer)
                        }
                        OfflineExportRecoveryDecision.WAIT_FOR_SOURCE -> Unit
                        OfflineExportRecoveryDecision.FAIL -> {
                            finish(
                                Result.failure(
                                    StreamDownloadExportException(
                                        "EXPORT_SOURCE_FAILED",
                                        "The original download failed before offline video preparation could finish. " +
                                            (waitingExportDiagnostic ?: "Check the download error and retry."),
                                        null,
                                    ),
                                ),
                            )
                        }
                    }
                }
                Download.STATE_FAILED -> {
                    awaitingDownloadCompletion = false
                    finish(
                        Result.failure(
                            StreamDownloadExportException(
                                "EXPORT_SOURCE_FAILED",
                                "The original download failed before offline video preparation could finish. " +
                                    (waitingExportDiagnostic ?: "Check the download error and retry."),
                                null,
                            ),
                        ),
                    )
                }
            }
            return
        }
        val paused = isDownloadPaused(download.state)
        val shouldSuspendTimeout = paused || download.state != Download.STATE_COMPLETED
        if (shouldSuspendTimeout == exportTimeoutSuspended) return
        exportTimeoutRunnable?.let(mainHandler::removeCallbacks)
        exportTimeoutRunnable = null
        exportTimeoutSuspended = shouldSuspendTimeout
        if (!shouldSuspendTimeout) {
            exportStartedAtMs = SystemClock.elapsedRealtime()
            scheduleExportTimeout(download.request.id, temporaryFile(outputFile(download)))
        }
    }

    private fun awaitDownloadCompletion(download: Download, temporary: File, output: File) {
        if (activeExportId != download.request.id) return
        awaitingDownloadCompletion = true
        activeTransformer = null
        exportTimeoutRunnable?.let(mainHandler::removeCallbacks)
        exportTimeoutRunnable = null
        exportTimeoutSuspended = true
        Log.w(
            TAG,
            "Transformer reached the current cached range for ${download.request.id}; " +
                "keeping the same export job open until Download.STATE_COMPLETED.",
        )
    }

    private fun isDownloadPaused(state: Int): Boolean =
        state == Download.STATE_STOPPED ||
            state == Download.STATE_QUEUED ||
            state == Download.STATE_RESTARTING

    /**
     * Remuxes [download] into [output]. Android's MediaMuxer rejects some
     * HLS/DASH sample streams (it fails while writing or finalising the file),
     * so a muxing failure is retried once with Media3's own MP4 muxer.
     */
    private fun startTransformer(
        download: Download,
        temporary: File,
        output: File,
        inAppMuxer: Boolean,
    ) {
        val downloadId = download.request.id
        // Transformation is fed exclusively from the Media3 cache. When the
        // downloader reaches a cache gap, the waiting source blocks until the
        // next span arrives rather than opening a network fallback.
        val mediaSourceFactory = DefaultMediaSourceFactory(
            store.waitingReadOnlyCacheFactory(download.request, downloadId),
        )
        val streaming = store.getDownload(downloadId)?.state != Download.STATE_COMPLETED
        val assetLoaderFactory = DefaultAssetLoaderFactory(
            appContext,
            DefaultDecoderFactory.Builder(appContext).build(),
            Clock.DEFAULT,
            mediaSourceFactory,
            DataSourceBitmapLoader(appContext),
        )
        val listener = object : Transformer.Listener {
            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                if (activeExportId != downloadId) return
                val latestDownload = store.getDownload(downloadId) ?: download
                if (!canFinalizeOfflineExport(latestDownload.state)) {
                    // A cache span ending is not the end of the video. Keep the
                    // verified partial prefix and the same export job alive.
                    // The final generation is allowed only after Media3 reports
                    // the actual download as STATE_COMPLETED.
                    awaitDownloadCompletion(latestDownload, temporary, output)
                    return
                }
                finalizeExport(latestDownload, temporary, output)
            }

            override fun onError(
                composition: Composition,
                exportResult: ExportResult,
                exportException: ExportException,
            ) {
                if (activeExportId != downloadId) return
                Log.e(
                    TAG,
                    "Export of $downloadId failed with the " +
                        "${if (inAppMuxer) "in-app" else "framework"} muxer " +
                        "(${exportException.errorCodeName})",
                    exportException,
                )
                val latestDownload = store.getDownload(downloadId) ?: download
                if (shouldWaitForOfflineExportRecovery(latestDownload.state)) {
                    // A transient cache-span/decoder failure while the source
                    // is still downloading must not fail the export card. Keep
                    // the same export job alive until Media3 reports COMPLETED.
                    waitingExportDiagnostic = describeFailure(download, exportException).message
                    if (exportException.isMuxingError()) {
                        retryWithInAppMuxerOnCompletion = true
                    }
                    if (playableFragmentedMp4PrefixLength(temporary) == null) {
                        temporary.delete()
                    }
                    awaitDownloadCompletion(latestDownload, temporary, output)
                    return
                }
                if (latestDownload.state == Download.STATE_COMPLETED && streaming) {
                    // The state callback may race the Transformer's error
                    // callback. Route it through the same single recovery path.
                    waitingExportDiagnostic = describeFailure(download, exportException).message
                    retryWithInAppMuxerOnCompletion = exportException.isMuxingError()
                    awaitDownloadCompletion(latestDownload, temporary, output)
                    onDownloadStateChanged(latestDownload)
                    return
                }
                if (!streaming && !inAppMuxer && exportException.isMuxingError() && hasSpaceFor(download)) {
                    if (playableFragmentedMp4PrefixLength(temporary) != null) {
                        val recovery = legacyRecoveryTemporaryFile(output)
                        recovery.delete()
                        temporary.renameTo(recovery)
                    } else {
                        temporary.delete()
                    }
                    mainHandler.post {
                        if (activeExportId == downloadId) {
                            startTransformer(download, temporary, output, inAppMuxer = true)
                        }
                    }
                    return
                }
                if (playableFragmentedMp4PrefixLength(temporary) == null) {
                    temporary.delete()
                }
                finish(Result.failure(describeFailure(download, exportException)))
            }
        }
        try {
            activeTransformer = Transformer.Builder(appContext)
                .setMaxDelayBetweenMuxerSamplesMs(offlineExportMaxDelayBetweenMuxerSamplesUs())
                .setAssetLoaderFactory(
                    SquarePixelAspectAssetLoaderFactory(assetLoaderFactory),
                )
                .apply {
                    when {
                        streaming && !inAppMuxer ->
                            setMuxerFactory(InAppFragmentedMp4Muxer.Factory(2_000L))
                        inAppMuxer -> setMuxerFactory(InAppMp4Muxer.Factory())
                    }
                }
                .addListener(listener)
                .build()
                .also { it.start(download.request.toMediaItem(), temporary.absolutePath) }
        } catch (error: Exception) {
            if (playableFragmentedMp4PrefixLength(temporary) == null) {
                temporary.delete()
            }
            if (activeExportId == downloadId) {
                finish(Result.failure(describeFailure(download, error)))
            }
        }
    }

    private fun finalizeExport(download: Download, temporary: File, output: File) {
        val latestDownload = store.getDownload(download.request.id) ?: download
        if (!canFinalizeOfflineExport(latestDownload.state)) {
            awaitDownloadCompletion(latestDownload, temporary, output)
            return
        }
        val validationError = validateExport(latestDownload, temporary)
        if (validationError != null) {
            // Keep the last staged bytes for diagnosis and preview. Never
            // destroy the only export while reporting an incomplete source.
            finish(Result.failure(validationError))
            return
        }
        if (output.exists() && !output.delete()) {
            finish(Result.failure(IOException("Could not replace the previous offline video. The staged media was preserved.")))
            return
        }
        if (!temporary.renameTo(output)) {
            finish(Result.failure(IOException("Could not finalize the offline video file. The staged media was preserved.")))
            return
        }
        // Do not report READY unless the validation marker is durably present.
        // export() and existingExport() use this marker to avoid running the
        // same conversion again when the user presses Play.
        try {
            val marker = validationMarker(output)
            marker.writeText(EXPORT_VALIDATION_VERSION)
            check(marker.isFile && marker.readText().trim() == EXPORT_VALIDATION_VERSION) {
                "The completed offline export validation marker could not be verified."
            }
        } catch (error: Exception) {
            validationMarker(output).delete()
            output.delete()
            finish(
                Result.failure(
                    IOException("The completed offline video could not be marked as validated.", error),
                ),
            )
            return
        }
        legacyRecoveryTemporaryFile(output).delete()
        finish(Result.success(output))
    }

    private fun scheduleExportTimeout(downloadId: String, temporary: File) {
        val timeout = Runnable {
            if (activeExportId != downloadId) return@Runnable
            if (isDownloadPaused(store.getDownload(downloadId)?.state ?: Download.STATE_STOPPED)) {
                exportTimeoutSuspended = true
                exportTimeoutRunnable = null
                return@Runnable
            }
            if (!isOfflineExportTimedOut(
                    exportStartedAtMs,
                    SystemClock.elapsedRealtime(),
                    OFFLINE_EXPORT_TIMEOUT_MS,
                )
            ) {
                return@Runnable
            }
            val transformer = activeTransformer
            if (playableFragmentedMp4PrefixLength(temporary) == null) {
                temporary.delete()
            }
            finish(
                Result.failure(
                    StreamDownloadExportException(
                        code = "EXPORT_TIMEOUT",
                        message = "Preparing this downloaded video took too long. " +
                            "The original download is still saved; try again.",
                        cause = null,
                    ),
                ),
            )
            transformer?.cancel()
        }
        exportTimeoutRunnable = timeout
        mainHandler.postDelayed(timeout, OFFLINE_EXPORT_TIMEOUT_MS)
    }

    /**
     * Android 15+ applies a six-hour-per-24-hour limit to mediaProcessing FGS.
     * When the OS calls Service.onTimeout, cancel the live Transformer but keep
     * the durable journal and staging file. A later user-visible session will
     * restart the same export from the already-downloaded Media3 cache.
     */
    fun suspendForForegroundServiceTimeout() {
        val suspendedId = activeExportId ?: return
        exportTimeoutRunnable?.let(mainHandler::removeCallbacks)
        exportTimeoutRunnable = null
        exportStartedAtMs = 0L
        exportTimeoutSuspended = true
        awaitingDownloadCompletion = false
        waitingExportDiagnostic = null
        retryWithInAppMuxerOnCompletion = false
        val transformer = activeTransformer
        activeTransformer = null
        activeExportId = null
        queuedExportIds.remove(suspendedId)
        readyExportIds.remove(suspendedId)
        failedExports.remove(suspendedId)
        // Intentionally keep OfflineExportJournal and all staging files.
        callbacks.clear()
        Log.w(TAG, "Suspended export $suspendedId at the Android FGS time limit; journal preserved.")
        transformer?.cancel()
    }

    fun deleteExport(downloadId: String) {
        if (activeExportId == downloadId) awaitingDownloadCompletion = false
        exportJournal.clear(downloadId)
        clearTerminalFailure(downloadId)
        queuedExportIds.remove(downloadId)
        readyExportIds.remove(downloadId)
        failedExports.remove(downloadId)
        if (activeExportId == downloadId) {
            activeTransformer?.cancel()
            finish(Result.failure(CancellationException("Video export was cancelled.")))
            queuedExportIds.remove(downloadId)
            readyExportIds.remove(downloadId)
            failedExports.remove(downloadId)
        }
        val suffix = "-${Integer.toHexString(downloadId.hashCode())}.mp4"
        exportDirectory.listFiles()
            ?.filter {
                it.name.endsWith(suffix) ||
                    it.name.endsWith(suffix.removeSuffix(".mp4") + ".part.mp4") ||
                    it.name.endsWith(suffix.removeSuffix(".mp4") + ".recovery.part.mp4") ||
                    it.name.endsWith("$suffix.validated")
            }
            ?.forEach(File::delete)
    }

    /** Returns the remuxer's real progress when the current export exposes it. */
    fun progress(downloadId: String): Map<String, Any?> {
        existingExport(downloadId)?.let {
            return mapOf("state" to "ready", "progress" to 100)
        }
        terminalFailureMessage(downloadId)?.let { message ->
            return mapOf("state" to "failed", "progress" to null, "error" to message)
        }
        if (activeExportId != downloadId) {
            if (downloadId in queuedExportIds) {
                return mapOf("state" to "queued", "progress" to null)
            }
            if (downloadId in readyExportIds) {
                return mapOf("state" to "ready", "progress" to 100)
            }
            val failure = failedExports[downloadId]
            if (failure != null) {
                return mapOf("state" to "failed", "progress" to null, "error" to failure)
            }
            val download = store.getDownload(downloadId)
            if (download != null &&
                download.bytesDownloaded > 0L &&
                canPrepareOfflineVideo(download.state, download.bytesDownloaded)
            ) {
                queuedExportIds.add(downloadId)
                return mapOf("state" to "queued", "progress" to null)
            }
            return mapOf("state" to "idle", "progress" to null)
        }
        if (awaitingDownloadCompletion) {
            return mapOf(
                "state" to "waiting",
                "progress" to null,
                "error" to waitingExportDiagnostic,
            )
        }
        val transformer = activeTransformer
            ?: return mapOf("state" to "starting", "progress" to null)
        val holder = ProgressHolder()
        return when (transformer.getProgress(holder)) {
            Transformer.PROGRESS_STATE_AVAILABLE -> mapOf(
                "state" to "available",
                "progress" to holder.progress,
            )
            Transformer.PROGRESS_STATE_WAITING_FOR_AVAILABILITY ->
                mapOf("state" to "starting", "progress" to null)
            Transformer.PROGRESS_STATE_UNAVAILABLE ->
                mapOf("state" to "unavailable", "progress" to null)
            else -> mapOf("state" to "starting", "progress" to null)
        }
    }

    private fun finish(result: Result<File>) {
        exportTimeoutRunnable?.let(mainHandler::removeCallbacks)
        exportTimeoutRunnable = null
        exportStartedAtMs = 0L
        val completedId = activeExportId
        if (completedId != null) {
            exportJournal.clear(completedId)
            exportTimeoutSuspended = false
            awaitingDownloadCompletion = false
            waitingExportDiagnostic = null
            retryWithInAppMuxerOnCompletion = false
            queuedExportIds.remove(completedId)
            if (result.isSuccess) {
                readyExportIds.add(completedId)
                failedExports.remove(completedId)
                clearTerminalFailure(completedId)
            } else {
                readyExportIds.remove(completedId)
                val error = result.exceptionOrNull()
                val message = error?.message ?: "Could not prepare this video."
                failedExports[completedId] = message
                if (error !is CancellationException) {
                    runCatching {
                        exportDirectory.mkdirs()
                        failureFile(completedId).writeText(message)
                    }.onFailure { writeError ->
                        Log.w(TAG, "Could not persist offline export failure.", writeError)
                    }
                }
            }
        }
        val completedCallbacks = callbacks.toList()
        callbacks.clear()
        activeTransformer = null
        activeExportId = null
        completedCallbacks.forEach { it(result) }
    }

    /** Reserve for the selected source estimate, or the observed bytes if larger. */
    private fun requiredBytes(download: Download): Long {
        val estimate = StreamDownloadStore.requestMetadata(download.request)
            .optLong("estimatedDownloadBytes", 0L)
            .coerceAtLeast(0L)
        return maxOf(download.bytesDownloaded, estimate) + EXPORT_HEADROOM_BYTES
    }

    private fun hasSpaceFor(download: Download): Boolean =
        exportDirectory.usableSpace >= requiredBytes(download)

    private fun notEnoughStorage(download: Download, cause: Throwable?): Exception {
        val shortfall = (requiredBytes(download) - exportDirectory.usableSpace)
            .coerceAtLeast(EXPORT_HEADROOM_BYTES)
        return StreamDownloadExportException(
            code = "EXPORT_NO_SPACE",
            message = "There isn't enough free storage to prepare this video. " +
                "Free up about ${Formatter.formatShortFileSize(appContext, shortfall)} " +
                "and try again.",
            cause = cause,
        )
    }

    private fun describeFailure(download: Download, error: Throwable): Exception {
        val outOfSpace = error.causes().any {
            val message = it.message.orEmpty()
            message.contains("ENOSPC") || message.contains("No space left", ignoreCase = true)
        }
        if (outOfSpace) return notEnoughStorage(download, error)
        val details = error.causes()
            .take(4)
            .mapNotNull { cause ->
                val raw = cause.message.orEmpty()
                    .replace(Regex("(?i)https?://\\S+"), "[URL redacted]")
                    .replace(Regex("[\\r\\n\\t]+"), " ")
                    .trim()
                val label = if (cause is ExportException) {
                    cause.errorCodeName
                } else {
                    cause.javaClass.simpleName
                }
                if (raw.isEmpty()) label else "$label: ${raw.take(150)}"
            }
            .distinct()
            .joinToString(" <- ")
            .take(420)
        val base = if (error is ExportException && error.isMuxingError()) {
            "MP4 conversion failed. The original download remains saved in RAVEN23, but playback needs a validated MP4 export. " +
                "Use Retry to rebuild it from the saved download; the video does not need to be downloaded again."
        } else {
            "Offline video preparation failed. The original downloaded video remains saved."
        }
        return StreamDownloadExportException(
            code = if (error is ExportException && error.isMuxingError()) "EXPORT_UNSUPPORTED" else "EXPORT_FAILED",
            message = if (details.isEmpty()) base else "$base Details: $details",
            cause = error,
        )
    }

    private fun ExportException.isMuxingError(): Boolean =
        errorCode == ExportException.ERROR_CODE_MUXING_FAILED ||
            errorCode == ExportException.ERROR_CODE_MUXING_TIMEOUT

    private fun temporaryFile(output: File): File =
        File(output.parentFile, output.name.removeSuffix(".mp4") + ".part.mp4")

    private fun legacyRecoveryTemporaryFile(output: File): File =
        File(output.parentFile, output.name.removeSuffix(".mp4") + ".recovery.part.mp4")

    private fun failureFile(downloadId: String): File {
        val safeId = downloadId.replace(Regex("[^A-Za-z0-9._-]"), "_").take(96)
        return File(exportDirectory, "$safeId.export-failure")
    }

    fun terminalFailureMessage(downloadId: String): String? = runCatching {
        failureFile(downloadId).takeIf { it.isFile }?.readText()?.trim()?.takeIf { it.isNotEmpty() }
    }.getOrNull()

    fun clearTerminalFailure(downloadId: String) {
        failedExports.remove(downloadId)
        failureFile(downloadId).delete()
    }

    fun resetAfterExplicitRetry(downloadId: String) {
        clearTerminalFailure(downloadId)
        val download = store.getDownload(downloadId) ?: return
        if (existingExport(downloadId) != null) return
        val output = outputFile(download)
        // Retain the last playable prefix. export() preserves it while
        // rebuilding from the existing download cache on this explicit retry.
        if (existingExport(downloadId) == null) validationMarker(output).delete()
        queuedExportIds.remove(downloadId)
        readyExportIds.remove(downloadId)
    }

    private fun bestStagedExport(output: File): File? =
        listOf(temporaryFile(output), legacyRecoveryTemporaryFile(output))
            .filter { it.isFile && playableFragmentedMp4PrefixLength(it) != null }
            .maxByOrNull { file -> playableFragmentedMp4PrefixLength(file) ?: 0L }

    private fun validationMarker(output: File): File =
        File(output.parentFile, output.name + ".validated")

    private fun validateExport(download: Download, file: File): Exception? {
        if (isValidExport(download, file)) return null
        val metadata = StreamDownloadStore.requestMetadata(download.request)
        val expectedMs = metadata.optLong("manifestDurationMs", 0L)
            .takeIf { it > 0L }
            ?: metadata.optLong("expectedDurationMs", 0L)
        val message = if (expectedMs > 0L) {
            "The offline video is incomplete. The exported media is shorter than the finite source duration of about ${expectedMs / 60000L} minutes. The original download cache has been preserved."
        } else {
            "This saved download has no trusted source duration, so RAVEN23 cannot verify that it is complete. " +
                "Refresh the title details and download it again before offline playback."
        }
        return StreamDownloadExportException("EXPORT_INCOMPLETE", message, null)
    }

    private fun isValidExport(download: Download, file: File): Boolean {
        if (!file.isFile || file.length() < MIN_VALID_MP4_BYTES) return false
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(file.absolutePath)
            val durationMs = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_DURATION,
            )?.toLongOrNull() ?: return false
            val width = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH,
            )?.toIntOrNull() ?: 0
            val height = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT,
            )?.toIntOrNull() ?: 0
            val hasVideo = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO,
            ) == "yes"
            val hasAudio = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO,
            ) == "yes"
            if (
                durationMs <= 0L ||
                width <= 0 ||
                height <= 0 ||
                !isOfflineExportTrackSetComplete(hasVideo, hasAudio)
            ) {
                false
            } else {
                val metadata = StreamDownloadStore.requestMetadata(download.request)
                val sourceDurationMs = metadata.optLong("manifestDurationMs", 0L)
                    .takeIf { it > 0L }
                    ?: metadata.optLong("expectedDurationMs", 0L)
                if (sourceDurationMs > 0L) {
                    isOfflineExportDurationComplete(durationMs, sourceDurationMs)
                } else {
                    canCopyProgressiveMp4FromCache(
                        state = download.state,
                        mimeType = download.request.mimeType,
                        contentLength = download.contentLength,
                        bytesDownloaded = download.bytesDownloaded,
                    )
                }
            }
        } catch (_: Exception) {
            false
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun outputFile(download: Download): File {
        val metadata = StreamDownloadStore.requestMetadata(download.request)
        val rawTitle = metadata.optString("title", "RAVEN23 video")
            .trim()
            .ifBlank { "RAVEN23 video" }
        val title = rawTitle
            .replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_")
            .replace(Regex("\\s+"), " ")
            .trim(' ', '.')
            .take(96)
            .ifBlank { "RAVEN23 video" }
        val suffix = Integer.toHexString(download.request.id.hashCode())
        return File(exportDirectory, "$title-$suffix.mp4")
    }

    /** Reuses a validated MP4 when available, otherwise creates one from the
     * completed Media3 cache. This is the only path that needs a remux. */
    fun exportValidated(downloadId: String, callback: (Result<File>) -> Unit) =
        export(downloadId, callback)

    fun isExportActive(downloadId: String): Boolean =
        activeExportId == downloadId

    /** The .part file is exposed only while a validated fMP4 fragment exists. */
    fun playablePartialExport(downloadId: String): File? {
        val download = store.getDownload(downloadId) ?: return null
        if (download.state == Download.STATE_COMPLETED ||
            download.state == Download.STATE_FAILED ||
            terminalFailureMessage(downloadId) != null ||
            !canPrepareOfflineVideo(download.state, download.bytesDownloaded)
        ) return null
        return bestStagedExport(outputFile(download))
    }

    /** Prefer the completed MP4; otherwise expose the longest verified live prefix. */
    fun streamingExportFile(downloadId: String): File? {
        existingExport(downloadId)?.let { return it }
        val download = store.getDownload(downloadId) ?: return null
        if (download.state == Download.STATE_COMPLETED ||
            download.state == Download.STATE_FAILED ||
            terminalFailureMessage(downloadId) != null
        ) return null
        return bestStagedExport(outputFile(download))
    }

    fun existingExport(downloadId: String): File? {
        val download = store.getDownload(downloadId) ?: return null
        if (download.state != Download.STATE_COMPLETED) return null
        val output = outputFile(download)
        if (!output.isFile || !isValidExport(download, output)) return null
        val marker = validationMarker(output)
        val validMarker = runCatching {
            marker.isFile && marker.readText().trim() == EXPORT_VALIDATION_VERSION
        }.getOrDefault(false)
        if (!validMarker) {
            runCatching { marker.writeText(EXPORT_VALIDATION_VERSION) }
            if (!marker.isFile || marker.readText().trim() != EXPORT_VALIDATION_VERSION) return null
        }
        queuedExportIds.remove(downloadId)
        readyExportIds.add(downloadId)
        failedExports.remove(downloadId)
        clearTerminalFailure(downloadId)
        legacyRecoveryTemporaryFile(output).delete()
        return output
    }

    companion object {
        private const val TAG = "StreamDownloadExporter"
        private const val EXPORT_HEADROOM_BYTES = 64L * 1024 * 1024
        private const val MIN_VALID_MP4_BYTES = 16L * 1024
        private const val EXPORT_VALIDATION_VERSION = "3"

        @Volatile
        private var sharedInstance: StreamDownloadExporter? = null

        fun shared(context: Context, store: StreamDownloadStore): StreamDownloadExporter =
            sharedInstance ?: synchronized(this) {
                sharedInstance ?: StreamDownloadExporter(context, store).also {
                    sharedInstance = it
                }
            }
    }
}

/** An export failure carrying the method-channel error code Dart receives. */
class StreamDownloadExportException(
    val code: String,
    message: String,
    cause: Throwable?,
) : Exception(message, cause)

/** This throwable and its causes, outermost first. */
internal fun Throwable.causes(): Sequence<Throwable> =
    generateSequence(this) { it.cause?.takeIf { cause -> cause !== it } }.take(8)

/**
 * Some HLS/DASH manifests report a negligible non-square pixel ratio (for
 * example 1.001565). Transformer then needlessly decodes and re-encodes an
 * otherwise MP4-compatible stream. Normalizing that metadata keeps exports on
 * the encoded remux path and avoids a codec surface altogether.
 */
@UnstableApi
private class SquarePixelAspectAssetLoaderFactory(
    private val delegate: AssetLoader.Factory,
) : AssetLoader.Factory {
    override fun createAssetLoader(
        editedMediaItem: androidx.media3.transformer.EditedMediaItem,
        looper: Looper,
        listener: AssetLoader.Listener,
        compositionSettings: AssetLoader.CompositionSettings,
    ): AssetLoader {
        return delegate.createAssetLoader(
            editedMediaItem,
            looper,
            object : AssetLoader.Listener {
                override fun onDurationUs(durationUs: Long) = listener.onDurationUs(durationUs)

                override fun onTrackCount(trackCount: Int) = listener.onTrackCount(trackCount)

                override fun onTrackAdded(
                    inputFormat: Format,
                    supportedOutputTypes: Int,
                ): Boolean = listener.onTrackAdded(
                    normalizePixelAspect(inputFormat),
                    supportedOutputTypes,
                )

                override fun onOutputFormat(
                    format: Format,
                ): androidx.media3.transformer.SampleConsumer? =
                    listener.onOutputFormat(normalizePixelAspect(format))

                override fun onError(exportException: ExportException) =
                    listener.onError(exportException)
            },
            compositionSettings,
        )
    }

    private fun normalizePixelAspect(format: Format): Format {
        val ratio = format.pixelWidthHeightRatio
        return if (ratio.isFinite() && kotlin.math.abs(ratio - 1f) < 0.01f) {
            format.buildUpon().setPixelWidthHeightRatio(1f).build()
        } else {
            format
        }
    }
}
