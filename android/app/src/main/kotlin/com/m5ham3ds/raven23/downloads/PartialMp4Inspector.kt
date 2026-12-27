package com.m5ham3ds.raven23.downloads

import java.io.File
import java.io.RandomAccessFile

/**
 * Validates a complete fragmented-MP4 initialization segment and at least one
 * complete media fragment. A byte percentage or a growing file alone is not
 * sufficient to claim that the video can be played.
 */
internal fun hasPlayableFragmentedMp4Prefix(file: File): Boolean {
    if (!file.isFile || file.length() < MIN_PARTIAL_MP4_BYTES) return false

    return runCatching {
        RandomAccessFile(file, "r").use { input ->
            val fileLength = input.length()
            var hasFileType = false
            var hasMovieHeader = false
            var hasVideoTrack = false
            var hasAudioTrack = false
            var seenFragment = false

            while (input.filePointer + 8L <= fileLength) {
                val boxStart = input.filePointer
                val size32 = input.readInt().toLong() and 0xffffffffL
                val type = readFourCc(input)
                var headerSize = 8L
                val boxSize = when (size32) {
                    0L -> return@use false
                    1L -> {
                        if (boxStart + 16L > fileLength) return@use false
                        headerSize = 16L
                        input.readLong().also { if (it <= 0L) return@use false }
                    }
                    else -> size32
                }
                if (boxSize < headerSize) return@use false
                val boxEnd = boxStart + boxSize
                if (boxEnd > fileLength) return@use false

                when (type) {
                    "ftyp" -> hasFileType = true
                    "moov" -> {
                        val handlers = findTrackHandlers(
                            input,
                            boxStart + headerSize,
                            boxEnd,
                        )
                        hasMovieHeader = true
                        hasVideoTrack = "vide" in handlers
                        hasAudioTrack = "soun" in handlers
                    }
                    "moof" -> {
                        seenFragment = hasFileType &&
                            hasMovieHeader &&
                            hasVideoTrack &&
                            hasAudioTrack
                    }
                    "mdat" -> {
                        if (seenFragment) return@use true
                    }
                }

                input.seek(boxEnd)
            }

            false
        }
    }.getOrDefault(false)
}

private fun findTrackHandlers(
    input: RandomAccessFile,
    start: Long,
    end: Long,
): Set<String> {
    val handlers = mutableSetOf<String>()
    var position = start
    while (position + 8L <= end) {
        input.seek(position)
        val size32 = input.readInt().toLong() and 0xffffffffL
        val type = readFourCc(input)
        var headerSize = 8L
        val boxSize = when (size32) {
            0L -> return handlers
            1L -> {
                if (position + 16L > end) return handlers
                headerSize = 16L
                input.readLong().also { if (it <= 0L) return handlers }
            }
            else -> size32
        }
        if (boxSize < headerSize || position + boxSize > end) return handlers
        val payloadStart = position + headerSize
        val boxEnd = position + boxSize

        if (type == "hdlr" && boxSize >= headerSize + 12L) {
            input.seek(payloadStart + 8L)
            handlers.add(readFourCc(input))
        } else if (type == "trak" || type == "mdia") {
            handlers.addAll(findTrackHandlers(input, payloadStart, boxEnd))
        }

        position = boxEnd
    }
    return handlers
}

private fun readFourCc(input: RandomAccessFile): String {
    val chars = ByteArray(4)
    input.readFully(chars)
    return String(chars, Charsets.US_ASCII)
}

private const val MIN_PARTIAL_MP4_BYTES = 256L
