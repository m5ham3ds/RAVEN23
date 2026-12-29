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


## Automated acceptance — 29 December 2026

Current app main `3cadeac2757f9be48cd84e63cf58270b984a931c` passed:
- Android Release APK workflow [#52430935457](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935457): SUCCESS; 0 failed/skipped steps.
- Flutter-to-Laravel HTTP Integration [#52430935235](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935235): SUCCESS against the current Backend main with per-run disposable PostgreSQL and a local Laravel HTTP server.
- Flutter focused regression suite: **736 tests passed across 89 test files**; Analyze completed successfully (76 info-level notices, no errors).
- Android focused contracts: **57 passed** (3 Mihon ABI + 54 offline download/Media3); 0 failures, errors or skipped cases.
- ARM64 Release APK build, APK audit, package verification and signer verification: SUCCESS.

APK evidence: artifact `18108065852`, `47,534,521` bytes (45.33 MiB), application ID `com.m5ham3ds.raven23`, native ABI `arm64-v8a` only, signer SHA-1 `5f5910d24c0328b2ae71ab4ec4c24340fd961610`, SHA-256 `2a80b64036f2772741207d9ae1eaf9c1e98ccb81e9ff144f751ac514992c9f4f`.

**Acceptance boundary:** these are automated source/build/contract results. They do not verify the remote Google Cloud OAuth registration, deployed Render API behavior, actual phone/TV update prompts, physical uninstall/reinstall fingerprint persistence, real progressive export while downloading, or retry on the user's phone. No Render deploy, published release, production setting, or real device block was performed.
