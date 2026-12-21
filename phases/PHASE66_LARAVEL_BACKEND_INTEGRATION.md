# PHASE66 — Laravel Backend client integration and account journeys

**Status:** IN_PROGRESS  
**Opened:** 21 December 2026  
**Repositories:** m5ham3ds/RAVEN23 and m5ham3ds/RAVEN23-BACKEND  
**Branch policy:** main only; no additional branches.

## 1. Owner authorization and rules

The owner explicitly authorized direct read, audit and modification of the primary RAVEN23 repository for integration with RAVEN23-BACKEND. Backend decision D-061 records the reopening and supersedes D-054 only within repository-access scope. Work is performed directly on `main` in both repositories.

All `phases` rules remain applicable. No unrelated player, offline/download, subtitle, source-order, Manga, Home or navigation behavior is changed without a direct integration need and focused regression evidence. Laravel is authoritative for new account/session flows. Google Sign-In uses a Google ID token exchanged through `POST /api/v1/auth/google`; it is independent of Firebase Authentication. Legacy Firebase accounts remain gated by App Phase65C and Backend Phase12A; no email-only account match or local owner-data deletion is permitted.

## 2. Baselines and CI

- App before Phase66 fixes: `69129e97862af2bc1b6255d960acd300926079c3`.
- App source after fixes and test import correction: `2639d79dc21345cf6b9ec2d1f75b0d00d61182f5`.
- App CI #384 passed completely on the pre-fix baseline, including ARM64 APK build and artifact/ABI audit.
- App CI #385 was cancelled by the next source push; not a test failure.
- App CI #386 was cancelled when docs commit `5442a2f` was pushed. Before cancellation it passed formatter, Flutter analyze, focused Flutter tests (including new regression tests) and Gradle Wrapper; Android ABI/offline tests had not completed.
- App CI #387 was cancelled by docs commit `feceee0`. App CI #388 is the latest run on `feceee0`; at last poll it passed formatter, analysis, focused Flutter tests and was at Gradle Wrapper generation. Docs pushes do trigger Android CI, even without source changes. No app source code has changed after `2639d79`.
- Backend API manifest SHA `9a71792808e21634f4c4cb115ce9fbda1c1e09d6` contains 42 route/method/auth records. Backend Phase16 includes the source audit and reports.
- Backend head `5fe45c8afa60a67ca9fca4b5ac34bfcbb688fd8a`: Docker #880, Security #626, Auth #502 and Pint #624 all SUCCESS. Later backend docs head and its current runs are tracked in Backend STATUS.

## 3. Existing functionality verified by source audit

The app already has Laravel API/repository/session paths for:
- Create account using email/password.
- Login using email/password.
- Google Sign-In (Google ID token to Laravel).
- Guest account and conversion/merge hooks.
- Secure token storage, session restore, logout and expiration handling.
- Profile retrieval/update, username check, change-email/password and account deletion.
- Forgot-password request and selected supported sync operations.

Backend has matching routes for the above, plus reset-password, email verification and Sanctum device-session list/revoke routes. Source-level route compatibility and mocked tests do not prove live server E2E.

## 4. Phase66 code changes

Direct app commits:
- `221a9a8a556d9bea99184be2d48ab0b2e2a7d971`
- `2639d79dc21345cf6b9ec2d1f75b0d00d61182f5`

Files changed:
1. `lib/core/config/migration_flags.dart` — clarified default Laravel mode and unsupported feature boundaries.
2. `lib/services/hosted_ads_repository.dart` — added `disable()` to clear the Laravel ads client, fetcher and cache.
3. `lib/main.dart` — configures Hosted Ads only when the ads feature is enabled; otherwise disables its loader. Does not alter unrelated network banners.
4. `lib/screens/user/password_change.dart` — minimum new password length changed from 7 to 8, matching Laravel validation.
5. `test/data/ads_repository_test.dart` — regression verifies disabled Hosted Ads return no campaigns, make no HTTP request and disable telemetry. Includes the BannerAd import.
6. `test/presentation/auth_screens_test.dart` — regression verifies a seven-character new password is rejected before a request reaches Laravel.
7. `.github/workflows/android-ci.yml` — adds the ads repository regression test to the focused Flutter suite.

## 5. Confirmed gaps and ordered follow-up work

- **66A — API route/payload reconciliation:** Backend manifest has 42 records. Continue comparing actual DTO, HTTP/auth mode, success/error envelope and cache behavior per Flutter consumer.
- **66B — core account flows:** existing email/password, Google OAuth, guest, restore/logout, profile and delete methods have source and mocked-contract coverage. Complete the current full CI run and address any failures.
- **66C — unsupported hosted ads:** implementation now disables the loader itself when the feature flag is false; regression test checks no HTTP call. Keep ad API off until Backend routes exist.
- **66D — recovery and email verification:** Backend request/consume endpoints exist and the app can request a password-reset email, but the app still lacks complete `/auth/action` deep-link reception, token verification, reset completion and resend-verification UX. Implement and test these app flows next. Real mail remains fail-closed; do not enable a provider.
- **66E — account device sessions:** ACCEPTED by App CI #394 on App main `a9e9a5a`. The account settings page lists active Sanctum sessions, supports confirmed revoke-one and revoke-all actions, maps Laravel `device_name`/`created_at`, and clears the local session when the current token or all tokens are revoked. Repository tests cover bearer auth, current-owner scoping and stale-owner rejection; widget tests cover rendering. Live phone-to-staging acceptance remains under 66G.
- **66F — sync E2E:** verify actual bookmarks/recently-watched/playlists/preferences payloads against Backend contracts without weakening local owner/journal/ACK safeguards.
- **66G — live Android E2E:** requires an approved disposable Backend staging URL and synthetic accounts. No physical-device live call can be claimed before that exists.

## 6. Boundaries

No external mail/Push/payment/hosting provider is selected or enabled. No secrets, OAuth/Firebase console changes, production accounts, production database, destructive migration, owner re-key, staging provisioning, deployment, DNS or cutover performed. The default Android emulator host `10.0.2.2` is not a physical-phone endpoint.

## 7. Change log and acceptance

- 21 Dec: app source commits `221a9a8` and `2639d79` applied.
- 21 Dec: CI #384 succeeded on the pre-fix baseline. #385, #386 and #387 were cancelled by newer main pushes (#386/#387 due docs-only commits); they are not test failures. #388 is the latest validation on docs head `feceee0`, covering app source `2639d79`. Docs pushes trigger this workflow.
- A subphase is accepted only after its own relevant CI and, where required, disposable staging/device evidence. Phase66 remains IN_PROGRESS; no production-readiness claim.


## 8. 16E / 66E acceptance — signed-in device sessions — 21 December 2026

**Accepted implementation commit:** `b738d43a2be11d8d380eb6c57abcc9a5ce3bf5c5`, with widget-test isolation and matcher corrections in `94ee9d4b8ef7a5716aa8d9f12456af4c2488a64b` and `a9e9a5ae68322ac066a6b0dae8bf2132d29d4afb`.

**App CI #394:** SUCCESS on commit `a9e9a5a`. All workflow steps passed:
- Flutter formatting and full-project analysis.
- Focused Flutter regression suite, including device repository and widget coverage.
- Android Gradle wrapper generation.
- Focused Android ABI and offline-download contract tests.
- ARM64-only production-release APK build (local development mode).
- APK size/ABI audit and artifact/diagnostic uploads.

APK artifact: `RAVEN23-apk` (Actions artifact ID `17401536307`). This is a CI build artifact, not a user acceptance or live-server result.

The widget test required three corrections: initialize mock SharedPreferences before localization, decouple the page test from the session harness by injecting repository/owner, and search the combined subtitle with `find.textContaining` because “On this device” shares the line with last-used time. CI #390–#393 failures were test harness/matcher issues; #394 is the successful complete validation.

**Accepted scope:** account device-list UI, revoke-one, revoke-all, current-session clearing, Laravel response field mapping, no-store policy, owner-scoped request metadata, and stale-owner/bearer regression tests.

**Still open:** complete recovery/verification action-link UX, real external email (disabled by design), live Google Android E2E, Firebase exchange decision, sync multi-device E2E and disposable staging/physical-phone verification. Phase66 remains IN_PROGRESS; do not call the app/backend production-ready.
