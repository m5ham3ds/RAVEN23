package com.m5ham3ds.raven23.downloads

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.DataSourceInputStream
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.NoOpCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.dash.offline.DashDownloader
import androidx.media3.exoplayer.hls.offline.HlsDownloader
import androidx.media3.exoplayer.offline.DefaultDownloadIndex
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.offline.DownloadHelper
import androidx.media3.exoplayer.offline.DownloadManager
import androidx.media3.exoplayer.offline.DownloadProgress
import androidx.media3.exoplayer.offline.DownloadRequest
import androidx.media3.exoplayer.offline.Downloader
import androidx.media3.exoplayer.offline.DownloaderFactory
import androidx.media3.exoplayer.offline.ProgressiveDownloader

import androidx.media3.exoplayer.scheduler.Requirements
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.io.File
import java.nio.charset.StandardCharsets
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

internal fun mergeCurrentDownloadSnapshots(
    persistedDownloads: List<Download>,
    currentDownloads: List<Download>,
): List<Download> {
    val merged = linkedMapOf<String, Download>()
    persistedDownloads.forEach { merged[it.request.id] = it }
    // DownloadManager snapshots contain live byte-level progress and take
    // precedence over the last value persisted in DownloadIndex/SQLite.
    currentDownloads.forEach { merged[it.request.id] = it }
    return merged.values.toList()
}

internal fun cacheOnlyReadFlags(): Int = 0

internal fun progressiveMimeType(format: String): String = when (format.trim().lowercase()) {
    "mp4", "progressive", "unknown" -> MimeTypes.VIDEO_MP4
    "webm" -> MimeTypes.VIDEO_WEBM
    else -> throw IllegalArgumentException(
        "Unsupported progressive stream format: $format",
    )
}

internal fun canCopyProgressiveMp4FromCache(
    state: Int,
    mimeType: String?,
    contentLength: Long,
    bytesDownloaded: Long,
): Boolean =
    state == Download.STATE_COMPLETED &&
        mimeType == MimeTypes.VIDEO_MP4 &&
        contentLength > 0L &&
        contentLength == bytesDownloaded

@UnstableApi
class StreamDownloadStore private constructor(context: Context) {
    private val appContext = context.applicationContext
    private val databaseProvider = StandaloneDatabaseProvider(appContext)
    private val downloadIndex = DefaultDownloadIndex(databaseProvider)
    private val downloadExecutor: ExecutorService = Executors.newFixedThreadPool(4)
    @Volatile
    private var currentDownloadsSnapshot: Map<String, Download> = emptyMap()
    @Volatile
    private var terminalDownloadsSnapshot: Map<String, Download> = emptyMap()
    private val subtitleDirectory = File(appContext.filesDir, "offline_subtitles")

    private val recovery = DownloadRecoveryState(File(appContext.filesDir, "offline_requests"))
    private val sourceResolver = DownloadSourceResolver()

    val cache = SimpleCache(
        File(appContext.filesDir, "offline_streams"),
        NoOpCacheEvictor(),
        databaseProvider,
    )

    val downloadManager = DownloadManager(
        appContext,
        downloadIndex,
        DownloaderFactory { request ->
            RecoveringDownloader(request, recovery,
                create = { current, previous -> createDownloader(current, previous) },
                refresh = ::refreshRequest,
                clearCache = { current ->
                    val namespace = DownloadRecoveryState.namespace(current)
                    if (namespace.isNotEmpty()) {
                        cache.keys.filter { it.startsWith(namespace) }.forEach(cache::removeResource)
                    }
                },
            )
        },
    ).apply {
        maxParallelDownloads = 2
        requirements = Requirements(Requirements.NETWORK)
    }

    fun prepareRequest(
        arguments: Map<*, *>,
        callback: (Result<DownloadRequest>) -> Unit,
    ) {
        val id = arguments["id"] as? String
        val url = arguments["url"] as? String
        val format = arguments["format"] as? String
        if (id.isNullOrBlank() || url.isNullOrBlank() || format.isNullOrBlank()) {
            callback(Result.failure(IllegalArgumentException("A download id, URL, and format are required.")))
            return
        }

        val metadata = metadataJson(arguments)
        val normalizedFormat = format.trim().lowercase()
        if (normalizedFormat !in setOf("hls", "dash")) {
            val mimeType = try {
                progressiveMimeType(normalizedFormat)
            } catch (error: Exception) {
                callback(Result.failure(error))
                return
            }
            if (metadata.optJSONObject("source") != null &&
                metadata.optJSONArray("selectedTracks") == null) {
                metadata.put("selectedTracks", JSONArray())
            }
            // Progressive downloads do not expose selectable manifest audio
            // tracks. Fetch an optional subtitle before serializing the request
            // so its offline path/name are retained in DownloadRequest.data.
            val callbackHandler = Handler(Looper.getMainLooper())
            downloadExecutor.execute {
                runCatching { downloadSubtitle(arguments, id, metadata) }
                val request = runCatching {
                    DownloadRequest.Builder(id, Uri.parse(url))
                        .setMimeType(mimeType)
                        .setData(metadata.toString().toByteArray(StandardCharsets.UTF_8))
                        .build()
                }
                callbackHandler.post { callback(request) }
            }
            return
        }
        val helper = try {
            createHelper(arguments, id, url, normalizedFormat)
        } catch (error: Exception) {
            callback(Result.failure(error))
            return
        }

        val handler = Handler(Looper.getMainLooper())
        val finished = AtomicBoolean(false)
        fun complete(result: Result<DownloadRequest>) {
            if (!finished.compareAndSet(false, true)) return
            handler.removeCallbacksAndMessages(helper)
            helper.release()
            callback(result)
        }
        handler.postAtTime(
            { complete(Result.failure(IOException("Download preparation timed out."))) },
            helper,
            android.os.SystemClock.uptimeMillis() + 60_000L,
        )
        helper.prepare(object : DownloadHelper.Callback {
            override fun onPrepared(helper: DownloadHelper, tracksInfoAvailable: Boolean) {
                if (finished.get()) return
                try {
                    val selection = arguments["audioTrack"] as? Map<*, *>
                    val rawSelectedVideoHeight = arguments["selectedVideoHeight"]
                    val selectedVideoHeight = (rawSelectedVideoHeight as? Number)?.toInt()
                    if (rawSelectedVideoHeight != null && rawSelectedVideoHeight != JSONObject.NULL) {
                        check(selectedVideoHeight != null && selectedVideoHeight > 0) {
                            "The selected video quality is invalid."
                        }
                    }
                    if (selectedVideoHeight != null || selection != null) {
                        check(tracksInfoAvailable) {
                            "The selected video/audio tracks are unavailable in this manifest."
                        }
                        check(helper.periodCount > 0) {
                            "The selected video/audio track information is unavailable."
                        }
                        for (period in 0 until helper.periodCount) {
                            var parameters = trackParameters(arguments)
                            if (selectedVideoHeight != null) {
                                val videoOverride = DownloadVideoTracks.exactOverride(
                                    helper.getTracks(period),
                                    selectedVideoHeight,
                                )
                                parameters = parameters.buildUpon()
                                    .setOverrideForType(videoOverride)
                                    .build()
                            }
                            val audioOverride = if (selection != null) {
                                val selected = DownloadAudioTracks.findOverride(
                                    helper.getTracks(period),
                                    selection,
                                )
                                // Never silently substitute the default language if a manifest changed.
                                checkNotNull(selected) {
                                    "The selected audio track is no longer available."
                                }
                                parameters = parameters.buildUpon()
                                    .setOverrideForType(selected)
                                    .build()
                                selected
                            } else {
                                null
                            }
                            helper.replaceTrackSelections(period, parameters)
                            if (selectedVideoHeight != null) {
                                check(
                                    DownloadVideoTracks.hasSelectedHeight(
                                        helper.getTracks(period),
                                        selectedVideoHeight,
                                    ),
                                ) {
                                    "The exact selected ${selectedVideoHeight}p rendition could not be selected."
                                }
                            }
                            if (audioOverride != null) {
                                check(helper.getTracks(period).groups.any { group ->
                                    group.mediaTrackGroup == audioOverride.mediaTrackGroup &&
                                        audioOverride.trackIndices.all { group.isTrackSelected(it) }
                                }) {
                                    "The selected audio track could not be selected for download."
                                }
                            }
                        }
                    }
                    if (normalizedFormat == "hls" || normalizedFormat == "dash") {
                        val manifestDurationMs = checkNotNull(
                            offlineManifestDurationMs(helper.manifest),
                        ) {
                            if (normalizedFormat == "hls") {
                                "The HLS playlist is not a finite VOD playlist. RAVEN23 requires an ENDLIST and a known duration; a live or partial playlist cannot be marked as a completed download."
                            } else {
                                "The DASH manifest is dynamic or has no finite duration. RAVEN23 cannot safely mark it as a complete offline download."
                            }
                        }
                        val expectedDurationMs = metadata.optLong("expectedDurationMs", 0L)
                        check(
                            expectedDurationMs <= 0L ||
                                isOfflineManifestDurationCompatible(
                                    manifestDurationMs,
                                    expectedDurationMs,
                                ),
                        ) {
                            "The selected source duration does not match the requested movie or episode. The download was not queued, preventing a short clip from being marked as the full title."
                        }
                        metadata.put("manifestDurationMs", manifestDurationMs)
                    }
                    if (metadata.optJSONObject("source") != null) {
                        check(tracksInfoAvailable) { "The original download tracks are unavailable." }
                        val expected = metadata.optJSONArray("selectedTracks")
                        if (expected != null) {
                            DownloadTrackIdentity.restore(helper, expected, trackParameters(arguments))
                        }
                        if (selectedVideoHeight != null) {
                            for (period in 0 until helper.periodCount) {
                                check(
                                    DownloadVideoTracks.hasSelectedHeight(
                                        helper.getTracks(period),
                                        selectedVideoHeight,
                                    ),
                                ) {
                                    "The original exact video rendition is no longer available."
                                }
                            }
                        }
                        metadata.put("selectedTracks", DownloadTrackIdentity.capture(helper))
                    }
                } catch (error: Exception) {
                    complete(Result.failure(error))
                    return
                }
                // DownloadHelper (and its DefaultTrackSelector) is bound to the
                // looper on which preparation completes. Subtitle I/O belongs
                // on the worker pool, but getDownloadRequest() and release()
                // must return to this looper or Media3 throws and terminates
                // the process.
                val helperHandler = Handler(
                    checkNotNull(Looper.myLooper()) {
                        "DownloadHelper prepared without an application looper."
                    },
                )
                downloadExecutor.execute {
                    try {
                        downloadSubtitle(arguments, id, metadata)
                    } catch (error: Exception) {
                        helperHandler.post {
                            complete(Result.failure(error))
                        }
                        return@execute
                    }
                    helperHandler.post {
                        if (finished.get()) return@post
                        val preparedRequest = runCatching {
                            helper.getDownloadRequest(
                                id,
                                metadata.toString().toByteArray(StandardCharsets.UTF_8),
                            )
                        }
                        complete(preparedRequest)
                    }
                }
            }

            override fun onPrepareError(helper: DownloadHelper, error: java.io.IOException) {
                complete(Result.failure(error))
            }
        })
    }

    /** Media3 reads HLS EXT-X-MEDIA, DASH adaptation sets and in-band audio. */
    fun getAudioTracks(arguments: Map<*, *>, callback: (Result<List<Map<String, Any?>>>) -> Unit) {
        val format = (arguments["format"] as? String)?.trim()?.lowercase()
        if (format !in setOf("hls", "dash")) {
            callback(Result.success(emptyList()))
            return
        }
        val helper = try {
            createHelper(
                arguments,
                "audio_inspection",
                requireNotNull(arguments["url"] as? String),
                requireNotNull(arguments["format"] as? String),
            )
        } catch (error: Exception) {
            callback(Result.failure(error))
            return
        }
        val handler = Handler(Looper.getMainLooper())
        var finished = false
        val timeout = Runnable {
            finished = true
            helper.release()
            callback(Result.failure(java.io.IOException("Audio inspection timed out.")))
        }
        handler.postDelayed(timeout, 30_000L)
        helper.prepare(object : DownloadHelper.Callback {
            override fun onPrepared(helper: DownloadHelper, tracksInfoAvailable: Boolean) {
                if (finished) return
                finished = true
                handler.removeCallbacks(timeout)
                val result = runCatching {
                    if (tracksInfoAvailable && helper.periodCount > 0) {
                        DownloadAudioTracks.choices(helper.getTracks(0))
                    } else {
                        emptyList()
                    }
                }
                helper.release()
                callback(result)
            }

            override fun onPrepareError(helper: DownloadHelper, error: java.io.IOException) {
                if (finished) return
                finished = true
                handler.removeCallbacks(timeout)
                helper.release()
                callback(Result.failure(error))
            }
        })
    }

    private fun trackParameters(arguments: Map<*, *>): TrackSelectionParameters {
        val selectedVideoHeight = (arguments["selectedVideoHeight"] as? Number)?.toInt()
            ?.takeIf { it > 0 }
        val maxVideoHeight = selectedVideoHeight
            ?: (arguments["maxVideoHeight"] as? Number)?.toInt()?.takeIf { it > 0 }

        return TrackSelectionParameters.Builder(appContext)
            // Explicit quality selection is a pinned track override, not adaptive
            // highest-bitrate selection. The generic Auto policy remains limited
            // to calls that do not carry a concrete requested height.
            .setForceHighestSupportedBitrate(selectedVideoHeight == null)
            .setPreferredAudioLanguages(*preferredAudioLanguages(arguments).toTypedArray())
            .apply {
                if (maxVideoHeight != null) {
                    setMaxVideoSize(Int.MAX_VALUE, maxVideoHeight)
                }
            }
            .build()
    }

    private fun preferredAudioLanguages(arguments: Map<*, *>): List<String> {
        val configured = (arguments["audioLanguages"] as? List<*>)
            ?.mapNotNull { (it as? String)?.trim()?.takeIf { language -> language.isNotEmpty() } }
            ?.distinct()
            .orEmpty()
        return configured.ifEmpty { listOf("en") }
    }

    private fun createHelper(arguments: Map<*, *>, id: String, url: String, format: String): DownloadHelper {
        val mimeType = when (format.lowercase()) {
            "hls" -> MimeTypes.APPLICATION_M3U8
            "dash" -> MimeTypes.APPLICATION_MPD
            else -> {
                throw IllegalArgumentException("Unsupported stream format: $format")
            }
        }
        val headers = metadataHeaders(metadataJson(arguments))
        val httpFactory = httpFactory(headers)
        val mediaItem = MediaItem.Builder()
            .setUri(Uri.parse(url))
            .setMimeType(mimeType)
            .setMediaId(id)
            .build()
        return DownloadHelper.Factory()
            .setRenderersFactory(DefaultRenderersFactory(appContext))
            .setDataSourceFactory(httpFactory)
            .setTrackSelectionParameters(trackParameters(arguments))
            .create(mediaItem)
    }

    fun originalRequest(id: String): DownloadRequest? = downloadIndex.getDownload(id)?.request

    /**
     * Must be called on DownloadManager.applicationLooper. Media3 progress
     * samples are intentionally cached here so cache readers and Flutter's
     * event stream can consume the same fresh snapshot from any thread.
     */
    fun refreshCurrentDownloadsSnapshot() {
        val current = downloadManager.currentDownloads.associateBy { it.request.id }
        currentDownloadsSnapshot = current
        if (current.isNotEmpty()) {
            // A resumed/retried item becomes active again and supersedes its
            // previously terminal snapshot.
            terminalDownloadsSnapshot = terminalDownloadsSnapshot.toMutableMap().apply {
                current.keys.forEach { remove(it) }
            }
        }
    }

    /** Called by DownloadManager.Listener on its application looper. */
    fun updateCurrentDownloadSnapshot(download: Download) {
        val id = download.request.id
        if (download.state == Download.STATE_COMPLETED || download.state == Download.STATE_FAILED) {
            currentDownloadsSnapshot = currentDownloadsSnapshot.toMutableMap().apply { remove(id) }
            terminalDownloadsSnapshot = terminalDownloadsSnapshot.toMutableMap().apply { put(id, download) }
        } else {
            terminalDownloadsSnapshot = terminalDownloadsSnapshot.toMutableMap().apply { remove(id) }
            currentDownloadsSnapshot = currentDownloadsSnapshot.toMutableMap().apply { put(id, download) }
        }
    }

    fun removeCurrentDownloadSnapshot(downloadId: String) {
        currentDownloadsSnapshot = currentDownloadsSnapshot.toMutableMap().apply { remove(downloadId) }
        terminalDownloadsSnapshot = terminalDownloadsSnapshot.toMutableMap().apply { remove(downloadId) }
    }

    fun getDownload(id: String): Download? {
        val current = currentDownloadsSnapshot[id]
            ?: terminalDownloadsSnapshot[id]
            ?: downloadIndex.getDownload(id)
            ?: return null
        return effectiveDownload(current)
    }

    private fun effectiveDownload(download: Download): Download {
        val resolved = runCatching { recovery.current(download.request) }
        val current = resolved.getOrDefault(download.request)
        if (current == download.request && resolved.isSuccess) return download
        return Download(current, if (resolved.isSuccess) download.state else Download.STATE_FAILED, download.startTimeMs, download.updateTimeMs,
            download.contentLength, download.stopReason,
            if (resolved.isSuccess) download.failureReason else Download.FAILURE_REASON_UNKNOWN,
            DownloadProgress().apply {
                bytesDownloaded = download.bytesDownloaded
                percentDownloaded = download.percentDownloaded
            })
    }

    fun getDownloads(): List<Download> {
        val persisted = mutableListOf<Download>()
        downloadIndex.getDownloads().use { cursor ->
            while (cursor.moveToNext()) persisted.add(cursor.download)
        }
        val terminal = terminalDownloadsSnapshot.values.toList()
        val current = currentDownloadsSnapshot.values.toList()
        val withTerminal = mergeCurrentDownloadSnapshots(persisted, terminal)
        return mergeCurrentDownloadSnapshots(withTerminal, current).map(::effectiveDownload)
    }

    fun readOnlyCacheFactory(request: DownloadRequest): CacheDataSource.Factory = CacheDataSource.Factory()
        .setCache(cache)
        .setCacheKeyFactory(DownloadCacheReuse.keyFactory(DownloadRecoveryState.namespace(request)))
        .setUpstreamDataSourceFactory(null)
        .setCacheWriteDataSinkFactory(null)
        .setFlags(cacheOnlyReadFlags())

    fun waitingReadOnlyCacheFactory(request: DownloadRequest, downloadId: String): DataSource.Factory =
        CacheWaitingDataSourceFactory(
            cacheFactory = readOnlyCacheFactory(request),
            downloadState = { getDownload(downloadId)?.state },
        )

    fun copyCompletedProgressiveMp4To(
        download: Download,
        destination: File,
    ): Boolean {
        if (!canCopyProgressiveMp4FromCache(
                download.state,
                download.request.mimeType,
                download.contentLength,
                download.bytesDownloaded,
            )
        ) return false
        val length = download.contentLength
        val dataSource = readOnlyCacheFactory(download.request).createDataSource()
        val dataSpec = DataSpec.Builder()
            .setUri(download.request.uri)
            .setLength(length)
            .build()
        return try {
            DataSourceInputStream(dataSource, dataSpec).use { input ->
                destination.outputStream().buffered().use { output ->
                    val buffer = ByteArray(1024 * 1024)
                    var copied = 0L
                    while (copied < length) {
                        val read = input.read(buffer, 0, minOf(buffer.size.toLong(), length - copied).toInt())
                        if (read <= 0) return false
                        output.write(buffer, 0, read)
                        copied += read
                    }
                    output.flush()
                }
            }
            destination.isFile && destination.length() == length
        } catch (_: Exception) {
            destination.delete()
            false
        }
    }

    fun downloadToMap(download: Download): Map<String, Any?> {
        val metadata = requestMetadata(download.request)
        val state = when (download.state) {
            Download.STATE_QUEUED -> "queued"
            Download.STATE_STOPPED -> "stopped"
            Download.STATE_DOWNLOADING -> "downloading"
            Download.STATE_COMPLETED -> "completed"
            Download.STATE_FAILED -> "failed"
            Download.STATE_REMOVING -> "removing"
            Download.STATE_RESTARTING -> "restarting"
            else -> "unknown"
        }
        val percent = download.percentDownloaded
            .takeIf { !it.isNaN() && it >= 0f }
            ?.toDouble() ?: if (download.state == Download.STATE_COMPLETED) 100.0 else 0.0
        return mapOf(
            "id" to download.request.id,
            "title" to metadata.optString("title", "Untitled"),
            "subtitle" to metadata.optString("subtitle").ifBlank { null },
            "mediaType" to metadata.optString("mediaType", "video"),
            "quality" to metadata.optString("quality", "Auto"),
            "audioTrackName" to metadata.optString("audioTrackName").ifBlank { null },
            "posterUrl" to metadata.optString("posterUrl").ifBlank { null },
            "subtitleRequested" to metadata.optBoolean("subtitleRequested", false),
            "subtitleStatus" to metadata.optString("subtitleStatus", "none"),
            "seasonEpisodes" to jsonRowsToMaps(metadata.optJSONArray("seasonEpisodes")),
            "allSeasons" to jsonRowsToMaps(metadata.optJSONArray("allSeasons")),
            "seriesPosterPath" to metadata.optString("seriesPosterPath").ifBlank { null },
            "seriesBackdropPath" to metadata.optString("seriesBackdropPath").ifBlank { null },
            "state" to state,
            "progress" to percent,
            "bytesDownloaded" to download.bytesDownloaded,
            "contentLength" to download.contentLength,
            "createdAt" to download.startTimeMs,
            "error" to when {
                download.state == Download.STATE_FAILED -> "The download failed. Retry to try again."
                download.stopReason == STORAGE_LOW_STOP_REASON -> "Paused automatically: free storage reached 200 MB. Free space and tap Resume."
                else -> null
            },
            "contentId" to metadata.optInt("contentId").takeIf { it > 0 },
            "seasonNumber" to metadata.optInt("seasonNumber").takeIf { it >= 0 },
            "episodeNumber" to metadata.optInt("episodeNumber").takeIf { it >= 0 },
            "offlineSubtitlePath" to metadata.optString("offlineSubtitlePath").ifBlank { null },
            "offlineSubtitleName" to metadata.optString("offlineSubtitleName").ifBlank { null },
            "expectedDurationMs" to metadata.optLong("expectedDurationMs").takeIf { it > 0L },
            "manifestDurationMs" to metadata.optLong("manifestDurationMs").takeIf { it > 0L },
            "estimatedDownloadBytes" to metadata.optLong("estimatedDownloadBytes").takeIf { it > 0L },
            "streamIdentity" to metadata.optJSONObject("streamIdentity")?.let { identity ->
                buildMap<String, Any?> {
                    val keys = identity.keys()
                    while (keys.hasNext()) {
                        val key = keys.next()
                        put(key, identity.opt(key))
                    }
                }
            },
        )
    }

    fun subtitleFileForExport(id: String, request: DownloadRequest? = null): File? {
        val root = subtitleDirectory.canonicalFile
        val recordedPath = request?.let(::requestMetadata)
            ?.optString("offlineSubtitlePath")
            .orEmpty()
        val recorded = recordedPath.takeIf { it.isNotBlank() }?.let(::File)
        if (recorded != null &&
            recorded.isFile &&
            recorded.length() > 0L &&
            recorded.canonicalFile.parentFile == root
        ) {
            return recorded
        }
        return listOf("vtt", "srt").asSequence()
            .map { extension -> subtitleFile(id, extension) }
            .firstOrNull { it.isFile && it.length() > 0L }
    }

    fun deleteSubtitle(id: String) {
        subtitleFile(id, "vtt").delete()
        subtitleFile(id, "srt").delete()
    }

    private fun metadataJson(arguments: Map<*, *>): JSONObject = JSONObject().apply {
        put("title", arguments["title"] as? String ?: "Untitled")
        put("exportTitle", arguments["exportTitle"] as? String ?: "")
        put("subtitle", arguments["subtitle"] as? String ?: "")
        put("mediaType", arguments["mediaType"] as? String ?: "video")
        put("quality", arguments["quality"] as? String ?: "Auto")
        put("posterUrl", arguments["posterUrl"] as? String ?: "")
        put("seriesPosterPath", arguments["seriesPosterPath"] as? String ?: "")
        put("seriesBackdropPath", arguments["seriesBackdropPath"] as? String ?: "")
        put("seasonEpisodes", jsonRows(arguments["seasonEpisodes"]))
        put("allSeasons", jsonRows(arguments["allSeasons"]))
        val subtitleRequested =
            !(arguments["subtitleTrackUrl"] as? String).isNullOrBlank() ||
                !(arguments["subtitleTrackContent"] as? String).isNullOrBlank()
        put("subtitleRequested", subtitleRequested)
        put("subtitleTrackFormat", arguments["subtitleTrackFormat"] as? String ?: "")
        put("subtitleStatus", if (subtitleRequested) "pending" else "none")
        put("format", arguments["format"] as? String ?: "")
        put("maxVideoHeight", arguments["maxVideoHeight"] ?: JSONObject.NULL)
        put("selectedVideoHeight", arguments["selectedVideoHeight"] ?: JSONObject.NULL)
        put("expectedDurationMs", (arguments["expectedDurationMs"] as? Number)?.toLong() ?: 0L)
        put("estimatedDownloadBytes", (arguments["estimatedDownloadBytes"] as? Number)?.toLong() ?: 0L)
        put("audioLanguages", JSONArray(preferredAudioLanguages(arguments)))
        (arguments["streamIdentity"] as? Map<*, *>)?.let { rawIdentity ->
            val identity = JSONObject()
            rawIdentity.forEach { (key, value) ->
                if (key is String && (value is String || value is Number || value is Boolean)) {
                    identity.put(key, value)
                }
            }
            put("streamIdentity", identity)
        }
        (arguments["source"] as? Map<*, *>)?.let {
            put("source", JSONObject(it))
            put("cacheNamespace", arguments["cacheNamespace"] as? String ?: DownloadRecoveryState.newNamespace())
        }
        (arguments["selectedTracks"] as? List<*>)?.let { put("selectedTracks", JSONArray(it)) }
        for (key in listOf("offlineSubtitlePath", "offlineSubtitleName")) {
            (arguments[key] as? String)?.let { put(key, it) }
        }
        put("audioTrackName", arguments["audioTrackName"] as? String ?: "")
        (arguments["audioTrack"] as? Map<*, *>)?.let { put("audioTrack", JSONObject(it)) }
        put("contentId", (arguments["contentId"] as? Number)?.toInt() ?: 0)
        put("seasonNumber", (arguments["seasonNumber"] as? Number)?.toInt() ?: -1)
        put("episodeNumber", (arguments["episodeNumber"] as? Number)?.toInt() ?: -1)
        val headers = JSONObject()
        (arguments["headers"] as? Map<*, *>)?.forEach { (key, value) ->
            if (key is String && value is String) headers.put(key, value)
        }
        put("headers", headers)
    }

    private fun downloadSubtitle(arguments: Map<*, *>, id: String, metadata: JSONObject) {
        val url = (arguments["subtitleTrackUrl"] as? String).orEmpty().trim()
        val content = (arguments["subtitleTrackContent"] as? String).orEmpty()
        if (url.isEmpty() && content.isBlank()) return
        // Provider URLs and normalized external subtitles share the same
        // private sidecar lifecycle. Record failures so save-copy never reports
        // a successful video+subtitle export when the subtitle was omitted.
        if (content.toByteArray(StandardCharsets.UTF_8).size > MAX_SUBTITLE_BYTES) {
            metadata.put("subtitleStatus", "failed")
            metadata.put("subtitleError", "Selected subtitle exceeds the 12 MB offline limit.")
            return
        }

        val rawName = (arguments["subtitleTrackName"] as? String).orEmpty()
        val headers = buildMap {
            (arguments["subtitleTrackHeaders"] as? Map<*, *>)?.forEach { (key, value) ->
                if (key is String && value is String) put(key, value)
            }
        }
        if (!subtitleDirectory.exists() && !subtitleDirectory.mkdirs()) {
            metadata.put("subtitleStatus", "failed")
            metadata.put("subtitleError", "Could not create the offline subtitle directory.")
            return
        }
        deleteSubtitle(id)
        var output: File? = null
        try {
            val rawContent = if (content.isNotBlank()) {
                content
            } else {
                val dataSource = httpFactory(headers).createDataSource()
                val bytes = DataSourceInputStream(dataSource, DataSpec(Uri.parse(url))).use { input ->
                    input.readBytes()
                }
                if (bytes.size > MAX_SUBTITLE_BYTES) {
                    throw IOException("Selected subtitle exceeds the 12 MB offline limit.")
                }
                String(bytes, StandardCharsets.UTF_8)
            }
            if (rawContent.toByteArray(StandardCharsets.UTF_8).size > MAX_SUBTITLE_BYTES) {
                throw IOException("Selected subtitle exceeds the 12 MB offline limit.")
            }
            val normalized = OfflineSubtitleFormat.normalizeForPlayback(
                content = rawContent,
                requestedFormat = arguments["subtitleTrackFormat"] as? String,
                sourceUrl = url,
            )
            val name = OfflineSubtitleFormat.displayName(rawName, url)
            val destination = subtitleFile(id, normalized.extension)
            output = destination
            destination.writeText(normalized.content, StandardCharsets.UTF_8)
            if (destination.length() > 0L) {
                metadata.put("offlineSubtitlePath", destination.absolutePath)
                metadata.put("offlineSubtitleName", name)
                metadata.put("subtitleStatus", "ready")
                metadata.remove("subtitleError")
            } else {
                destination.delete()
                metadata.put("subtitleStatus", "failed")
                metadata.put("subtitleError", "The downloaded subtitle file is empty.")
            }
        } catch (error: Exception) {
            output?.delete()
            metadata.put("subtitleStatus", "failed")
            metadata.put("subtitleError", error.message ?: "Subtitle download failed.")
            // A subtitle failure must not prevent the video itself downloading.
        }
    }

    private fun jsonRows(value: Any?): JSONArray = JSONArray().apply {
        (value as? List<*>)?.forEach { row ->
            val values = row as? Map<*, *> ?: return@forEach
            put(JSONObject().apply {
                values.forEach { (key, item) ->
                    if (key is String) put(key, item)
                }
            })
        }
    }

    private fun jsonRowsToMaps(array: JSONArray?): List<Map<String, Any?>> {
        if (array == null) return emptyList()
        return buildList {
            for (index in 0 until array.length()) {
                val row = array.optJSONObject(index) ?: continue
                val values = linkedMapOf<String, Any?>()
                val keys = row.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    val value = row.opt(key)
                    values[key] = if (value === JSONObject.NULL) null else value
                }
                add(values)
            }
        }
    }

    private fun subtitleFile(id: String, extension: String): File {
        val safeId = id.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        return File(subtitleDirectory, "$safeId.$extension")
    }

    private fun createDownloader(request: DownloadRequest, previous: List<DownloadRequest>): Downloader {
        val namespace = DownloadRecoveryState.namespace(request)
        val upstream = DownloadCacheReuse.upstream(cache, namespace,
            previous.map(DownloadRecoveryState::namespace).filter { it.isNotEmpty() },
            mediaFactory(request.mimeType, httpFactory(metadataHeaders(requestMetadata(request)))))
        val factory = CacheDataSource.Factory().setCache(cache)
            .setCacheKeyFactory(DownloadCacheReuse.keyFactory(namespace))
            .setUpstreamDataSourceFactory(upstream)
        val item = request.toMediaItem()
        return when (request.mimeType) {
            MimeTypes.APPLICATION_M3U8 -> HlsDownloader(item, factory, downloadExecutor)
            MimeTypes.APPLICATION_MPD -> DashDownloader(item, factory, downloadExecutor)
            else -> ProgressiveDownloader(item, factory, downloadExecutor)
        }
    }

    /** Runs on Media3's download thread while the service remains active. */
    private fun refreshRequest(request: DownloadRequest, cancelled: () -> Boolean): DownloadRequest {
        val arguments = sourceResolver.resolve(request).toMutableMap().apply {
            put("cacheNamespace", DownloadRecoveryState.newNamespace())
        }
        if (cancelled()) throw InterruptedException("Download cancelled")
        val completed = CountDownLatch(1)
        var prepared: Result<DownloadRequest>? = null
        Handler(Looper.getMainLooper()).post {
            if (cancelled()) completed.countDown() else {
                prepareRequest(arguments) { result -> prepared = result; completed.countDown() }
            }
        }
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(65)
        while (!completed.await(100, TimeUnit.MILLISECONDS)) {
            if (cancelled()) throw InterruptedException("Download cancelled")
            if (System.nanoTime() > deadline) throw IOException("Download renewal timed out. Retry later.")
        }
        if (cancelled()) throw InterruptedException("Download cancelled")
        return prepared?.getOrThrow() ?: throw IOException("Download renewal was interrupted.")
    }

    companion object {
        @Volatile
        private var instance: StreamDownloadStore? = null

        fun get(context: Context): StreamDownloadStore = instance ?: synchronized(this) {
            instance ?: StreamDownloadStore(context).also { instance = it }
        }

        private const val MAX_SUBTITLE_BYTES = 12 * 1024 * 1024

        fun requestMetadata(request: DownloadRequest): JSONObject = try {
            JSONObject(String(request.data, StandardCharsets.UTF_8))
        } catch (_: Exception) {
            JSONObject()
        }

        fun metadataHeaders(metadata: JSONObject): Map<String, String> {
            val headers = metadata.optJSONObject("headers") ?: return emptyMap()
            return buildMap {
                headers.keys().forEach { key -> put(key, headers.optString(key)) }
            }
        }

        fun httpFactory(headers: Map<String, String>): DefaultHttpDataSource.Factory =
            DefaultHttpDataSource.Factory()
                .setAllowCrossProtocolRedirects(true)
                .setUserAgent("RAVEN23/4.0")
                .setDefaultRequestProperties(headers)

        /** HLS segments can arrive hidden in images; unwrap them before caching, as the player does. */
        fun mediaFactory(mimeType: String?, http: DataSource.Factory): DataSource.Factory =
            if (mimeType == MimeTypes.APPLICATION_M3U8) DisguisedHlsSegmentDataSource.Factory(http) else http
    }
}
