# Offline MP4 export: muxer timeout and retry lifecycle

Date: 2026-12-29
Baseline: `92034cebc4ee02ed92d4ff3343a3e92aca121055`
Scope: repair the cache-backed Transformer export that starts while Media3 is downloading, and make explicit retry use the already completed download cache.

## Root cause addressed

RAVEN23's exporter reads only from the Media3 cache. At a cache boundary, `CacheWaitingDataSource` intentionally waits for the next downloaded range rather than falling back to the network. Transformer also has a separate maximum-delay watchdog between muxer output samples. Its default is unsuitable for this deliberate wait and can abort with `ERROR_CODE_MUXING_TIMEOUT` even though the source download is progressing normally.

The exporter now passes `C.TIME_UNSET` to `setMaxDelayBetweenMuxerSamplesMs`, disabling only that short per-sample timeout. RAVEN23's own 30-minute export watchdog remains in place, as does the cache reader's bounded wait. The original incremental export still starts while the download is active; this change does not defer the first conversion until 100% download completion.

Official Media3 troubleshooting guidance documents this setting for exports that wait on remote media buffers:
https://developer.android.com/media/media3/transformer/troubleshooting

## Retry and playback error handling

- The muxer failure message no longer claims the original cache is directly playable through the current Flutter player. Playback requires the validated MP4 file.
- The offline-player Retry button now calls the native explicit retry path first. For a completed source, that clears the terminal export-failure marker and rebuilds from the saved Media3 cache; it does not enqueue the source URL or download the movie again.
- The UI then joins the same active export operation to obtain the final validated MP4 path.

## Files changed

- `android/app/src/main/kotlin/com/m5ham3ds/raven23/downloads/StreamDownloadExporter.kt` — disable only Transformer’s sample-gap watchdog; retain app-level timeout and truthful error message.
- `android/app/src/test/kotlin/com/m5ham3ds/raven23/downloads/StreamDownloadStorePlayerContractTest.kt` — assert the cache-gap timeout policy.
- `.github/workflows/android-ci.yml` — require the new contract test in the focused Android CI gate.
- `lib/screens/common/offline_player_screen.dart` — make Retry reset the terminal failure and use cached export retry.
- `phases/reports/OFFLINE_EXPORT_MUXER_TIMEOUT_AND_RETRY-2026-12-29.md` — this phase report.

## Verification status

Source-level changes are committed on `main`. Android contract tests, Flutter analysis/tests, APK build, ABI audit and Laravel HTTP E2E are pending the CI run for this commit. Physical-device playback/export has not been performed by CI and remains a required owner-side acceptance check.
