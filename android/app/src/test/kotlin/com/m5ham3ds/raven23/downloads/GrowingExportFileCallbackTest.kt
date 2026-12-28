package com.m5ham3ds.raven23.downloads

import android.system.ErrnoException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.util.concurrent.atomic.AtomicBoolean

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class GrowingExportFileCallbackTest {
    @Test
    fun supportsRandomReadsAtOffsetsOtherThanZero() {
        val file = Files.createTempFile("raven23-growing-export", ".mp4").toFile()
        try {
            file.writeText("0123456789", StandardCharsets.UTF_8)
            val callback = GrowingExportFileCallback(
                fileProvider = { file },
                isProducing = { false },
                prefixLengthProvider = { it.length() },
            )
            val buffer = ByteArray(4)

            assertEquals(Long.MAX_VALUE, callback.onGetSize())
            assertEquals(4, callback.onRead(4L, 4, buffer))
            assertEquals("4567", String(buffer, StandardCharsets.UTF_8))
            assertEquals(3, callback.onRead(7L, 3, buffer))
            assertEquals("789", String(buffer, 0, 3, StandardCharsets.UTF_8))
            assertEquals(0, callback.onRead(10L, 4, buffer))
            callback.onRelease()
        } finally {
            file.delete()
        }
    }

    @Test
    fun readsOnlyThroughTheLastVerifiedPrefix() {
        val file = Files.createTempFile("raven23-growing-export", ".mp4").toFile()
        try {
            file.writeText("prefix-unverified", StandardCharsets.UTF_8)
            val callback = GrowingExportFileCallback(
                fileProvider = { file },
                isProducing = { false },
                prefixLengthProvider = { 6L },
            )
            val buffer = ByteArray(24)
            assertEquals(6, callback.onRead(0L, buffer.size, buffer))
            assertEquals("prefix", String(buffer, 0, 6, StandardCharsets.UTF_8))
            assertEquals(0, callback.onRead(6L, 5, buffer))
            callback.onRelease()
        } finally {
            file.delete()
        }
    }

    @Test
    fun aReadAtTheGrowingTailWaitsForNewlyVerifiedBytes() {
        val file = Files.createTempFile("raven23-growing-export", ".mp4").toFile()
        val producing = AtomicBoolean(true)
        val readable = AtomicBoolean(false)
        try {
            file.writeText("prefix", StandardCharsets.UTF_8)
            val callback = GrowingExportFileCallback(
                fileProvider = { file },
                isProducing = { producing.get() },
                prefixLengthProvider = { if (readable.get()) it.length() else 6L },
                pollIntervalMs = 5L,
            )
            Thread {
                Thread.sleep(35L)
                file.appendText("-tail", StandardCharsets.UTF_8)
                readable.set(true)
                Thread.sleep(25L)
                producing.set(false)
            }.start()
            val buffer = ByteArray(5)
            assertEquals(5, callback.onRead(6L, 5, buffer))
            assertEquals("-tail", String(buffer, StandardCharsets.UTF_8))
            assertEquals(0, callback.onRead(11L, 1, buffer))
            callback.onRelease()
        } finally {
            producing.set(false)
            file.delete()
        }
    }

    @Test
    fun releaseUnblocksAnyReadWaitingForTheNextFragment() {
        val file = Files.createTempFile("raven23-growing-export", ".mp4").toFile()
        val callback = GrowingExportFileCallback(
            fileProvider = { file },
            isProducing = { true },
            prefixLengthProvider = { 0L },
            pollIntervalMs = 5L,
        )
        val released = AtomicBoolean(false)
        try {
            val waiting = Thread {
                try {
                    callback.onRead(0L, 1, ByteArray(1))
                } catch (_: ErrnoException) {
                    released.set(true)
                }
            }
            waiting.start()
            Thread.sleep(30L)
            callback.onRelease()
            waiting.join(1_000L)
            assertTrue(released.get())
        } finally {
            callback.onRelease()
            file.delete()
        }
    }
}
