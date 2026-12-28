package com.m5ham3ds.raven23.downloads

import java.io.File
import java.io.RandomAccessFile

/**
 * Returns the end offset of the last complete fragmented-MP4 media fragment
 * whose init segment proves both audio and video tracks are present.
 */
internal fun playableFragmentedMp4PrefixLength(file: File): Long? {
    if (!file.isFile || file.length() < MIN_PARTIAL_MP4_BYTES) return null

    return runCatching {
        RandomAccessFile(file, "r").use { input ->
            val fileLength = input.length()
            var hasFileType = false
            var hasMovieHeader = false
            var hasVideoTrack = false
            var hasAudioTrack = false
            var awaitingMediaData = false
            var lastCompletePrefix = 0L

            while (input.filePointer + 8L <= fileLength) {
                val boxStart = input.filePointer
                val size32 = input.readInt().toLong() and 0xffffffffL
                val type = readFourCc(input)
                var headerSize = 8L
                val boxSize = when (size32) {
                    0L -> break
                    1L -> {
                        if (boxStart + 16L > fileLength) break
                        headerSize = 16L
                        val extendedSize = input.readLong()
                        if (extendedSize <= 0L) break
                        extendedSize
                    }
                    else -> size32
                }
                if (boxSize < headerSize || boxSize > fileLength - boxStart) break
                val boxEnd = boxStart + boxSize

                when (type) {
                    "ftyp" -> hasFileType = boxSize >= headerSize + 8L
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
                        awaitingMediaData = hasFileType &&
                            hasMovieHeader &&
                            hasVideoTrack &&
                            hasAudioTrack
                    }
                    "mdat" -> {
                        if (awaitingMediaData) {
                            lastCompletePrefix = boxEnd
                            awaitingMediaData = false
                        }
                    }
                }
                input.seek(boxEnd)
            }

            lastCompletePrefix.takeIf { it >= MIN_PARTIAL_MP4_BYTES }
        }
    }.getOrNull()
}

internal fun hasPlayableFragmentedMp4Prefix(file: File): Boolean =
    playableFragmentedMp4PrefixLength(file) != null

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
                val extendedSize = input.readLong()
                if (extendedSize <= 0L) return handlers
                extendedSize
            }
            else -> size32
        }
        if (boxSize < headerSize || boxSize > end - position) return handlers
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
