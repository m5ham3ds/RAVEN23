package com.m5ham3ds.raven23.downloads

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelFileDescriptor
import android.os.storage.StorageManager
import androidx.annotation.RequiresApi
import java.io.FileNotFoundException

@RequiresApi(26)
internal object GrowingExportProxyOpener {
    fun open(
        context: Context,
        mediaId: String,
        fileProvider: () -> java.io.File?,
        prefixLengthProvider: (java.io.File) -> Long?,
        isProducing: () -> Boolean,
    ): ParcelFileDescriptor {
        val callbackThread = HandlerThread(
            "raven23-partial-media-${Integer.toHexString(mediaId.hashCode())}",
        ).apply { start() }
        val callback = GrowingExportFileCallback(
            fileProvider = fileProvider,
            prefixLengthProvider = prefixLengthProvider,
            isProducing = isProducing,
            onReleased = { callbackThread.quitSafely() },
        )
        return try {
            val storage = context.getSystemService(StorageManager::class.java)
                ?: throw IllegalStateException("Android storage service is unavailable.")
            storage.openProxyFileDescriptor(
                ParcelFileDescriptor.MODE_READ_ONLY,
                callback,
                Handler(callbackThread.looper),
            )
        } catch (error: Exception) {
            callback.onRelease()
            throw FileNotFoundException(
                error.message ?: "Could not open the seekable partial video source.",
            )
        }
    }
}
