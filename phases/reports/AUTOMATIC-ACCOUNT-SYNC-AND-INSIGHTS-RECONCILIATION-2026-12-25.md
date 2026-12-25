# Automatic Account Sync and Viewing Insights Reconciliation

**Date:** 25 December 2026  
**Repository:** `m5ham3ds/RAVEN23`  
**Branch:** `main` only  
**Status:** Implementation committed; exact-SHA Android CI and two-device acceptance pending.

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
- GitHub Actions must pass on the exact commit before code acceptance.
- A second Android device must still be used to verify upload from device A, automatic download to device B, account switching, and manual full reconciliation after an injected transient failure.
- Android process-death/background execution is not guaranteed by a Dart foreground timer. Data remains durable locally and retries on next app launch/resume; OS-scheduled background execution would require a separate WorkManager acceptance slice.
- No raw user account data is written into the public application repository. Portable encrypted backup/restore is a separate data-protection workstream and is not claimed complete by this sync change.
