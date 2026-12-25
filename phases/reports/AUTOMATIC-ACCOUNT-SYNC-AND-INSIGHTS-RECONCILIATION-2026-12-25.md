# Automatic Account Sync and Viewing Insights Reconciliation

**Date:** 25 December 2026  
**Repository:** `m5ham3ds/RAVEN23`  
**Branch:** `main` only  
**Status:** Implementation and exact-SHA CI ACCEPTED; physical two-device acceptance and OS-scheduled background execution remain open.

## Root cause confirmed from the current source

1. `SyncRunner.autoSync()` existed, but no foreground lifecycle or periodic caller invoked it. The app synced on startup/authentication and in response to selected local mutations, but did not reliably poll remote changes while the app remained open.
2. The Viewing Insights `Synchronize` button called `WellnessProvider.syncNow()`, which only invoked the Wellness sync runner. It did not reconcile account preferences, search history, Manga state, bookmarks, recently watched items, or custom playlists.
3. A previous successful periodic timestamp could suppress an automatic retry after a later local failure, because the runner's due check did not prioritize its current error state.

## Implementation

- Added a Flutter app-lifecycle listener. When the signed-in app resumes, it immediately starts an automatic account reconciliation. While the app remains in the foreground, a one-minute poll asks each data-domain runner whether its two-minute interval is due.
- Pauses the timer when the application leaves the resumed state. Pending local records remain on device; the next launch/resume retries them. This change does not claim guaranteed execution while Android has terminated the application process.
- Automatic reconciliation covers existing account sync runners: bookmarks, recently watched, Viewing Insights/wellness, account-state documents (search history, Manga state and account preferences), and custom playlists.
- Shortens bookmark and playlist fallback polling intervals to two minutes so remote changes appear without needing to revisit a dedicated page.
- A runner in error state bypasses the previous-success interval and retries on the next automatic poll.
- Preserves serialized, owner-scoped runners and the existing debounce path for local writes.
- Changes the Viewing Insights button to force a full sync across all existing domains. It remains available for manual recovery and conflict reconciliation.
- Adds aggregate status/last-sync reporting so the toolbar does not display Wellness-only completion as completion of the whole account.
- Calls account-preference hydration after accepted account-state pulls, including periodic pulls.
- Adds a regression test proving a recent successful interval does not suppress a later failed runner's automatic retry.

## Acceptance boundary

- Static source review confirms search-history setters, Manga state writes, account preference setters, bookmark changes, recent-history changes, playlist edits and wellness writes already notify their respective sync runner. This implementation adds the missing lifecycle/polling driver and fixes the manual action's scope.
- **Accepted implementation SHA:** `87b2a3208331338dcb37cc19008b0ab71b11f6a8`.
- **GitHub Actions run:** #51791498002 — Android APK Build **SUCCESS** and Laravel HTTP Integration **SUCCESS** on the exact SHA. Run URL: https://github.com/m5ham3ds/RAVEN23/actions/runs/51791498002.
- **Flutter Analyze:** command exit code 0; 66 informational lint/style findings, no analyzer failure.
- **Focused Flutter pre-build suite:** **621 tests passed**; includes `sync_runner_test.dart`, `account_state_sync_engine_test.dart`, `laravel_sync_coordinator_test.dart`, `manga_reading_store_test.dart`, owner-transfer and auth regressions.
- **Android unit contracts:** 3/3 `MihonExtensionLoaderAbiTest` cases and 22/22 `StreamDownloadStorePlayerContractTest` cases passed.
- **Flutter-to-Laravel HTTP E2E:** SUCCESS against an isolated CI Laravel service and temporary PostgreSQL database.
- **Release APK:** artifact `RAVEN23-apk`, 47,523,413 bytes (45.32 MiB), package `com.m5ham3ds.raven23`, native ABI `arm64-v8a` only. APK audit passed.
- **Actual APK signing SHA-1:** `5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10`; matches the app signing SHA-1 configured by the owner. The artifact uses the CI development signing identity and is not a production-distribution key.
- **Artifact ID:** `17850829237`; download from the Actions run above under **Artifacts → RAVEN23-apk**.
- Follow-up safety correction in commit `87b2a3208331338dcb37cc19008b0ab71b11f6a8`: pending guest-to-account transfer markers force a full reconciliation, so interval-skipped runners cannot prematurely qualify the local source for cleanup. Successful direct syncs also satisfy the next automatic interval.
- A second Android device must still be used to verify upload from device A, automatic download to device B, account switching, and manual full reconciliation after an injected transient failure.
- Android process-death/background execution is not guaranteed by a Dart foreground timer. Data remains durable locally and retries on next app launch/resume; OS-scheduled background execution would require a separate WorkManager acceptance slice.
- No raw user account data is written into the public application repository. Portable encrypted backup/restore is a separate data-protection workstream and is not claimed complete by this sync change.

## Final operational boundary

- Automatic sync runs on app launch/resume and polls every minute while the app remains in the foreground; each data domain has a two-minute successful-sync interval. Local mutation hooks keep their debounced upload path.
- This is **foreground/resume automatic sync**, not a promise that Dart code continues to run after Android kills the app. Durable local changes retry at the next app launch/resume.
- The `Viewing Insights → Synchronize` action is retained as a manual **full-account reconciliation** path, not as a prerequisite for ordinary upload/download.
- No real second-device session was performed as part of CI; physical upload on device A and automatic download on device B remain owner-device acceptance.
- No raw account data was added to the public Git repository. GitHub repository backup of user data is not implemented; the separate encrypted, restorable, provider-neutral backup design remains open.