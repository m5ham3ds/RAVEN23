package com.m5ham3ds.raven23.downloads

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.offline.Download
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class CacheWaitingDataSourceTest {
    @Test
    fun waitsForTheFirstCachedRangeWithoutUsingAnUpstreamSource() {
        val state = AtomicInteger(Download.STATE_DOWNLOADING)
        val rangeAvailable = AtomicInteger(0)
        val factory = RangeFactory(rangeAvailable)

        val waiting = CacheWaitingDataSource(
            cacheFactory = factory,
            downloadState = { state.get() },
            waitIntervalMs = 5L,
            maxWaitMs = 1_000L,
        )

        Thread {
            Thread.sleep(40L)
            rangeAvailable.set(1)
        }.start()

        val spec = DataSpec.Builder()
            .setUri(Uri.parse("cache-only://movie/segment-1"))
            .build()

        assertEquals(C.LENGTH_UNSET.toLong(), waiting.open(spec))
        val buffer = ByteArray(32)
        val read = waiting.read(buffer, 0, buffer.size)
        assertEquals(5, read)
        assertEquals("hello", String(buffer, 0, read))
        waiting.close()
        // Cache misses are retried with fresh cache-only sources; retry count
        // depends on scheduler timing and is not part of this contract.
        assertTrue(factory.createdSources.get() > 0)
    }

    @Test
    fun reopensAtTheFirstUnreadByteWhenTheNextCacheRangeArrives() {
        val state = AtomicInteger(Download.STATE_DOWNLOADING)
        val range = AtomicInteger(0)
        val factory = RangeFactory(range)
        val waiting = CacheWaitingDataSource(
            cacheFactory = factory,
            downloadState = { state.get() },
            waitIntervalMs = 5L,
            maxWaitMs = 1_000L,
        )
        val output = StringBuilder()
        val buffer = ByteArray(8)

        Thread {
            Thread.sleep(30L)
            range.set(1)
            Thread.sleep(50L)
            range.set(2)
            Thread.sleep(50L)
            state.set(Download.STATE_COMPLETED)
        }.start()

        waiting.open(
            DataSpec.Builder()
                .setUri(Uri.parse("cache-only://movie/whole-resource"))
                .build(),
        )

        while (true) {
            val read = waiting.read(buffer, 0, buffer.size)
            if (read == C.RESULT_END_OF_INPUT) break
            if (read > 0) output.append(String(buffer, 0, read))
        }
        waiting.close()

        assertEquals("helloworld", output.toString())
        assertTrue(factory.createdSources.get() >= 3)
    }

    @Test
    fun knownLengthOfOneCachedSpanDoesNotMeanTheWholeResourceHasEnded() {
        val state = AtomicInteger(Download.STATE_DOWNLOADING)
        val range = AtomicInteger(0)
        val factory = RangeFactory(range)
        val waiting = CacheWaitingDataSource(
            cacheFactory = factory,
            downloadState = { state.get() },
            waitIntervalMs = 5L,
            maxWaitMs = 1_000L,
        )
        val output = StringBuilder()
        val buffer = ByteArray(8)

        Thread {
            Thread.sleep(30L)
            range.set(1)
            Thread.sleep(70L)
            range.set(2)
            Thread.sleep(70L)
            state.set(Download.STATE_COMPLETED)
        }.start()

        val spec = DataSpec.Builder()
            .setUri(Uri.parse("cache-only://movie/known-length-resource"))
            .build()
        assertEquals(C.LENGTH_UNSET.toLong(), waiting.open(spec))
        while (true) {
            val count = waiting.read(buffer, 0, buffer.size)
            if (count == C.RESULT_END_OF_INPUT) break
            if (count > 0) output.append(String(buffer, 0, count))
        }
        waiting.close()

        assertEquals("helloworld", output.toString())
        assertTrue(factory.createdSources.get() >= 3)
    }

    @Test
    fun anIntentionalDownloadPauseDoesNotConsumeTheCacheWaitDeadline() {
        val state = AtomicInteger(Download.STATE_STOPPED)
        val available = AtomicInteger(0)
        val factory = RangeFactory(available)
        val waiting = CacheWaitingDataSource(
            cacheFactory = factory,
            downloadState = { state.get() },
            waitIntervalMs = 5L,
            maxWaitMs = 35L,
        )
        Thread {
            Thread.sleep(110L)
            available.set(1)
            state.set(Download.STATE_DOWNLOADING)
        }.start()

        waiting.open(
            DataSpec.Builder()
                .setUri(Uri.parse("cache-only://movie/resumed-resource"))
                .build(),
        )
        val buffer = ByteArray(8)
        val count = waiting.read(buffer, 0, buffer.size)
        waiting.close()

        assertEquals(5, count)
        assertEquals("hello", String(buffer, 0, count))
    }

    @Test
    fun doesNotWaitWhenTheDownloadHasFailed() {
        val state = AtomicInteger(Download.STATE_FAILED)
        val waiting = CacheWaitingDataSource(
            cacheFactory = object : DataSource.Factory {
                override fun createDataSource(): DataSource =
                    object : DataSource {
                        override fun addTransferListener(transferListener: TransferListener) = Unit
                        override fun open(dataSpec: DataSpec): Long =
                            throw IOException("cache miss")
                        override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
                        override fun getUri(): Uri? = null
                        override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
                        override fun close() = Unit
                    }
            },
            downloadState = { state.get() },
            waitIntervalMs = 1L,
            maxWaitMs = 1_000L,
        )

        var thrown: IOException? = null
        try {
            waiting.open(
                DataSpec.Builder()
                    .setUri(Uri.parse("cache-only://movie/missing"))
                    .build(),
            )
        } catch (error: IOException) {
            thrown = error
        }

        assertTrue(thrown != null)
    }

    private class RangeFactory(
        private val range: AtomicInteger,
    ) : DataSource.Factory {
        val createdSources = AtomicInteger(0)

        override fun createDataSource(): DataSource {
            createdSources.incrementAndGet()
            return object : DataSource {
                private var data = ByteArray(0)
                private var position = 0
                private var opened = false
                private var spec: DataSpec? = null

                override fun addTransferListener(transferListener: TransferListener) = Unit

                override fun open(dataSpec: DataSpec): Long {
                    spec = dataSpec
                    data = when {
                        dataSpec.position == 0L && range.get() >= 1 -> "hello".toByteArray()
                        dataSpec.position == 5L && range.get() >= 2 -> "world".toByteArray()
                        else -> throw IOException("range not cached yet")
                    }
                    position = 0
                    opened = true
                    // Simulate CacheDataSource returning a known length for
                    // just the current cache span, not the whole resource.
                    return data.size.toLong()
                }

                override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                    if (!opened || position >= data.size) return C.RESULT_END_OF_INPUT
                    val count = minOf(length, data.size - position)
                    data.copyInto(buffer, offset, position, position + count)
                    position += count
                    return count
                }

                override fun getUri(): Uri? = spec?.uri
                override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
                override fun close() {
                    opened = false
                }
            }
        }
    }
}
