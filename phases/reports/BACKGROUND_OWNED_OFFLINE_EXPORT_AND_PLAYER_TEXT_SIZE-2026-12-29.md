# Background-owned offline export and Player Settings text size

Date: 2026-12-29
Baseline: `e18b9bad2ab5e63a9c99e1a2ae8ccdd84dd2e892`

## Background export lifecycle

The incremental Transformer is now scheduled and owned by `OfflineExportKeepAliveService`, not by an Activity-owned export queue. Automatic exports and manual playback/save requests share one FIFO queue inside the foreground service. The service itself receives Media3 download-state updates, so the Activity/Flutter bridge no longer has to keep forwarding Transformer lifecycle events after the UI is closed.

The service restores the active ID from the AtomicFile journal, rebuilds automatic candidates from the persisted Media3 download index, and resumes interrupted work from the retained cache/staging files after process recreation. It remains independent from the launcher task (`android:stopWithTask="false"`) and does not stop when the user dismisses the Activity task. The exporter no longer shuts down the foreground service when one item finishes; the service drains queued items and exits only after its queue and journal are empty.

A partial CPU wake lock is held only while export work is active and released when the queue becomes idle or the service is destroyed. The manifest declares `WAKE_LOCK` and `FOREGROUND_SERVICE_MEDIA_PROCESSING`. On Android 15/API 35 and later, the export service uses the `mediaProcessing` foreground-service type, which matches MP4 transcoding; older Android versions continue to use `dataSync`. The service handles Android's foreground-service timeout by stopping promptly while preserving its journal/staged data so the next foreground session can resume.

## Player Settings

- `Player Settings → Subtitle → Text size` now defaults to **15**.
- Existing customized text sizes remain preserved. Existing installs that only inherited the prior automatically persisted default 12 are migrated once to 15; other stored sizes remain unchanged.
- Focused tests verify the 15 default and preservation of a saved choice.

## Changed files

- `android/app/src/main/AndroidManifest.xml` — add CPU wake-lock permission.
- `android/app/src/main/kotlin/com/m5ham3ds/raven23/downloads/OfflineExportKeepAliveService.kt` — service-owned FIFO, callback routing, automatic recovery, DownloadManager listener, CPU wake lock, and task-removal behavior.
- `android/app/src/main/kotlin/com/m5ham3ds/raven23/downloads/StreamDownloadExporter.kt` — remove per-item foreground-service shutdown.
- `android/app/src/main/kotlin/com/m5ham3ds/raven23/downloads/StreamDownloadsBridge.kt` — route manual export requests to the service and remove Activity-owned automatic scheduling/duplicate state callbacks.
- `android/app/src/test/kotlin/com/m5ham3ds/raven23/downloads/OfflineExportJournalTest.kt` — verify FIFO order, de-duplication, and pending-item removal.
- `lib/functions/subtitle_style.dart` — set default subtitle text size to 15.
- `test/player_subtitle_configuration_test.dart` and `test/settings_subtitle_language_migration_test.dart` — verify the default and preservation of saved values.
- `.github/workflows/android-ci.yml` — include the affected Flutter tests and exact Android queue cases.
- `phases/reports/BACKGROUND_OWNED_OFFLINE_EXPORT_AND_PLAYER_TEXT_SIZE-2026-12-29.md` — this report.

## Validation

CI must pass Flutter analysis and focused tests, Android Media3/export queue contracts, ARM64 Release APK build, and ABI/size audit. CI cannot reproduce the exact vendor task-swipe and battery-management policy; physical verification remains necessary by leaving RAVEN23 while a download/export is active and confirming both continue.
