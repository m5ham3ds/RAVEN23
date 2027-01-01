# Phase37 — Playback diagnostics client consent and reporting contract

- **Status:** ACCEPTED — client consent/runtime, Backend ingest/aggregate API and ADMIN aggregate-only UI all passed their latest CI gates. Production rollout remains a separate deployment gate.
- **Date:** 1 January 2027.
- **Repository:** `m5ham3ds/RAVEN23`.
- **Accepted RAVEN23 source head:** `245fb48eecbe1324116713c256f70a77360a520b` (runtime integration `ed47e7bd656838632e3ae8e55bd1cd9844469a4f`; final Dio test URL correction `245fb48eecbe1324116713c256f70a77360a520b`).
- **Companion Backend accepted source head:** `cd2c09b5f6dd7fe2d7ef4fe4123456045ecea253`.
- **Companion ADMIN accepted source head:** `229e01ebd3a6f8404b35f768c5ab8a6c3bab348d`.

## Current telemetry behavior

### Automatic player report

`AutomaticStreamReport` currently selects one in five player routes (20%). A selected report is emitted only when at least five minutes of actual content playback has been observed, and only when the player exits or is disposed. Pauses, ads, startup wait and buffering do not count toward the five-minute threshold. A failed start, early exit or any report below five minutes is omitted even if an error was recorded. Therefore this stream cannot be used to infer the total count of player sessions or a true global playback-start success rate.

The report includes performance values such as session/watch/buffer time, buffer count, errors, startup duration and outcome. It also spreads `StreamFeedbackContext.parameters`.

### Optional exit survey

The survey only appears for eligible player exits. Eligibility is at least 60 seconds of observed content playback or a playback/setup error. A random 10% selection is combined with a three-day per-installation cooldown. Its event path is still Mixpanel; this is voluntary sampled feedback, not a ticket workflow or population-wide metric.

### Existing content and identity fields

`StreamFeedbackContext.parameters` may include TMDB ID, season/episode numbers, channel and initial-channel IDs, media type, surface, provider, quality, network changes and source-switch count. AnalyticsService identifies authenticated users in Mixpanel. These legacy events are not suitable for a raw ADMIN event viewer and must not be forwarded as an opaque property map to Laravel.

### Consent and server path

- Mixpanel initializes with `optOutTrackingDefault: false` and automatic events enabled.
- SettingsProvider has no separate persisted `sharePlaybackDiagnostics` consent setting or explicit Backend-reporting opt-in.
- StreamFeedbackService documents that it uses Mixpanel and has no Firestore or extra Backend.
- No first-party playback-diagnostics API call exists in this flow.

This phase must not silently copy Mixpanel telemetry into Backend or change Mixpanel behavior as a side effect.

## Proposed client contract

- Add a separate, clearly described privacy setting for **Share playback diagnostics with RAVEN23**.
- Default OFF for new and existing installs. Store locally and persist changes without cloud-setting restore or account sync silently enabling it.
- Keep it independent from Mixpanel consent/tracking and optional feedback survey display.
- Revocation immediately stops future queuing and uploads. Previously received records follow Backend retention/deletion rules.
- Upload only typed allow-listed values. Do not pass `StreamFeedbackContext.parameters` directly to Backend.
- Build a separate privacy-safe DTO that omits TMDB/title/season/episode/channel IDs, provider URLs, all headers/tokens, account and device identifiers, stack traces and raw error messages.
- Use stable normalized provider aliases and finite reason codes shared with Backend.
- Derive version/build/platform from existing validated RAVEN23 request headers rather than trusting arbitrary payload strings.
- Batch a small number of events only while the app is already active; do not add a persistent background worker or continuous polling solely for diagnostics.
- Reporting must be best-effort: timeouts, offline state or API errors never interrupt playback, downloads, authentication or navigation.

## Source-level acceptance

- Consent defaults OFF after clean install and after upgrade.
- Consent survives app restart; revoke takes effect before another report is sent.
- Cloud preference sync cannot re-enable consent without a fresh local user action.
- Network mock proves no diagnostics request when consent is OFF, logged out, or the request cannot be authorized.
- Golden serialization tests prove forbidden keys/values are never sent, including when the underlying player context contains them.
- A malformed or unavailable report writer never changes player lifecycle or playback transitions.
- Android mobile and Android TV UI tests verify the preference label/state and focus behavior.

## Explicit non-goals

No raw user event inspection, content-level watch history in ADMIN, device fingerprint upload, support-ticket text, automatic crash upload, stream URL capture or telemetry destination change is included in this initial audit.

## Phase37 client slice — consent and typed allow-list

- Added an installation-local `share_playback_diagnostics_v1` preference. Missing/legacy values resolve to OFF. It bypasses account-scoped preference helpers and `SyncRuntime.accountStateChanged()`, so account cloud restore cannot enable it.
- Hydrates consent during app startup. Mobile and Android TV expose a clearly labeled privacy setting; TV can toggle it with remote focus/Select. Revocation updates the in-memory gate immediately and persists locally.
- Added a typed v1 event contract with finite event/media/surface/provider/failure/reason/outcome/network enumerations; a v1 batch is limited to 10 unique UUID events and 16 KiB.
- Only allow-listed fields serialize: schema/event UUID/time/type, coarse media/surface/provider/network classes, finite failure/outcome codes, and bounded integer startup/watch/buffering/count metrics.
- Golden tests prove the existing player context's TMDB ID, season/episode/channel identifiers, arbitrary provider values and other forbidden fields are not serialized. Negative tests cover malformed UUIDs, negative/out-of-range metrics and batch limits.
- A best-effort reporter gate rechecks consent immediately before a send, requires authentication, passes a Dio CancelToken and has a two-second timeout. It swallows writer failures and has no default writer, so it performs no network request until the first-party Backend endpoint is implemented.
- Legacy Mixpanel sampling, payloads, identity, survey prompts and automatic reports are unchanged. No data is copied from `StreamFeedbackContext.parameters`.
- Focused Flutter CI includes the consent/DTO contract test and mobile/TV settings regressions.

## Final CI acceptance — 1 January 2027

### RAVEN23 client

- Accepted source SHA: \`245fb48eecbe1324116713c256f70a77360a520b\`.
- Android CI run [#700](https://github.com/m5ham3ds/RAVEN23/actions/runs/53197046769): **35/35 steps passed**. Flutter Analyze, focused pre-build tests (including the consent/runtime contract suite), Android ABI/offline-download tests, ARM64 release APK build, APK size/ABI audit and artifact upload all passed.
- Laravel HTTP Integration run [#296](https://github.com/m5ham3ds/RAVEN23/actions/runs/53197046672): **success**.
- APK artifact: \`RAVEN23-apk\`, ID \`18425177399\`, archive size **45,264,303 bytes**.
- Build report: artifact \`RAVEN23-build-report-and-diagnostics\`, ID \`18425177409\`.
- The app APK uses the CI development-signing configuration. No physical-device install/playback or production-signing acceptance is implied.

### RAVEN23-BACKEND

- Accepted source SHA: \`cd2c09b5f6dd7fe2d7ef4fe4123456045ecea253\`.
- Docker / Neon PostgreSQL rehearsal run [#1124](https://github.com/m5ham3ds/RAVEN23-BACKEND/actions/runs/53196060013): **success**, 32/32 steps.
- Auth Regression run [#746](https://github.com/m5ham3ds/RAVEN23-BACKEND/actions/runs/53196059988): **success**.
- Pint run [#868](https://github.com/m5ham3ds/RAVEN23-BACKEND/actions/runs/53196060021): **success**.
- Security run [#870](https://github.com/m5ham3ds/RAVEN23-BACKEND/actions/runs/53196060017): **success**.
- Migration \`000037\` remains immutable; migration \`000038\` adds the nullable client event timestamp. The oversized-upload regression fixture no longer allocates or MIME-sniffs a 10 MiB file under the 128 MiB CI memory cap.

### RAVEN23-ADMIN

- Accepted source SHA: \`229e01ebd3a6f8404b35f768c5ab8a6c3bab348d\`.
- ADMIN Android CI run [#194](https://github.com/m5ham3ds/RAVEN23-ADMIN/actions/runs/53198057713): **29/29 steps passed**, including Flutter Analyze, all unit/widget tests, ARM64 release APK build, native-library layout report, package/ABI validation, persistent CI signer verification and artifact upload.
- APK artifact: \`RAVEN23-ADMIN-arm64-v8a-apk\`, ID \`18425820180\`, archive size **10,596,277 bytes**.
- The three new widget tests cover authorized aggregates, suppressed cohorts and the dedicated permission-denied state.

### Privacy and deployment boundary

- The client defaults to OFF, stores consent locally, synchronizes it only for an authenticated non-guest account, closes the upload gate immediately on revoke, and never reuses the Mixpanel property map.
- Backend enforces the separate consent record, finite allow-list, idempotency, 16 KiB / 10-event limits, per-account rate limit, 15-minute event-time window, 30-day retention and minimum cohort 10.
- ADMIN exposes only grouped aggregate results under \`support.playback.read\`; no raw event/user/device browser exists. Suppressed cohorts expose no counts or groups.
- CI acceptance is complete across all three repositories. **Production deployment is not claimed**: the Backend migration \`000038\` must be applied in the target database, the Laravel scheduler must run \`playback-diagnostics:prune\` (scheduled daily at 04:20), and the server hash-key configuration must be verified before enabling production reporting. The config uses \`PLAYBACK_DIAGNOSTICS_HASH_KEY\` with \`APP_KEY\` as fallback.
- No live Render deployment, physical-device playback test, support-ticket workflow or production-signed release was performed as part of these CI gates.
