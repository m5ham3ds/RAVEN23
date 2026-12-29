package com.m5ham3ds.raven23.downloads

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.AtomicFile
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.offline.DownloadManager
import com.m5ham3ds.raven23.MainActivity
import com.m5ham3ds.raven23.R
import java.io.File
import java.io.IOException
import java.nio.charset.StandardCharsets
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicBoolean

/** Atomic checkpoint for the active incremental MP4 preparation. */
internal class OfflineExportJournal(file: File) {
    private val atomicFile = AtomicFile(file)

    @Synchronized
    fun save(downloadId: String) {
        require(downloadId.isNotBlank())
        val output = atomicFile.startWrite()
        try {
            output.write(downloadId.toByteArray(StandardCharsets.UTF_8))
            atomicFile.finishWrite(output)
        } catch (error: Exception) {
            atomicFile.failWrite(output)
            throw IOException("Could not persist the active offline export job.", error)
        }
    }

    @Synchronized
    fun current(): String? = runCatching {
        atomicFile.openRead().bufferedReader(StandardCharsets.UTF_8).use { it.readText().trim() }
            .takeIf { it.isNotEmpty() }
    }.getOrNull()

    @Synchronized
    fun clear(downloadId: String? = null) {
        if (downloadId == null || current() == downloadId) atomicFile.delete()
    }
}

/** API 35+ identifies transcoding as mediaProcessing; older Android uses dataSync. */
internal fun offlineExportForegroundServiceType(sdkInt: Int): Int =
    if (sdkInt >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
    } else {
        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
    }

/** FIFO contract: at most one active export and no duplicate pending IDs. */
internal class OfflineExportQueue {
    private val pending = linkedSetOf<String>()
    private var activeDownloadId: String? = null

    @Synchronized
    fun enqueue(downloadId: String): Boolean {
        if (downloadId.isBlank() || activeDownloadId == downloadId) return false
        return pending.add(downloadId)
    }

    @Synchronized
    fun takeNext(): String? {
        if (activeDownloadId != null) return null
        val next = pending.firstOrNull() ?: return null
        pending.remove(next)
        activeDownloadId = next
        return next
    }

    @Synchronized
    fun complete(downloadId: String) {
        if (activeDownloadId == downloadId) activeDownloadId = null
    }

    @Synchronized
    fun removePending(downloadId: String): Boolean = pending.remove(downloadId)

    @Synchronized
    fun isActive(downloadId: String): Boolean = activeDownloadId == downloadId

    @Synchronized
    fun isIdle(): Boolean = activeDownloadId == null && pending.isEmpty()
}

/**
 * The export worker is independent of Flutter Activity/Engine lifetime. This
 * foreground service owns the FIFO, download-state listener, CPU wake lock,
 * and restoration of interrupted work from the durable journal and index.
 */
@UnstableApi
class OfflineExportKeepAliveService : Service(), DownloadManager.Listener {
    private lateinit var store: StreamDownloadStore
    private lateinit var exporter: StreamDownloadExporter
    private val mainHandler = Handler(Looper.getMainLooper())
    private val exportQueue = OfflineExportQueue()
    private val callbacksByDownload = mutableMapOf<String, MutableList<(Result<File>) -> Unit>>()
    private var wakeLock: PowerManager.WakeLock? = null
    private var latestStartId = 0

    private val journal by lazy {
        OfflineExportJournal(File(filesDir, JOURNAL_FILE_NAME))
    }

    private val stopWhenIdle = Runnable {
        if (!exportQueue.isIdle() || journal.current() != null || hasPendingRequests()) {
            return@Runnable
        }
        releaseCpuWakeLock()
        val startId = latestStartId
        if (startId <= 0) return@Runnable

        synchronized(lifecycleLock) {
            if (runningInstance === this) processRunning = false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(Service.STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelfResult(startId)
    }

    override fun onCreate() {
        super.onCreate()
        synchronized(lifecycleLock) {
            runningInstance = this
            processRunning = true
            startRequested.set(false)
        }
        createNotificationChannel()
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                offlineExportForegroundServiceType(Build.VERSION.SDK_INT),
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "${packageName}:offline_export",
        ).apply {
            setReferenceCounted(false)
        }

        store = StreamDownloadStore.get(applicationContext)
        exporter = StreamDownloadExporter.shared(applicationContext, store)
        store.downloadManager.addListener(this)
        store.refreshCurrentDownloadsSnapshot()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        latestStartId = startId
        synchronized(lifecycleLock) {
            processRunning = true
            startRequested.set(false)
        }

        journal.current()?.let { enqueueExportInternal(it, callback = null) }
        importPendingRequests()
        enqueueEligibleDownloads()
        drainExportQueue()
        return START_STICKY
    }

    override fun onInitialized(downloadManager: DownloadManager) {
        store.refreshCurrentDownloadsSnapshot()
        enqueueEligibleDownloads()
        drainExportQueue()
    }

    override fun onDownloadChanged(
        downloadManager: DownloadManager,
        download: Download,
        finalException: Exception?,
    ) {
        store.updateCurrentDownloadSnapshot(download)
        exporter.onDownloadStateChanged(download)
        enqueueAutomaticExport(download)
        drainExportQueue()
    }

    override fun onDownloadRemoved(downloadManager: DownloadManager, download: Download) {
        store.removeCurrentDownloadSnapshot(download.request.id)
        removeQueuedExportInternal(download.request.id)
        exporter.deleteExport(download.request.id)
        drainExportQueue()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        val activeId = journal.current()
        Log.w(
            TAG,
            "Android foreground-service time limit reached for $activeId (type=$fgsType). " +
                "Stopping this service and preserving the export journal for the next foreground session.",
        )
        if (::exporter.isInitialized) exporter.suspendForForegroundServiceTimeout()
        releaseCpuWakeLock()
        stopSelf(startId)
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val activeId = journal.current()
        if (activeId != null || !exportQueue.isIdle()) {
            Log.i(
                TAG,
                "Launcher task removed while offline export $activeId is active; " +
                    "foreground service continues independently of the Activity task.",
            )
        }
        super.onTaskRemoved(rootIntent)
    }

    private fun enqueueExportInternal(
        downloadId: String,
        callback: ((Result<File>) -> Unit)?,
    ) {
        if (callback != null) callbacksByDownload.getOrPut(downloadId) { mutableListOf() }.add(callback)
        mainHandler.removeCallbacks(stopWhenIdle)
        if (exportQueue.enqueue(downloadId)) exporter.markQueued(downloadId)
        drainExportQueue()
    }

    private fun enqueueAutomaticExport(download: Download) {
        if (download.bytesDownloaded <= 0L ||
            download.state !in setOf(Download.STATE_DOWNLOADING, Download.STATE_COMPLETED)
        ) return
        val id = download.request.id
        if (exporter.terminalFailureMessage(id) != null || exporter.existingExport(id) != null) return
        enqueueExportInternal(id, callback = null)
    }

    private fun enqueueEligibleDownloads() {
        runCatching {
            store.getDownloads().forEach(::enqueueAutomaticExport)
        }.onFailure { error ->
            Log.w(TAG, "Could not restore automatic offline-export candidates.", error)
        }
    }

    private fun drainExportQueue() {
        if (!::exporter.isInitialized) return
        val next = exportQueue.takeNext()
        if (next == null) {
            scheduleStopWhenIdle()
            return
        }

        mainHandler.removeCallbacks(stopWhenIdle)
        acquireCpuWakeLock()
        Log.i(TAG, "Starting foreground-service-owned offline export for $next.")
        try {
            exporter.export(next) { result ->
                result.exceptionOrNull()?.let { error ->
                    Log.w(TAG, "Background offline export did not complete for $next.", error)
                }
                mainHandler.post {
                    journal.clear(next)
                    exportQueue.complete(next)
                    val callbacks = callbacksByDownload.remove(next).orEmpty()
                    callbacks.forEach { callback -> runCatching { callback(result) } }
                    drainExportQueue()
                }
            }
        } catch (error: Exception) {
            Log.e(TAG, "Could not start background offline export for $next.", error)
            mainHandler.post {
                journal.clear(next)
                exportQueue.complete(next)
                val callbacks = callbacksByDownload.remove(next).orEmpty()
                val failure = Result.failure<File>(error)
                callbacks.forEach { callback -> runCatching { callback(failure) } }
                drainExportQueue()
            }
        }
    }

    private fun scheduleStopWhenIdle() {
        if (!exportQueue.isIdle() || journal.current() != null || hasPendingRequests()) return
        releaseCpuWakeLock()
        mainHandler.removeCallbacks(stopWhenIdle)
        mainHandler.postDelayed(stopWhenIdle, IDLE_STOP_GRACE_MS)
    }

    private fun acquireCpuWakeLock() {
        val lock = wakeLock ?: return
        if (!lock.isHeld) {
            runCatching { lock.acquire() }
                .onFailure { error -> Log.w(TAG, "Could not acquire the offline-export CPU wake lock.", error) }
        }
    }

    private fun releaseCpuWakeLock() {
        val lock = wakeLock ?: return
        if (lock.isHeld) runCatching { lock.release() }
    }

    private fun removeQueuedExportInternal(downloadId: String) {
        if (!exportQueue.removePending(downloadId)) return
        val callbacks = callbacksByDownload.remove(downloadId).orEmpty()
        val failure = Result.failure<File>(CancellationException("The downloaded video was removed."))
        callbacks.forEach { callback -> runCatching { callback(failure) } }
    }

    private fun importPendingRequests() {
        val pending = synchronized(lifecycleLock) {
            pendingExportRequests.toList().also { pendingExportRequests.clear() }
        }
        pending.forEach { request ->
            enqueueExportInternal(request.downloadId, request.callback)
        }
    }

    private fun hasPendingRequests(): Boolean = synchronized(lifecycleLock) {
        pendingExportRequests.isNotEmpty()
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(stopWhenIdle)
        if (::store.isInitialized) store.downloadManager.removeListener(this)
        releaseCpuWakeLock()
        synchronized(lifecycleLock) {
            if (runningInstance === this) runningInstance = null
            processRunning = false
            startRequested.set(false)
        }
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun buildNotification(): Notification {
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Preparing offline video")
            .setContentText("RAVEN23 is preparing videos in the background.")
            .setSubText("RAVEN23 downloads")
            .setContentIntent(pendingIntent)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Offline video preparation",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Keeps MP4 conversion running when RAVEN23 is in the background."
            },
        )
    }

    companion object {
        private const val TAG = "OfflineExportKeepAlive"
        private const val CHANNEL_ID = "offline_export_keep_alive"
        private const val NOTIFICATION_ID = 4_303
        internal const val JOURNAL_FILE_NAME = "offline_export_active_job"
        private const val IDLE_STOP_GRACE_MS = 1_000L

        private val lifecycleLock = Any()
        private val startRequested = AtomicBoolean(false)
        private val pendingExportRequests = mutableListOf<PendingExportRequest>()

        @Volatile
        private var runningInstance: OfflineExportKeepAliveService? = null

        @Volatile
        private var processRunning = false

        fun enqueueExport(
            context: Context,
            downloadId: String,
            callback: (Result<File>) -> Unit,
        ) {
            if (downloadId.isBlank()) {
                callback(Result.failure(IllegalArgumentException("A download id is required.")))
                return
            }
            val service = synchronized(lifecycleLock) {
                runningInstance?.takeIf { processRunning }
            }
            if (service != null) {
                service.mainHandler.post { service.enqueueExportInternal(downloadId, callback) }
                return
            }

            val pending = PendingExportRequest(downloadId, callback)
            synchronized(lifecycleLock) { pendingExportRequests.add(pending) }
            try {
                ensureRunning(context)
            } catch (error: Exception) {
                synchronized(lifecycleLock) { pendingExportRequests.remove(pending) }
                callback(Result.failure(error))
            }
        }

        fun removeQueuedExport(downloadId: String) {
            val service = synchronized(lifecycleLock) {
                runningInstance?.takeIf { processRunning }
            }
            if (service != null) {
                service.mainHandler.post { service.removeQueuedExportInternal(downloadId) }
            } else {
                val callbacks = synchronized(lifecycleLock) {
                    val removed = pendingExportRequests.filter { it.downloadId == downloadId }
                    pendingExportRequests.removeAll(removed.toSet())
                    removed.map { it.callback }
                }
                val failure = Result.failure<File>(CancellationException("The downloaded video was removed."))
                callbacks.forEach { callback -> runCatching { callback(failure) } }
            }
        }

        fun ensureRunning(context: Context) {
            if (processRunning || !startRequested.compareAndSet(false, true)) return
            val appContext = context.applicationContext
            try {
                val intent = Intent(appContext, OfflineExportKeepAliveService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    appContext.startForegroundService(intent)
                } else {
                    appContext.startService(intent)
                }
            } catch (error: Exception) {
                startRequested.set(false)
                throw error
            }
        }

        private data class PendingExportRequest(
            val downloadId: String,
            val callback: (Result<File>) -> Unit,
        )
    }
}
