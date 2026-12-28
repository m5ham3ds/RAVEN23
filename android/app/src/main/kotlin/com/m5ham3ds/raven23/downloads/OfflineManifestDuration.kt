package com.m5ham3ds.raven23.downloads

import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.dash.manifest.DashManifest
import androidx.media3.exoplayer.hls.HlsManifest
import androidx.media3.exoplayer.hls.playlist.HlsMediaPlaylist

/**
 * A finite duration for the exact manifest snapshot that Media3 will download.
 * Live/event playlists and unbounded MPDs must never be reported as complete
 * offline downloads.
 */
@OptIn(UnstableApi::class)
internal fun offlineManifestDurationMs(manifest: Any?): Long? = when (manifest) {
    is HlsManifest -> hlsOfflineDurationMs(
        hasEndTag = manifest.mediaPlaylist.hasEndTag,
        durationUs = manifest.mediaPlaylist.durationUs,
    )
    is HlsMediaPlaylist -> hlsOfflineDurationMs(
        hasEndTag = manifest.hasEndTag,
        durationUs = manifest.durationUs,
    )
    is DashManifest -> dashOfflineDurationMs(
        dynamic = manifest.dynamic,
        durationMs = manifest.durationMs,
    )
    else -> null
}

internal fun hlsOfflineDurationMs(hasEndTag: Boolean, durationUs: Long): Long? {
    if (!hasEndTag || durationUs <= 0L || durationUs == C.TIME_UNSET) return null
    return (durationUs / 1_000L).takeIf { it > 0L }
}

internal fun dashOfflineDurationMs(dynamic: Boolean, durationMs: Long): Long? {
    if (dynamic || durationMs <= 0L || durationMs == C.TIME_UNSET) return null
    return durationMs
}

/** Reject a manifest that is obviously a short clip for a longer requested title. */
internal fun isOfflineManifestDurationCompatible(
    manifestDurationMs: Long,
    expectedDurationMs: Long,
): Boolean {
    if (manifestDurationMs <= 0L || expectedDurationMs <= 0L) return false
    val toleranceMs = maxOf(2L * 60L * 1_000L, expectedDurationMs / 10L)
    return kotlin.math.abs(manifestDurationMs - expectedDurationMs) <= toleranceMs
}
