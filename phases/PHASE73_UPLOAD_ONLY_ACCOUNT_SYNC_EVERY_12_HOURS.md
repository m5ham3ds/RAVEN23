# PHASE73 — Upload-only account sync every 12 hours

**Status:** Automated GitHub Actions CI passed on app main commit a8c812207cd2666bc2b410016c8fd5b458080eca and backend main commit 48593422f7db8442c6fe00195787dc5165638265; physical-device acceptance remains pending.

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

## CI verification — 26 December 2026

**App repository**

- Android APK workflow: https://github.com/m5ham3ds/RAVEN23/actions/runs/51990411057 — success.
- Flutter-to-Laravel HTTP E2E: https://github.com/m5ham3ds/RAVEN23/actions/runs/51990411015 — success.
- Dart formatting, Flutter Analyze, and focused Flutter regression suite — success; 697 tests passed.
- The lifecycle test verifies one upload on first eligibility, no second upload at 11 hours, no work while backgrounded, and one further upload only after 12 hours when the app resumes.
- Android Gradle Wrapper — success.
- Android ABI/Media3/offline-download contracts — 27/27 passed (3 Mihon ABI + 24 offline-download/Media3), with zero failures, errors, or skipped cases.
- Release APK built and audited: application ID com.m5ham3ds.raven23; arm64-v8a only; 47,502,089 bytes (45.30 MiB); 6 native libraries.
- APK artifact: RAVEN23-apk, artifact ID 17929335403. SHA-256: 70ba1adfc8d76da85958e2580808f29c706dc765dcc7c1b22f9f2f62567812a3.

**Backend repository**

- Docker and portable runtime: https://github.com/m5ham3ds/RAVEN23-BACKEND/actions/runs/51989603129 — success, including SQLite, restricted-role PostgreSQL, migration/backup/restore, S3Mock and isolated rollback rehearsal.
- Security scans: https://github.com/m5ham3ds/RAVEN23-BACKEND/actions/runs/51989603127 — success, including the production-image vulnerability policy.
- Authentication regression: https://github.com/m5ham3ds/RAVEN23-BACKEND/actions/runs/51989603130 — success.
- Laravel Pint: https://github.com/m5ham3ds/RAVEN23-BACKEND/actions/runs/51989603068 — success.
- Signed SLSA provenance and SBOM attestations were generated for the release and rollback images.
- Composer security floor: nesbot/carbon ^3.17. The rollback rehearsal accepts only this reviewed Composer constraint difference and fails closed on other manifest changes.

## Current result and remaining acceptance

All automated CI gates for PHASE73 and the associated Android build passed. Automatic startup/login paths now schedule the upload-only worker rather than invoking syncAll; guest ownership transfer and legacy-owner re-key remain explicit one-off operations.

Physical-device acceptance is still required. On the Android device, verify that local pending edits upload once when the account first becomes eligible; repeated reopen/background/foreground cycles before 12 hours do not trigger another upload; local edits remain pending until their next due upload; an upload-only request does not download or apply remote data or display a normal sync-complete notification; and the next upload becomes due after 12 hours. CI alone is not a physical-device pass.


## Coordinated ADMIN/backend update integration — 28 December 2026

The next cross-repository work is tracked in `phases/PHASE74_BACKEND_RELEASE_BOOTSTRAP_CLIENT_UPDATE_AND_MAINTENANCE.md`. It is scoped to version headers, sparse bootstrap preservation, minimum-build comparison and the maintenance screen; it does not modify playback, subtitles, downloads or account-sync behavior.
