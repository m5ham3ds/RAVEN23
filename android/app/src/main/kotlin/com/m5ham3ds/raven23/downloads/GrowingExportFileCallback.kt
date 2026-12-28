package com.m5ham3ds.raven23.downloads

import android.os.ProxyFileDescriptorCallback
import android.system.ErrnoException
import android.system.OsConstants
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Seekable view over a verified fragmented-MP4 file that is still growing.
 * Reads use the caller's byte offset and never expose an incomplete trailing
 * MP4 fragment. At the verified tail, reads wait for the next complete fragment.
 */
internal class GrowingExportFileCallback(
    private val fileProvider: () -> File?,
    private val isProducing: () -> Boolean,
    private val prefixLengthProvider: (File) -> Long? = ::playableFragmentedMp4PrefixLength,
    private val pollIntervalMs: Long = DEFAULT_POLL_INTERVAL_MS,
    private val onReleased: () -> Unit = {},
) : ProxyFileDescriptorCallback() {
    private val released = AtomicBoolean(false)

    // This is a streaming descriptor, not a fixed-length completed file.
    override fun onGetSize(): Long = Long.MAX_VALUE

    override fun onRead(offset: Long, size: Int, data: ByteArray): Int {
        if (offset < 0L || size < 0 || size > data.size) {
            throw ErrnoException("pread", OsConstants.EINVAL)
        }
        if (size == 0) return 0

        while (!released.get()) {
            val file = fileProvider()
            if (file != null && file.isFile) {
                val readableEnd = runCatching {
                    prefixLengthProvider(file) ?: 0L
                }.getOrDefault(0L)
                if (offset < readableEnd) {
                    val requested = minOf(size.toLong(), readableEnd - offset).toInt()
                    val count = runCatching {
                        RandomAccessFile(file, "r").use { input ->
                            input.seek(offset)
                            input.read(data, 0, requested)
                        }
                    }.getOrDefault(-1)
                    if (count > 0) return count
                }
            }
            if (!isProducing()) return 0
            try {
                Thread.sleep(pollIntervalMs.coerceAtLeast(1L))
            } catch (interrupted: InterruptedException) {
                Thread.currentThread().interrupt()
                throw ErrnoException("pread", OsConstants.EINTR)
            }
        }
        throw ErrnoException("pread", OsConstants.EBADF)
    }

    override fun onRelease() {
        if (released.compareAndSet(false, true)) onReleased()
    }

    companion object {
        const val DEFAULT_POLL_INTERVAL_MS = 120L
    }
}
