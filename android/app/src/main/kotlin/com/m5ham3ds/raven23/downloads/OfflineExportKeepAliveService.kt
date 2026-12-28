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

/** Atomic on-disk checkpoint for the single active incremental MP4 preparation. */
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

/** Keeps the offline remux independent of the Flutter Activity and player task. */
@UnstableApi
class OfflineExportKeepAliveService : Service(), DownloadManager.Listener {
    private lateinit var store: StreamDownloadStore
    private lateinit var exporter: StreamDownloadExporter
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate() {
        super.onCreate()
        processRunning = true
        createNotificationChannel()
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        store = StreamDownloadStore.get(applicationContext)
        exporter = StreamDownloadExporter.shared(applicationContext, store)
        store.refreshCurrentDownloadsSnapshot()
        store.downloadManager.addListener(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val downloadId = OfflineExportJournal(File(filesDir, JOURNAL_FILE_NAME)).current()
        if (downloadId.isNullOrBlank()) {
            stopSelfResult(startId)
            return START_STICKY
        }
        exporter.export(downloadId) { result ->
            result.exceptionOrNull()?.let { error ->
                Log.w(TAG, "Recovered offline export did not complete for $downloadId.", error)
            }
            mainHandler.post { stopSelfResult(startId) }
        }
        return START_STICKY
    }

    override fun onDownloadChanged(
        downloadManager: DownloadManager,
        download: Download,
        finalException: Exception?,
    ) {
        // Keep the shared cache reader state fresh even when the Flutter
        // Activity and its EventChannel have already been destroyed.
        store.updateCurrentDownloadSnapshot(download)
        exporter.onDownloadStateChanged(download)
    }

    override fun onDownloadRemoved(downloadManager: DownloadManager, download: Download) {
        // The player/Flutter activity may no longer be alive to receive this event.
        store.removeCurrentDownloadSnapshot(download.request.id)
        exporter.deleteExport(download.request.id)
    }

    override fun onDestroy() {
        if (::store.isInitialized) store.downloadManager.removeListener(this)
        processRunning = false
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
            .setContentText("RAVEN23 is keeping the offline video ready.")
            .setSubText("RAVEN23")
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
                description = "Keeps partially downloaded videos ready for playback."
            },
        )
    }

    companion object {
        private const val TAG = "OfflineExportKeepAlive"
        private const val CHANNEL_ID = "offline_export_keep_alive"
        private const val NOTIFICATION_ID = 4_303
        internal const val JOURNAL_FILE_NAME = "offline_export_active_job"

        @Volatile
        private var processRunning = false

        fun ensureRunning(context: Context) {
            if (processRunning) return
            val intent = Intent(context, OfflineExportKeepAliveService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, OfflineExportKeepAliveService::class.java))
        }
    }
}
