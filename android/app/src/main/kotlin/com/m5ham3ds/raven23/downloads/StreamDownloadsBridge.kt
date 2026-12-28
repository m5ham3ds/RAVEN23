package com.m5ham3ds.raven23.downloads

import android.app.Activity
import android.net.Uri
import android.content.ContentValues
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.provider.MediaStore
import androidx.core.content.FileProvider
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.offline.DownloadManager
import androidx.media3.exoplayer.offline.DownloadService
import androidx.media3.transformer.ExportException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.ArrayDeque
import java.util.Locale
import java.util.concurrent.Executors

internal fun shouldRequeueSourceForOfflineRetry(downloadState: Int): Boolean =
    downloadState != Download.STATE_COMPLETED

@UnstableApi
class StreamDownloadsBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler,
    DownloadManager.Listener {
    private val appContext = activity.applicationContext
    val store: StreamDownloadStore = StreamDownloadStore.get(appContext)
    private val exporter = StreamDownloadExporter.shared(appContext, store)
    private val fileExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val downloadManagerHandler = Handler(store.downloadManager.applicationLooper)
    @Volatile
    private var eventSink: EventChannel.EventSink? = null
    @Volatile
    private var polling = false
    private var pendingLegacySave: PendingLegacySave? = null
    private val pendingEnqueues = mutableMapOf<String, Any>()
    private val pendingVideoExports = ArrayDeque<PendingVideoExport>()
    private val queuedVideoExports = mutableMapOf<String, PendingVideoExport>()
    private val automaticExportIds = HashSet<String>()
    private var activeVideoExport: PendingVideoExport? = null

    init {
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler(this)
        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(this)
        store.downloadManager.addListener(this)
        DownloadService.start(appContext, StreamDownloadService::class.java)
        mainHandler.post { queueCompletedDownloads() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDownloads" -> runResult(result) { downloadMaps() }
            "getStorageSnapshot" -> runResult(result) {
                mapOf("availableBytes" to appContext.filesDir.usableSpace, "totalBytes" to appContext.filesDir.totalSpace)
            }
            "getAudioTracks" -> {
                val arguments = call.arguments as? Map<*, *>
                if (arguments == null) {
                    result.error("INVALID_ARGUMENTS", "Stream arguments are required.", null)
                } else {
                    store.getAudioTracks(arguments) { tracks ->
                        mainHandler.post {
                            tracks.fold(
                                onSuccess = { result.success(it) },
                                onFailure = { result.error("PREPARE_FAILED", it.message, null) },
                            )
                        }
                    }
                }
            }
            "enqueue" -> enqueue(call, result)
            "pause" -> withId(call, result) { id ->
                DownloadService.sendSetStopReason(
                    appContext,
                    StreamDownloadService::class.java,
                    id,
                    USER_PAUSED,
                    false,
                )
            }
            "resume" -> resumeDownload(call, result)
            "retry" -> retryDownload(call, result)
            "getExportProgress" -> exportProgress(call, result)
            "prepareForPlayback" -> prepareForPlayback(call, result)
            "openExternal" -> exportForExternalPlayer(call, result)
            "saveCopy" -> saveIntoRaven23Folder(call, result)
            "remove" -> withId(call, result) { id ->
                pendingEnqueues.remove(id)
                discardQueuedVideoExport(id)
                exporter.deleteExport(id)
                store.deleteSubtitle(id)
                DownloadService.sendRemoveDownload(
                    appContext,
                    StreamDownloadService::class.java,
                    id,
                    false,
                )
            }
            else -> result.notImplemented()
        }
    }

    // Retained for MainActivity compatibility; RAVEN23 export no longer launches a picker.
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean = false

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != LEGACY_WRITE_PERMISSION_REQUEST) return false
        val pending = pendingLegacySave ?: return true
        pendingLegacySave = null
        if (grantResults.firstOrNull() != PackageManager.PERMISSION_GRANTED) {
            pending.result.error("STORAGE_PERMISSION_DENIED", "RAVEN23 needs file-write permission to save into DCIM on this Android version.", null)
            return true
        }
        writeLegacySave(pending.call, pending.result)
        return true
    }



    /** Saves a validated MP4 directly into the public Documents/RAVEN23 tree. */
    private fun saveIntoRaven23Folder(call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            activity.checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
        ) {
            if (pendingLegacySave != null) {
                result.error("SAVE_IN_PROGRESS", "A video save is already waiting for permission.", null)
                return
            }
            pendingLegacySave = PendingLegacySave(call, result)
            activity.requestPermissions(
                arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE),
                LEGACY_WRITE_PERMISSION_REQUEST,
            )
            return
        }
        writeLegacySave(call, result)
    }

    private fun writeLegacySave(call: MethodCall, result: MethodChannel.Result) {
        val downloadId = call.argument<String>("id")
        if (downloadId.isNullOrBlank()) {
            result.error("INVALID_ID", "A download id is required.", null)
            return
        }
        val download = store.getDownload(downloadId)
        if (download == null || download.state != Download.STATE_COMPLETED) {
            result.error("DOWNLOAD_NOT_COMPLETE", "Wait until this download finishes before saving it.", null)
            return
        }

        val metadata = StreamDownloadStore.requestMetadata(download.request)
        val isMovie = metadata.optString("mediaType").equals("movie", true)
        val rawTitle = metadata.optString("exportTitle")
            .ifBlank { metadata.optString("title", "RAVEN23 video") }
        val baseStem = OfflineExportFileNames.sanitize(rawTitle)
        val fileStem = OfflineExportFileNames.buildStem(
            baseStem,
            isMovie,
            metadata.optInt("seasonNumber", -1),
            metadata.optInt("episodeNumber", -1),
            metadata.optString("subtitle"),
        )
        val videoFolder = if (isMovie) "RAVEN23/MOVIES" else "RAVEN23/$baseStem"

        // Save waits for the same validated export that offline playback uses.
        // A completed HLS/DASH download is never handed to MediaStore as if its
        // private segment cache were a standalone MP4.
        requestVideoExport(downloadId) { exported ->
            exported.fold(
                onSuccess = { videoSource ->
                    fileExecutor.execute {
                        try {
                            val videoUri = savePublicFile(
                                videoSource,
                                fileStem,
                                "video/mp4",
                                videoFolder,
                            )
                            val subtitle = store.subtitleFileForExport(downloadId, download.request)
                            val subtitleUri = subtitle?.let {
                                val subtitleFolder = if (isMovie) {
                                    "RAVEN23/MOVIES/SUBTITLE"
                                } else {
                                    "RAVEN23/$baseStem/SUBTITLE"
                                }
                                val mime = if (it.extension.equals("srt", true)) {
                                    "application/x-subrip"
                                } else {
                                    "text/vtt"
                                }
                                savePublicFile(
                                    it,
                                    fileStem,
                                    mime,
                                    subtitleFolder,
                                    it.extension.lowercase(Locale.ROOT),
                                )
                            }
                            mainHandler.post {
                                result.success(
                                    mapOf(
                                        "saved" to true,
                                        "videoUri" to videoUri,
                                        "subtitleRequested" to StreamDownloadStore.requestMetadata(
                                            download.request,
                                        ).optBoolean("subtitleRequested", false),
                                        "subtitleStatus" to StreamDownloadStore.requestMetadata(
                                            download.request,
                                        ).optString("subtitleStatus", "none"),
                                        "subtitleError" to StreamDownloadStore.requestMetadata(
                                            download.request,
                                        ).optString("subtitleError").ifBlank { null },
                                        "subtitleSaved" to (subtitleUri != null),
                                        "subtitleUri" to subtitleUri,
                                        "copiedDirectlyFromCache" to canCopyProgressiveMp4FromCache(
                                            state = download.state,
                                            mimeType = download.request.mimeType,
                                            contentLength = download.contentLength,
                                            bytesDownloaded = download.bytesDownloaded,
                                        ),
                                    ),
                                )
                            }
                        } catch (error: Exception) {
                            mainHandler.post {
                                result.error("SAVE_COPY_FAILED", error.message, null)
                            }
                        }
                    }
                },
                onFailure = { error ->
                    result.error(
                        (error as? StreamDownloadExportException)?.code ?: "EXPORT_FAILED",
                        error.message,
                        causeSummary(error),
                    )
                },
            )
        }
    }

    private fun savePublicFile(
        source: File,
        stem: String,
        mimeType: String,
        relativeFolder: String,
        extensionOverride: String? = null,
    ): String {
        val extension = extensionOverride ?: if (mimeType == "video/mp4") "mp4" else "vtt"
        val fileName = "$stem.$extension"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val collection = if (mimeType.startsWith("video/")) {
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            } else {
                MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            }
            val resolver = appContext.contentResolver
            val relativePath = OfflineExportFileNames.publicRelativePath(relativeFolder)
            val existing = resolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ?",
                arrayOf(fileName, relativePath),
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    android.content.ContentUris.withAppendedId(
                        collection,
                        cursor.getLong(0),
                    )
                } else {
                    null
                }
            }
            val uri = existing ?: resolver.insert(
                collection,
                ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                },
            ) ?: throw IllegalStateException("Could not create $relativePath/$fileName")
            if (existing != null) {
                resolver.update(
                    uri,
                    ContentValues().apply {
                        put(MediaStore.MediaColumns.IS_PENDING, 1)
                    },
                    null,
                    null,
                )
            }
            try {
                val output = resolver.openOutputStream(uri, "w")
                    ?: throw IllegalStateException("Could not open $fileName for writing")
                source.inputStream().use { input -> output.use { input.copyTo(it, COPY_BUFFER_BYTES) } }
                val ready = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                resolver.update(uri, ready, null, null)
            } catch (error: Exception) {
                resolver.delete(uri, null, null)
                throw error
            }
            return uri.toString()
        }
        @Suppress("DEPRECATION")
        val dcim = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DCIM)
        val directory = File(dcim, relativeFolder)
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("Could not create DCIM/$relativeFolder")
        }
        val destination = File(directory, fileName)
        source.inputStream().use { input ->
            FileOutputStream(destination).use { output -> input.copyTo(output, COPY_BUFFER_BYTES) }
        }
        return destination.absolutePath
    }

    /** Reuses an already validated remux; only legacy/unprepared streams need conversion. */
    private fun withValidatedExport(
        call: MethodCall,
        result: MethodChannel.Result,
        operation: (File) -> Unit,
    ) {
        val id = call.argument<String>("id")
        if (id.isNullOrBlank()) {
            result.error("INVALID_ID", "A download id is required.", null)
            return
        }
        val existing = exporter.existingExport(id)
        if (existing != null) {
            try { operation(existing) } catch (error: Exception) {
                result.error("EXPORT_ACTION_FAILED", error.message, null)
            }
            return
        }
        requestVideoExport(id) { exported ->
            mainHandler.post {
                exported.fold(
                    onSuccess = { file -> try { operation(file) } catch (error: Exception) {
                        result.error("EXPORT_ACTION_FAILED", error.message, null)
                    } },
                    onFailure = { error -> result.error(
                        (error as? StreamDownloadExportException)?.code ?: "EXPORT_FAILED",
                        error.message,
                        causeSummary(error),
                    ) },
                )
            }
        }
    }

    private fun exportForExternalPlayer(call: MethodCall, result: MethodChannel.Result) {
        withExportedFile(call, result) { file ->
            val uri = FileProvider.getUriForFile(
                appContext,
                "${appContext.packageName}.offline_files",
                file,
            )
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "video/mp4")
                clipData = ClipData.newRawUri("Offline video", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            check(viewIntent.resolveActivity(activity.packageManager) != null) {
                "No installed application can open this video."
            }
            activity.startActivity(Intent.createChooser(viewIntent, "Open video with"))
            result.success(null)
        }
    }

    private fun prepareForPlayback(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        if (id.isNullOrBlank()) {
            result.error("INVALID_ID", "A download id is required.", null)
            return
        }
        val download = store.getDownload(id)
        if (download == null || download.bytesDownloaded <= 0L) {
            result.error("DOWNLOAD_NOT_READY", "This download has not received playable media data yet.", null)
            return
        }
        if (download.state !in setOf(
                Download.STATE_QUEUED,
                Download.STATE_STOPPED,
                Download.STATE_DOWNLOADING,
                Download.STATE_COMPLETED,
                Download.STATE_RESTARTING,
            )
        ) {
            result.error("DOWNLOAD_NOT_READY", "This download is not available for playback.", null)
            return
        }

        exporter.existingExport(id)?.let { ready ->
            result.success(ready.absolutePath)
            return
        }
        exporter.terminalFailureMessage(id)?.let { message ->
            result.error("EXPORT_FAILED", message, null)
            return
        }

        requestVideoExport(id) { outcome ->
            outcome.exceptionOrNull()?.let { error ->
                Log.w(TAG, "Offline playback preparation failed for $id.", error)
            }
        }

        val uri = Uri.parse(
            "content://" + Raven23PlayerMediaProvider.AUTHORITY +
                "/downloads/" + Uri.encode(id) + "/video",
        )
        val deadline = android.os.SystemClock.elapsedRealtime() + PLAYABLE_PREFIX_WAIT_MS
        val poll = object : Runnable {
            override fun run() {
                val current = store.getDownload(id)
                if (current == null || current.state == Download.STATE_FAILED) {
                    result.error("EXPORT_FAILED", "The download or its media preparation failed.", null)
                    return
                }

                val complete = exporter.existingExport(id)
                if (complete != null) {
                    result.success(complete.absolutePath)
                    return
                }

                exporter.terminalFailureMessage(id)?.let { message ->
                    result.error("EXPORT_FAILED", message, null)
                    return
                }

                // A growing MP4 is a preview only while the original source is
                // still downloading. Once DownloadManager says COMPLETED, only
                // the fully validated final MP4 may be opened.
                if (current.state != Download.STATE_COMPLETED &&
                    exporter.playablePartialExport(id) != null
                ) {
                    result.success(uri.toString())
                    return
                }

                if (android.os.SystemClock.elapsedRealtime() >= deadline) {
                    result.error(
                        "PLAYABLE_PREFIX_PENDING",
                        "The first complete playable video segment has not arrived yet. The download is continuing; try again shortly.",
                        null,
                    )
                    return
                }
                mainHandler.postDelayed(this, PLAYABLE_PREFIX_POLL_MS)
            }
        }
        mainHandler.post(poll)
    }

    private fun exportProgress(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        if (id.isNullOrBlank()) {
            result.error("INVALID_ID", "A download id is required.", null)
            return
        }
        runResult(result) { exporter.progress(id) }
    }

    private fun withExportedFile(
        call: MethodCall,
        result: MethodChannel.Result,
        operation: (File) -> Unit,
    ) {
        val id = call.argument<String>("id")
        if (id.isNullOrBlank()) {
            result.error("INVALID_ID", "A download id is required.", null)
            return
        }
        requestVideoExport(id) { exported ->
            mainHandler.post {
                exported.fold(
                    onSuccess = { file ->
                        try {
                            operation(file)
                        } catch (error: Exception) {
                            result.error("EXPORT_ACTION_FAILED", error.message, null)
                        }
                    },
                    onFailure = { error ->
                        result.error(
                            (error as? StreamDownloadExportException)?.code ?: "EXPORT_FAILED",
                            error.message,
                            causeSummary(error),
                        )
                    },
                )
            }
        }
    }

    private fun queueCompletedDownloads() {
        runCatching {
            store.getDownloads()
                .filter { download ->
                    download.bytesDownloaded > 0L &&
                        download.state in setOf(
                            Download.STATE_DOWNLOADING,
                            Download.STATE_COMPLETED,
                        )
                }
                .forEach { queueAutomaticExport(it.request.id) }
        }.onFailure { error ->
            Log.w(TAG, "Could not scan active/completed downloads for offline preparation.", error)
        }
    }

    private fun queueAutomaticExport(downloadId: String) {
        if (!automaticExportIds.add(downloadId)) return
        if (exporter.terminalFailureMessage(downloadId) != null) return
        if (exporter.existingExport(downloadId) != null) return
        requestVideoExport(downloadId) { exported ->
            exported.exceptionOrNull()?.let { error ->
                Log.w(TAG, "Automatic offline preparation failed for $downloadId.", error)
            }
            // Keep the ID latched for this download lifetime. DownloadManager
            // emits many progress callbacks; a failed/early-ended export must
            // not be restarted from byte zero on each callback.
        }
    }

    private fun requestVideoExport(
        downloadId: String,
        callback: (Result<File>) -> Unit,
    ) {
        val active = activeVideoExport
        if (active?.id == downloadId) {
            active.callbacks.add(callback)
            return
        }
        val queued = queuedVideoExports[downloadId]
        if (queued != null) {
            queued.callbacks.add(callback)
            return
        }
        val pending = PendingVideoExport(
            id = downloadId,
            callbacks = mutableListOf(callback),
        )
        queuedVideoExports[downloadId] = pending
        pendingVideoExports.addLast(pending)
        exporter.markQueued(downloadId)
        drainVideoExports()
    }

    private fun drainVideoExports() {
        if (activeVideoExport != null) return
        val next = pendingVideoExports.pollFirst() ?: return
        queuedVideoExports.remove(next.id)
        activeVideoExport = next
        exporter.export(next.id) { exported ->
            mainHandler.post {
                if (activeVideoExport !== next) return@post
                activeVideoExport = null
                next.callbacks.forEach { callback ->
                    runCatching { callback(exported) }
                }
                drainVideoExports()
            }
        }
    }

    private fun discardQueuedVideoExport(downloadId: String) {
        val queued = queuedVideoExports.remove(downloadId) ?: return
        pendingVideoExports.remove(queued)
    }

    private fun enqueue(call: MethodCall, result: MethodChannel.Result) {
        val arguments = call.arguments as? Map<*, *> ?: run {
            result.error("INVALID_ARGUMENTS", "Download arguments are required.", null)
            return
        }
        val id = arguments["id"] as? String
        val existing = id?.takeIf { it.isNotBlank() }?.let(store::getDownload)
        if (existing?.state == Download.STATE_COMPLETED) {
            result.error("ALREADY_DOWNLOADED", "This title is already downloaded.", null)
            return
        }
        if (id.isNullOrBlank()) {
            result.error("INVALID_ID", "A download id is required.", null)
            return
        }
        if (pendingEnqueues.containsKey(id)) {
            result.error("ENQUEUE_IN_PROGRESS", "This download is already being prepared.", null)
            return
        }
        if (existing != null) {
            val stored = StreamDownloadStore.requestMetadata(existing.request)
            val storedTrack = stored.optJSONObject("audioTrack")?.let(DownloadSourceResolver::jsonMap)
            if (storedTrack != arguments["audioTrack"]) {
                result.error("DOWNLOAD_AUDIO_CONFLICT", "Remove the existing download before changing its audio.", null)
                return
            }
            val source = arguments["source"] as? Map<*, *>
            val oldSource = stored.optJSONObject("source")
            val sameSource = if (source != null && oldSource != null) {
                listOf("providerId", "server", "quality", "apiBaseUrl").all {
                    oldSource.optString(it) == source[it]?.toString().orEmpty()
                }
            } else source == null && oldSource == null && existing.request.uri.toString() == arguments["url"]
            if (!sameSource || stored.optString("quality") != arguments["quality"] || stored.optString("format") != arguments["format"]) {
                result.error("DOWNLOAD_SOURCE_CONFLICT", "This title already has a different download source or quality.", null)
                return
            }
            // Resume the original Media3 job. Never merge stream keys from a
            // refreshed manifest, or overwrite its recovery/cache history.
            val existingEstimate = stored.optLong("estimatedDownloadBytes").takeIf { it > 0L }
            val available = appContext.filesDir.usableSpace
            if (!hasEnoughStorageToResume(available, existingEstimate, existing.bytesDownloaded)) {
                result.error("STORAGE_LOW", storageMessage(available, existingEstimate, existing.bytesDownloaded), null)
                return
            }
            runResult(result) {
                DownloadService.sendAddDownload(appContext, StreamDownloadService::class.java,
                    checkNotNull(store.originalRequest(id)), true)
                null
            }
            return
        }
        val requestedEstimate = (arguments["estimatedDownloadBytes"] as? Number)?.toLong()
        val availableBeforePrepare = appContext.filesDir.usableSpace
        if (!hasEnoughStorageToStart(availableBeforePrepare, requestedEstimate)) {
            result.error(
                "STORAGE_LOW",
                storageMessage(availableBeforePrepare, requestedEstimate),
                null,
            )
            return
        }
        val token = Any()
        pendingEnqueues[id] = token
        store.prepareRequest(arguments) { prepared ->
            mainHandler.post {
                if (pendingEnqueues[id] !== token) {
                    result.error("ENQUEUE_CANCELLED", "The download was removed while preparing.", null)
                    return@post
                }
                pendingEnqueues.remove(id)
                prepared.fold(
                    onSuccess = { request ->
                        try {
                            val metadata = StreamDownloadStore.requestMetadata(request)
                            val estimate = metadata.optLong("estimatedDownloadBytes").takeIf { it > 0L }
                            val available = appContext.filesDir.usableSpace
                            if (!hasEnoughStorageToStart(available, estimate)) {
                                result.error("STORAGE_LOW", storageMessage(available, estimate), null)
                                return@fold
                            }
                            DownloadService.sendAddDownload(
                                appContext,
                                StreamDownloadService::class.java,
                                request,
                                true,
                            )
                            result.success(null)
                            emitDownloads()
                        } catch (error: Exception) {
                            result.error("ENQUEUE_FAILED", error.message, null)
                        }
                    },
                    onFailure = { error ->
                        result.error("PREPARE_FAILED", error.message, null)
                    },
                )
            }
        }
    }

    private fun resumeDownload(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        if (id.isNullOrBlank()) {
            result.error("INVALID_ID", "A download id is required.", null)
            return
        }
        val download = store.getDownload(id)
        if (download == null) {
            result.error("DOWNLOAD_ERROR", "Download not found: $id", null)
            return
        }
        val metadata = StreamDownloadStore.requestMetadata(download.request)
        val estimate = metadata.optLong("estimatedDownloadBytes").takeIf { it > 0L }
        val available = appContext.filesDir.usableSpace
        if (!hasEnoughStorageToResume(available, estimate, download.bytesDownloaded)) {
            result.error("STORAGE_LOW", storageMessage(available, estimate, download.bytesDownloaded), null)
            return
        }
        runResult(result) {
            DownloadService.sendSetStopReason(
                appContext,
                StreamDownloadService::class.java,
                id,
                Download.STOP_REASON_NONE,
                false,
            )
            null
        }
    }

    private fun retryDownload(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        if (id.isNullOrBlank()) {
            result.error("INVALID_ID", "A download id is required.", null)
            return
        }
        val download = store.getDownload(id)
        val request = store.originalRequest(id)
        if (download == null || request == null) {
            result.error("DOWNLOAD_ERROR", "Download not found: $id", null)
            return
        }

        // If the original media source is already complete, retry only the
        // failed MP4 verification/remux from the durable Media3 cache. Never
        // re-enqueue the original URL and download the full movie again.
        if (!shouldRequeueSourceForOfflineRetry(download.state)) {
            exporter.existingExport(id)?.let {
                result.success(null)
                emitDownloads()
                return
            }
            exporter.resetAfterExplicitRetry(id)
            automaticExportIds.remove(id)
            discardQueuedVideoExport(id)
            automaticExportIds.add(id)
            requestVideoExport(id) { retry ->
                retry.exceptionOrNull()?.let { error ->
                    Log.w(TAG, "Cached offline export retry failed for $id.", error)
                }
                emitDownloads()
            }
            result.success(null)
            return
        }

        exporter.resetAfterExplicitRetry(id)
        automaticExportIds.remove(id)
        discardQueuedVideoExport(id)
        val metadata = StreamDownloadStore.requestMetadata(request)
        val estimate = metadata.optLong("estimatedDownloadBytes").takeIf { it > 0L }
        val available = appContext.filesDir.usableSpace
        if (!hasEnoughStorageToResume(available, estimate, download.bytesDownloaded)) {
            result.error("STORAGE_LOW", storageMessage(available, estimate, download.bytesDownloaded), null)
            return
        }
        runResult(result) {
            DownloadService.sendAddDownload(
                appContext,
                StreamDownloadService::class.java,
                request,
                true,
            )
            null
        }
    }

    private fun storageMessage(
        available: Long,
        estimate: Long?,
        alreadyDownloaded: Long = 0L,
    ): String {
        val remainingEstimate = estimate?.let {
            (it - alreadyDownloaded.coerceAtLeast(0L)).coerceAtLeast(0L)
        } ?: 0L
        val required = OFFLINE_STORAGE_RESERVE_BYTES + remainingEstimate
        val shortfall = (required - available).coerceAtLeast(1L)
        return "Not enough free storage. Available: " +
            android.text.format.Formatter.formatShortFileSize(appContext, available) +
            "; required for the remaining download and the 200 MB safety reserve: " +
            android.text.format.Formatter.formatShortFileSize(appContext, required) +
            ". Free about " +
            android.text.format.Formatter.formatShortFileSize(appContext, shortfall) +
            " and tap Resume or Recheck."
    }

    private fun withId(
        call: MethodCall,
        result: MethodChannel.Result,
        operation: (String) -> Unit,
    ) {
        val id = call.argument<String>("id")
        if (id.isNullOrBlank()) {
            result.error("INVALID_ID", "A download id is required.", null)
            return
        }
        runResult(result) {
            operation(id)
            null
        }
    }

    private fun runResult(result: MethodChannel.Result, operation: () -> Any?) {
        try {
            result.success(operation())
        } catch (error: Exception) {
            result.error("DOWNLOAD_ERROR", error.message, null)
        }
    }

    /** The cause chain, so error reports say why an export failed. */
    private fun causeSummary(error: Throwable): String? =
        error.causes().drop(1).joinToString(" <- ") { cause ->
            val code = (cause as? ExportException)?.let { "[${it.errorCodeName}]" }.orEmpty()
            "${cause.javaClass.simpleName}$code: ${cause.message}"
        }.ifEmpty { null }

    private fun downloadMaps(): List<Map<String, Any?>> =
        store.getDownloads().map { download ->
            val item = store.downloadToMap(download).toMutableMap()
            if (download.state == Download.STATE_COMPLETED) {
                exporter.terminalFailureMessage(download.request.id)?.let { message ->
                    // Keep the completed source bytes/cache, but do not label
                    // an unverified or truncated media export as a full title.
                    item["state"] = "failed"
                    item["error"] = message
                }
            }
            item
        }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSink = events
        queueCompletedDownloads()
        if (!polling) {
            polling = true
            // The first event must be based on the same live snapshot used by
            // subsequent progress samples, not a stale SQLite-only read.
            downloadManagerHandler.post(progressPoller)
        } else {
            downloadManagerHandler.post {
                store.refreshCurrentDownloadsSnapshot()
                emitDownloads()
            }
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
        polling = false
        downloadManagerHandler.removeCallbacks(progressPoller)
    }

    private val progressPoller = object : Runnable {
        override fun run() {
            if (!polling) return
            // DownloadManager.Listener does not emit byte-level progress
            // callbacks. Sample its live state on its required application
            // looper, then publish the same snapshot to every Flutter page.
            store.refreshCurrentDownloadsSnapshot()
            emitDownloads()
            downloadManagerHandler.postDelayed(this, 750L)
        }
    }

    private fun emitDownloads() {
        val sink = eventSink ?: return
        try {
            sink.success(downloadMaps())
        } catch (error: Exception) {
            sink.error("DOWNLOAD_QUERY_FAILED", error.message, null)
        }
    }

    override fun onInitialized(downloadManager: DownloadManager) {
        store.refreshCurrentDownloadsSnapshot()
        queueCompletedDownloads()
        emitDownloads()
    }

    override fun onDownloadChanged(
        downloadManager: DownloadManager,
        download: Download,
        finalException: Exception?,
    ) {
        store.updateCurrentDownloadSnapshot(download)
        exporter.onDownloadStateChanged(download)
        if (download.bytesDownloaded > 0L &&
            download.state in setOf(Download.STATE_DOWNLOADING, Download.STATE_COMPLETED)
        ) {
            queueAutomaticExport(download.request.id)
        }
        emitDownloads()
    }

    override fun onDownloadRemoved(downloadManager: DownloadManager, download: Download) {
        store.removeCurrentDownloadSnapshot(download.request.id)
        automaticExportIds.remove(download.request.id)
        discardQueuedVideoExport(download.request.id)
        exporter.deleteExport(download.request.id)
        emitDownloads()
    }

    companion object {
        private const val TAG = "StreamDownloadsBridge"
        private const val METHOD_CHANNEL = "com.m5ham3ds.raven23/stream_downloads"
        private const val EVENT_CHANNEL = "com.m5ham3ds.raven23/stream_download_events"
        private const val USER_PAUSED = 1
        private const val COPY_BUFFER_BYTES = 1024 * 1024
        private const val LEGACY_WRITE_PERMISSION_REQUEST = 4_304
        private const val PLAYABLE_PREFIX_WAIT_MS = 15L * 60L * 1000L
        private const val PLAYABLE_PREFIX_POLL_MS = 200L
    }

    private data class PendingVideoExport(
        val id: String,
        val callbacks: MutableList<(Result<File>) -> Unit>,
    )

    private data class PendingLegacySave(
        val call: MethodCall,
        val result: MethodChannel.Result,
    )
}
