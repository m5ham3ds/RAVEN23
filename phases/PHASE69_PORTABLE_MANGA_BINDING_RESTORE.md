# PHASE69 — Restore portable Manga bindings and chapter-read identity

- Date: 25 December 2026
- Repository: `m5ham3ds/RAVEN23`
- Branch: `main`
- Status: implementation authored; CI pending; second-device acceptance open.

## Confirmed defects

1. `applyAccountState()` stored portable Manga source bindings under the account-scoped cloud key, but no method read that key. `bindingFor()` only read the local binding containing the installation-specific Mihon source ID.
2. When a fresh installation had no local binding, the Manga work screen searched sources in default/last-good order and ignored the account's previously saved portable source name.
3. `setRead()` wrote cloud progress under `anilistId::chapterUrl` without a source name, while `saveProgress()`, export/import and cross-device restore used `anilistId::sourceName::chapterUrl`. This created duplicate/unmatchable cloud entries for chapters marked read from the chapter list.

## Changes

- Added `portableBindingHintFor()` which reads account-scoped source name/title/portable URL while never returning a Mihon numeric source ID.
- Saving or removing a local work binding now also writes/removes its portable account-owned hint, triggering the existing account-state sync notification.
- When there is no local binding, Manga auto-resolution prioritizes the matching source name from the cloud hint, but still performs the existing strict whole-title match before binding. The receiving installation creates its own local source ID.
- `setRead()` now uses the same source-name-based portable progress key as `saveProgress()`.
- Added regression tests for owner-isolated portable binding hints and read-progress key consistency.

## Safety

- Mihon numeric source IDs, installed source settings, credentials, cookies, and source-local identities remain device-local.
- Automatic binding continues to require a strict AniList title/alias match; the cloud hint only influences candidate order.
- No backend contract or schema changed.
- No Manga progress, library or reader preferences were cleared.

## Validation

| Gate | Status |
|---|---|
| MangaReadingStore regression tests | Pending CI |
| Flutter analyze and focused inventory | Pending CI |
| ARM64 APK build and artifact audit | Pending CI |
| Physical second-device Manga restore | Not run; required |
| Account switching on one device | Not run; required |

PHASE69 is not accepted until CI and the device-level restore checks pass.
