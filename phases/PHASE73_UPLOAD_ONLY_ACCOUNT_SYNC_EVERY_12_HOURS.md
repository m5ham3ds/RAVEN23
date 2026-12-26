# PHASE73 — Upload-only account sync every 12 hours

**Status:** Implementation prepared; GitHub Actions and device acceptance are pending.

## Goal

Stop automatic pull/push reconciliation from running every time RAVEN23 returns to the foreground. Automatic account synchronization is now a local-delta upload path, separated from explicit full reconciliation.

## Required behavior

1. When an authenticated account becomes eligible and the app is opened, run one upload-only pass if no successful pass exists for that account on this installation.
2. Persist the successful completion time under `sync.<owner>.upload_only.last_success_utc`.
3. The next automatic upload becomes due after 12 hours. A foreground resume only checks the persisted due time; it does not start a new sync just because the app resumed.
4. The foreground timer is suspended while the app is backgrounded. On the next resume, the scheduler recalculates whether the 12-hour window has elapsed.
5. A failed pass keeps pending local data intact and retries after a bounded 15-minute delay while the app remains active.
6. A local edit does not immediately launch a cloud sync.
7. Automatic upload does not download account rows, apply server snapshots to local stores, advance pull cursors, run account-state UI hydration, or emit normal synchronization-complete notifications.

## Upload-only domain paths

- **Bookmarks:** send only unacknowledged local additions and deletion journal entries. If there is no pending delta, make no request. The acknowledgement response does not contain the remote bookmark union.
- **Recently watched:** send rows marked `synced = 0`; mark only the exact acknowledged local version as synced. The upload endpoint does not create or issue a per-device snapshot checkpoint.
- **Wellness:** send pending sessions and daily-summary writes. Return immediately after upload acknowledgement; do not request session or daily change pages.
- **Account state:** compare local state with the last accepted local base and send only when it differs. The request carries the base revision and base payload. Laravel performs a conflict-aware server-side merge and returns no account payload; the client does not apply remote values.
- **Playlists:** send queued operations and consume their operation receipts only. Do not read playlist/list change pages or advance the pull checkpoint.

## Conflict policy

- Search history unions non-conflicting entries.
- Manga state merges by item identity and update timestamps; unresolved same-key conflicts preserve the already accepted server value.
- Preferences fill missing server fields from local state. A conflicting existing server preference is preserved unless the base proves that the server value has not changed since the client last accepted it.
- An upload acknowledgement is not permission to replace local account data with a server snapshot.

## Separate, intentionally retained flows

Guest-to-account ownership transfer and legacy-owner re-key remain explicit one-off transfer operations with their existing validation and acknowledgement protocol. The periodic scheduler must not turn a pending transfer marker into an implicit full pull. The existing explicit/manual full-sync entry point remains separate from automatic upload-only scheduling.

## Acceptance gates

- Flutter format and static analysis.
- Focused tests for deferred local changes, account-state upload-only requests, bookmark upload-only acknowledgement, recently-watched upload-only requests, and wellness upload-only behavior.
- Laravel feature tests for all five upload-only API contracts, including no snapshot/change-stream payload and safe account-state conflict handling.
- Android Gradle, Media3/download ABI tests, and ARM64 APK build remain independent gates for PHASE72 and must not be represented as completed by this phase.
- Physical-device acceptance remains required: create or edit local account data, confirm it uploads once, reopen the app repeatedly without a second upload, and confirm a new upload becomes due only after 12 hours.

## Current result

The app and backend changes, as well as focused regression tests, are prepared for main-branch CI. This report must be updated with exact workflow run IDs, job outcomes, and APK artifact evidence after CI completes. No CI pass or physical-device acceptance is claimed here.
