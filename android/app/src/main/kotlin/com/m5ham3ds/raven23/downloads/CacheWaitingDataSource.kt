package com.m5ham3ds.raven23.downloads

import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.offline.Download
import android.net.Uri
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.math.max

/**
 * A strictly cache-only DataSource that waits when Media3 has not downloaded
 * the next contiguous cache range yet. It never falls back to the network.
 *
 * Each retry reopens exactly at the first unread byte. This is important for
 * HLS/DASH, where a manifest and its media segments become available at
 * different times, and for progressive streams that are written into cache
 * in separate spans.
 */
@UnstableApi
internal class CacheWaitingDataSource(
    private val cacheFactory: DataSource.Factory,
    private val downloadState: () -> Int?,
    private val waitIntervalMs: Long = DEFAULT_WAIT_INTERVAL_MS,
    private val maxWaitMs: Long = DEFAULT_MAX_WAIT_MS,
) : DataSource {
    private val transferListeners = CopyOnWriteArrayList<TransferListener>()

    @Volatile
    private var closed = true

    private var currentDataSource: DataSource? = null
    private var originalSpec: DataSpec? = null
    private var currentPosition = 0L
    private var requestedEndPosition: Long? = null
    private var resolvedEndPosition: Long? = null
    private var startedAtNanos = 0L
    private var lastOpenError: IOException? = null

    override fun addTransferListener(transferListener: TransferListener) {
        transferListeners.addIfAbsent(transferListener)
        currentDataSource?.addTransferListener(transferListener)
    }

    @Throws(IOException::class)
    override fun open(dataSpec: DataSpec): Long {
        closeCurrentDataSource()
        closed = false
        originalSpec = dataSpec
        currentPosition = dataSpec.position
        requestedEndPosition = if (dataSpec.length == C.LENGTH_UNSET.toLong()) {
            null
        } else {
            dataSpec.position + dataSpec.length
        }
        resolvedEndPosition = requestedEndPosition
        startedAtNanos = System.nanoTime()
        lastOpenError = null

        openAtCurrentPosition()
        // CacheDataSource may report only the currently cached span length.
        // The caller's DataSpec length is the only authoritative resource end.
        // Returning an open-ended request here lets read() wait at every cache
        // gap until the downloader fills it instead of declaring early EOF.
        return dataSpec.length
    }

    @Throws(IOException::class)
    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (closed) return C.RESULT_END_OF_INPUT
        if (currentDataSource == null && isCompletedEndOfInput()) return C.RESULT_END_OF_INPUT

        while (!closed) {
            val endPosition = resolvedEndPosition
            if (endPosition != null && currentPosition >= endPosition) {
                return C.RESULT_END_OF_INPUT
            }

            val source = try {
                currentDataSource ?: openAtCurrentPosition().let {
                    currentDataSource ?: return C.RESULT_END_OF_INPUT
                }
            } catch (error: IOException) {
                if (isCompletedEndOfInput()) return C.RESULT_END_OF_INPUT
                throw error
            }

            try {
                val bytesRead = source.read(buffer, offset, length)
                if (bytesRead > 0) {
                    currentPosition += bytesRead
                    // The wait deadline measures an idle cache gap, not the
                    // total length of a long download/export session.
                    startedAtNanos = System.nanoTime()
                    return bytesRead
                }
                if (bytesRead != C.RESULT_END_OF_INPUT) return bytesRead

                val state = downloadState()
                if (!canWaitForMoreData(state)) {
                    // A completed cache with a gap is not silently repaired
                    // from the network. If the requested range is still
                    // missing, the caller receives an I/O error instead.
                    if (isCompletedEndOfInput(state)) return C.RESULT_END_OF_INPUT
                    throw lastOpenError
                        ?: IOException("The completed offline cache ended before the requested media range.")
                }

                closeCurrentDataSource()
                if (!waitForNextCacheRange(allowEndOfInput = true)) {
                    return C.RESULT_END_OF_INPUT
                }
                openAtCurrentPosition()
            } catch (error: IOException) {
                val state = downloadState()
                if (!canWaitForMoreData(state)) {
                    if (isCompletedEndOfInput(state)) return C.RESULT_END_OF_INPUT
                    throw error
                }

                lastOpenError = error
                closeCurrentDataSource()
                if (!waitForNextCacheRange(allowEndOfInput = true)) {
                    return C.RESULT_END_OF_INPUT
                }
                openAtCurrentPosition()
            }
        }

        return C.RESULT_END_OF_INPUT
    }

    override fun getUri(): Uri? =
        currentDataSource?.uri ?: originalSpec?.uri

    override fun getResponseHeaders(): Map<String, List<String>> =
        currentDataSource?.responseHeaders ?: emptyMap()

    @Throws(IOException::class)
    override fun close() {
        closed = true
        closeCurrentDataSource()
        originalSpec = null
        requestedEndPosition = null
        resolvedEndPosition = null
    }

    @Throws(IOException::class)
    private fun openAtCurrentPosition(): Long {
        while (!closed) {
            checkDeadline()

            val spec = remainingDataSpec()
            val source = cacheFactory.createDataSource()
            transferListeners.forEach(source::addTransferListener)
            try {
                val length = source.open(spec)
                if (length == 0L && canWaitForMoreData(downloadState())) {
                    source.close()
                    waitForNextCacheRange()
                    continue
                }
                currentDataSource = source
                lastOpenError = null
                // Do not turn this source-open length into the resource
                // end. For cache-only reads it can be just one available span.
                // resolvedEndPosition is set solely from the caller DataSpec.
                return length
            } catch (error: IOException) {
                runCatching { source.close() }
                lastOpenError = error
                if (!canWaitForMoreData(downloadState())) throw error
                if (!waitForNextCacheRange()) throw lastOpenError ?: error
            }
        }

        throw IOException("The cache-only media read was closed.")
    }

    private fun remainingDataSpec(): DataSpec {
        val original = checkNotNull(originalSpec)
        val remainingLength = requestedEndPosition?.let { end ->
            max(0L, end - currentPosition)
        } ?: C.LENGTH_UNSET.toLong()

        return original.buildUpon()
            .setPosition(currentPosition)
            .setLength(remainingLength)
            .build()
    }

    @Throws(IOException::class)
    private fun waitForNextCacheRange(allowEndOfInput: Boolean = false): Boolean {
        if (closed) throw IOException("The cache-only media read was closed.")
        checkDeadline()
        try {
            Thread.sleep(waitIntervalMs.coerceAtLeast(1L))
        } catch (interrupted: InterruptedException) {
            Thread.currentThread().interrupt()
            throw IOException("Waiting for the next offline cache range was interrupted.", interrupted)
        }
        if (closed) throw IOException("The cache-only media read was closed.")
        val state = downloadState()
        if (!canWaitForMoreData(state)) {
            if (allowEndOfInput && isCompletedEndOfInput(state)) return false
            throw lastOpenError ?: IOException("The offline download ended before this media range arrived.")
        }
        checkDeadline()
        return true
    }

    private fun isCompletedEndOfInput(state: Int? = downloadState()): Boolean =
        state == Download.STATE_COMPLETED &&
            (requestedEndPosition == null || currentPosition >= requestedEndPosition!!)

    private fun checkDeadline() {
        // An intentional pause is not a failed cache source. Reset the wait
        // window while Media3 is stopped/queued so Resume can continue it.
        if (downloadState() in setOf(
                Download.STATE_STOPPED,
                Download.STATE_QUEUED,
                Download.STATE_RESTARTING,
            )
        ) {
            startedAtNanos = System.nanoTime()
            return
        }
        val elapsedMs = (System.nanoTime() - startedAtNanos) / 1_000_000L
        if (elapsedMs >= maxWaitMs) {
            throw IOException("Timed out waiting for the next downloaded media segment.")
        }
    }

    private fun canWaitForMoreData(state: Int?): Boolean = when (state) {
        Download.STATE_QUEUED,
        Download.STATE_DOWNLOADING,
        Download.STATE_STOPPED,
        Download.STATE_RESTARTING -> true
        else -> false
    }

    private fun closeCurrentDataSource() {
        val source = currentDataSource
        currentDataSource = null
        runCatching { source?.close() }
    }

    companion object {
        const val DEFAULT_WAIT_INTERVAL_MS = 350L
        const val DEFAULT_MAX_WAIT_MS = 30L * 60L * 1000L
    }
}

@UnstableApi
internal class CacheWaitingDataSourceFactory(
    private val cacheFactory: DataSource.Factory,
    private val downloadState: () -> Int?,
) : DataSource.Factory {
    override fun createDataSource(): DataSource =
        CacheWaitingDataSource(cacheFactory, downloadState)
}
