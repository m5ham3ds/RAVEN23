# Cross-device sync audit and restoration — 25 December 2026

## Finding

The production APK workflow explicitly passed `RAVEN23_AUTH_ONLY=true`. `MigrationFlags.fromRuntime()` returns `auth` only when that flag is true, and `main.dart` configures `SyncRuntime` from `migrationFlags.auth && migrationFlags.sync`. Therefore all existing Laravel sync engines were disabled in that APK build.

A second lifecycle gap existed: the root app called `syncAll()` at startup, but interactive sign-in after startup only activated the account owner and reset view providers. It did not schedule a cloud reconciliation.

## Implementation

- Disable the auth-only preset in the APK workflow while leaving local-development mode false and Firebase disabled.
- Add a post-authentication callback that fires only after successful session persistence and guest merge.
- The injector uses that callback to schedule a best-effort sync for the exact authenticated owner. Errors are swallowed at scheduling boundary and do not undo a valid login.
- Add a session test for the callback.

## Cloud coverage discovered

| Data | Existing source/API | Disposition |
|---|---|---|
| Movie/TV bookmarks | BookmarkSyncEngine + `/sync/bookmarks` | Existing; disabled by build flag |
| Recently watched and video progress | RecentSyncEngine + `/sync/recently-watched` | Existing; disabled by build flag |
| User-created playlists | PlaylistSyncEngine + `/sync/playlists` | Existing; disabled by build flag |
| Viewing Insights | Wellness sessions/daily API + local Insights derivation | Existing; disabled by build flag |
| Search history (mobile/TV) | SharedPreferences | Local-only; new sync contract required |
| Manga/manhwa saved/read/progress/preferences | MangaReadingStore SharedPreferences | Local-only and not account-scoped |
| General preferences | Backend preference route currently covers locale/timezone only | Add a deliberate safe allowlist |
| IPTV / imported local M3U | SharedPreferences plus local files | Not migrated; requires credential and file-storage policy |

## Data safety

This update does not clear or rewrite local data. The next phase must add remote upload/pull and account partitioning for currently local-only domains, with per-record revisions/tombstones, idempotency, ownership tests and two-device tests. Numeric Mihon source IDs and device-local file paths must not be treated as portable identifiers.

## Verification status

The new Flutter session regression and Android CI gates must pass before distributing the APK. Real cross-device acceptance remains required: use one existing account on a second clean install and compare every domain after initial full sync and after offline edits/resume. Do not claim the full account data scope complete based on the code-level fix alone.
