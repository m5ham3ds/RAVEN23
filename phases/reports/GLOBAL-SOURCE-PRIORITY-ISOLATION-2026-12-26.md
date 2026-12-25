# Global Source Priority Isolation — 2026-12-26

## Owner directive

Movies, Series and Anime source-priority lists are app-wide policy, not account-owned preferences. Their existing order must not be uploaded with any user's data, merged from account snapshots, or changed by login/logout/account synchronization.

## Audit findings

- `AccountStateSyncEngine.collections` is limited to `search_history`, `manga_state`, and `account_preferences`.
- `AccountStateLocalStore._portablePreferenceKeys` is an explicit allowlist of UI preferences (language, theme, subtitles, app colour, resolution, audio language); source-priority keys are not included.
- Source-priority values use global SharedPreferences keys `raven23.source_priorities.v1.<category>` and `raven23.source_backups.v1.<category>`, not account-scoped owner keys.
- The account preference merge previously retained unknown remote fields. This is now filtered through the same allowlist before merge, so priority fields from an old/foreign payload cannot be preserved or re-uploaded.
- No dedicated remote source-priority configuration endpoint was found in the current app/backend contracts. The category order is currently supplied by the app-owned `SourcePriorityPolicy` while repository catalogs are fetched from their own indexes. This report does not claim a separate remote priority feed exists.

## Changes

- Added strict allowlist filtering for account preference merge.
- Added a regression test that seeds PRIMARY/BACKUP, injects fake priority fields into local and remote account payloads, and verifies neither merge nor apply can alter the global lists.
- Made production `SourcePriorityManager` read-only by default. Default lanes can be seeded only when the corresponding global key does not exist; an existing or deliberately empty list is never overwritten.
- Kept mutation helpers available only to explicitly opted-in tests; production cannot add, remove, swap, reorder, auto-promote or auto-rank source lanes.
- Made the Choose source priority screen display the global lists without edit controls.
- Repository removal no longer deletes the global priority identities. Unavailable sources are simply skipped during a scan and retain their position if the repository returns.
- Updated the source-priority guardrails and marked PHASE60's former editable behavior as historical.

## Validation gates

- Pending: Flutter Analyze.
- Pending: focused account-state, source-priority manager, and unified source execution tests.
- Pending: Android APK build and Laravel HTTP E2E.

## Important distinction

The source repository manifests/catalogs continue to be fetched from their configured repository URLs. The ordered category policy is currently built into `SourcePriorityPolicy`; a separate server-hosted priority JSON feed would require an explicit endpoint/URL and schema. No account endpoint is used for that purpose.
