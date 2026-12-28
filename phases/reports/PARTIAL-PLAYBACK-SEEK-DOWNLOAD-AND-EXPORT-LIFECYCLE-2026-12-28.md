# Partial playback seeking, download continuity and export lifecycle

Date: 28 December 2026  
Repository: `m5ham3ds/RAVEN23`  
Branch: `main`  
Baseline: `c624d7d5424c807c1487db21363aacdc2d6f0f64`

## Reported failures

1. Partial playback was followed by an apparent download stall.
2. Pausing and resuming the download caused offline preparation to be restarted.
3. Seeking or pausing a partial video could rewind it to the beginning.
4. Returning after a pause near completion caused a new export from the start.

## Findings and correction

- The partial-media provider used a one-way `ParcelFileDescriptor.createPipe()`. It could only copy bytes forward, so it could not honour the random byte offsets requested when the player seeks.
- The partial file inspector returned only a boolean. The growing reader therefore had no safe boundary for the last complete MP4 media fragment.
- Export work and active IDs lived in memory in the Activity-bound bridge/exporter path. A fresh process could not identify the outstanding export.
- A new export request deleted the previous staging file before checking whether another export was active.
- The cache reader was configured with `FLAG_BLOCK_ON_CACHE` while also wrapped by a cache-gap wait/reopen data source.
- A deliberate `STATE_STOPPED` wait consumed the cache-reader/export watchdog deadlines.

The correction replaces the pipe with a seekable proxy descriptor that reads the actual requested byte offset and exposes only the complete fragmented-MP4 prefix. A partial read waits for the next verified fragment while the exporter is active. The last verified prefix is preserved in a separate recovery file before a new preparation generation replaces the staging file.

When finalization succeeds, open proxy readers switch to the validated completed MP4 before the recovery prefix is removed, so a player already in partial playback can continue through the end. The export job is journaled atomically and kept alive in a dedicated foreground service with `START_STICKY` and `stopWithTask=false`. The Media3 download remains owned by the existing DownloadService, which is also explicitly independent of the Activity task. Download pause state suspends the export watchdog and cache wait deadline; resuming restarts them. Missing cache ranges remain cache-only and do not fall through to the network.

## Recovery boundary

Normal task dismissal is not a force-stop. The foreground services are intended to keep their work alive when the player screen or app task is dismissed. If Android force-stops the package or kills the process, the in-memory Transformer cannot be serialized; the service reconstructs preparation from the durable Media3 download cache and retains the last verified partial MP4. This is safer than deleting the partial prefix, but does not claim to serialize Media3 Transformer's internal muxer state across a force-stop.

## Verification required

The CI gate now includes tests for random-offset proxy reads, waiting at the verified tail, reader release, pause-aware cache waiting, and journal recovery from a fresh instance. Compilation, focused Android tests, ARM64 APK build/audit, and physical-device scenarios remain pending until GitHub Actions and device checks complete. No backend, Render, or RAVEN23-PLAYER files are changed.
