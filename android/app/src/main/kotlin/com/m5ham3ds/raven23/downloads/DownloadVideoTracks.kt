package com.m5ham3ds.raven23.downloads

import androidx.media3.common.C
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi

/**
 * Resolves the exact requested rendition. A missing resolution is an error,
 * never permission to silently select a lower track.
 */
internal fun requireExactVideoHeight(
    requestedHeight: Int,
    availableHeights: Iterable<Int>,
): Int {
    require(requestedHeight > 0) { "The selected video height must be positive." }
    val available = availableHeights
        .filter { it > 0 }
        .distinct()
        .sortedDescending()
    check(requestedHeight in available) {
        "The selected ${requestedHeight}p rendition is unavailable. " +
            "Available renditions: ${available.joinToString { "${it}p" }.ifBlank { "none" }}."
    }
    return requestedHeight
}

@UnstableApi
internal object DownloadVideoTracks {
    private data class Candidate(
        val group: Tracks.Group,
        val index: Int,
    ) {
        val format get() = group.getTrackFormat(index)
    }

    fun exactOverride(
        tracks: Tracks,
        requestedHeight: Int,
    ): TrackSelectionOverride {
        val candidates = buildList {
            for (group in tracks.groups) {
                if (group.type != C.TRACK_TYPE_VIDEO) continue
                for (index in 0 until group.length) {
                    if (group.isTrackSupported(index)) add(Candidate(group, index))
                }
            }
        }

        requireExactVideoHeight(
            requestedHeight,
            candidates.map { it.format.height },
        )
        val selected = candidates
            .filter { it.format.height == requestedHeight }
            .maxByOrNull { it.format.bitrate.coerceAtLeast(0) }
            ?: error("The selected ${requestedHeight}p video rendition is unavailable.")
        return TrackSelectionOverride(
            selected.group.mediaTrackGroup,
            listOf(selected.index),
        )
    }

    fun hasSelectedHeight(tracks: Tracks, requestedHeight: Int): Boolean =
        tracks.groups.any { group ->
            group.type == C.TRACK_TYPE_VIDEO &&
                (0 until group.length).any { index ->
                    group.isTrackSelected(index) &&
                        group.getTrackFormat(index).height == requestedHeight
                }
        }
}
