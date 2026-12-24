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
- **66D — recovery and email verification:** ACCEPTED at automated client/build level by App CI #396. The strict HTTPS action-link parser, reset-password screen, email-verification consumer and authenticated resend wrapper are implemented. External mail remains fail-closed; mailbox delivery and real link delivery/opening are not accepted.
- **66E — account device sessions:** ACCEPTED by App CI #394 on App main `a9e9a5a`. The account settings page lists active Sanctum sessions, supports confirmed revoke-one and revoke-all actions, maps Laravel `device_name`/`created_at`, and clears the local session when the current token or all tokens are revoked. Repository tests cover bearer auth, current-owner scoping and stale-owner rejection; widget tests cover rendering. Live phone-to-staging acceptance remains under 66G.
- **66F — sync contract verification:** ACCEPTED at automated client/contract level by App CI #402. Recently Watched now uses the Backend v2 device-bound snapshot/page/ACK contract; the cursor advances only after server ACK, pending uploads follow full-snapshot acknowledgement, and tombstone timestamp ties follow server precedence. Bookmark/Playlist/Wellness and owner-transfer regression suites are included in the focused CI set. No live cross-device or Backend Staging E2E is claimed.
- **66G — live Android E2E:** WAITING_EXTERNAL. Requires an approved disposable non-production Backend URL and synthetic accounts. No physical-device live call has been made.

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



## 9. 66D / 66F automated acceptance addendum — 21 December 2026

**Current app validation SHA:** `56cd9e73196258739a6b8a20d964e825e60adda1` on `main`.  
**Android CI #402:** SUCCESS — all 33 steps completed successfully. [Workflow #402](https://github.com/m5ham3ds/RAVEN23/actions/runs/50723690316)

### 66D — reset and email-verification action links

- The app's strict `https://flix.quest/auth/action` parser, reset-password flow, email-verification consumption, resend wrapper and Android App Link registration are present at app commit `b001c8094581fa254af9046f10cf140aa6bd331c`.
- Android CI #396 passed completely on that commit. This is code/build/contract acceptance only. Outbound email remains fail-closed in Backend (`RAVEN23_AUTH_MAIL_ENABLED=false`); no live delivery or delivery of links through a mailbox is accepted.

### 66F — cross-repository sync contract verification

**ACCEPTED — automated client/contract and Android build gates.** The app now uses the Backend's Recently Watched v2 contract instead of legacy v1 payloads:

- Requests are device-bound through the existing persistent `DeviceIdentity` injected into Laravel authentication.
- The client reads a stable, paginated v2 snapshot, validates snapshot ID/revision/server time across pages, and applies every page to both local stores before sending `POST /api/v1/sync/recently-watched/ack`.
- The local cursor advances only after the server confirms the exact ACK revision. A first-device/full-recovery pull is read-only; pending local rows are replayed after the snapshot has been applied and acknowledged.
- The client does not downgrade to v1 if the server reports `device_identity_required`. Unacknowledged local writes remain pending, and in-flight edits are not marked synced.
- Local conflict merging compares effective timestamps (`max(updated_at_utc, deleted_at_utc)`) and lets the server win ties, matching Laravel tombstone precedence.
- Guest-remap and legacy-owner-transfer fixtures now exercise v2 snapshot/ACK/replay semantics. Android CI explicitly includes Recently Watched, Bookmark Sync, Wellness repository/engine and owner-transfer suites.

**CI evidence on `56cd9e73196258739a6b8a20d964e825e60adda1`:**

- 76 focused Flutter test files; 571 tests passed.
- Flutter formatting and analysis succeeded.
- 25 Android JVM contract cases passed: 22 offline-download/Media3 and 3 Mihon ABI cases; zero failures, errors or skipped tests.
- Release-flavor ARM64 APK built successfully. APK audit: 45.04 MiB (47,223,129 bytes), package `com.m5ham3ds.raven23`, native ABI `arm64-v8a` only. Google OAuth signing SHA-1 matched the configured metadata.
- APK artifact ID: `17405104699`. This is a CI build artifact, not a physical-device or live-server acceptance result.

### Explicitly not accepted by 66F

- No live Android-to-Backend request, cross-device round trip, staging call or real user account was used. Those remain under 66G and require a disposable non-production Backend target plus synthetic accounts.
- The Backend `sync/preferences` route has no current Flutter consumer. No account-wide language/timezone policy was inferred; this remains a product decision.
- Bookmark, Playlist and Wellness sources were contract-reviewed; their existing tests are now in the focused CI set. This does not make all Phase16 work complete.

### Failure diagnosis and repairs before #402

- CI #400 stopped at Flutter Analyze because the new test awaited Dio's synchronous `close()`; the await expressions were removed in `ac5b64b`.
- CI #401 then exposed four fixture/assertion failures: one cursor-page test incorrectly expected empty upload arrays instead of omitted keys, and three owner-transfer tests still supplied legacy Recently Watched v1 responses without v2 ACKs.
- Those fixtures now provide device identity, read-only full snapshots, ACK responses and separate replay/upload acknowledgements; the cursor-page assertion checks that upload keys are absent. The resulting #402 run passed all steps.

**Protected-scope impact:** no player, offline/download, subtitle, source-priority, quality, Manga/Mihon, Home or navigation behavior was intentionally changed. Changes were limited to Recently Watched sync transport/repository/engine, related sync and owner-transfer tests, and the Android CI focused-test inventory.

**Disposition:** 66D and 66F are accepted at the automated client/build level. Phase66 remains `IN_PROGRESS`; 66G live staging/physical-device acceptance and external identity/mail decisions remain open. No Backend PHP, route, schema, migration, database, provider, secret, deployment or production data was changed.


## 10. Google identity-token contract audit — 22 December 2026

**App main before this correction:** `1f8b0592d479a84b56ba9340f98ae1a5e27b7026`.

- Android CI #434 completed successfully on that commit: Flutter formatting/analyze and the focused auth suite passed; Android ABI/offline-download contract tests passed; the ARM64 release APK built and passed package, ABI and signer audit.
- The actual APK signer SHA-1 was `5f5910d24c0328b2ae71ab4ec4c24340fd961610`, matching the locally maintained OAuth metadata and the Android SHA-1 previously supplied/confirmed by the owner. The workflow explicitly does **not** query Google Cloud's remote OAuth registration.
- A source audit found that `GoogleIdentityClient.authenticate()` still returned `Future<String?>`, while `SessionViewModel.signInWithGoogle()` converted null into `Result.ok(null)`. That retained a successful no-op branch even though the native Credential Manager driver is intended to return a non-empty ID token or throw.
- The client contract and auth adapter now use non-null token/session types. The session no longer interprets a missing ID token as successful cancellation; the fake identity client throws `GoogleIdentityTokenException` for a missing/empty token, and a focused regression verifies that no Laravel request or session is created.
- This is a client correctness hardening, not proof that the current physical-device OAuth failure is resolved. The consent-screen audience/test-user policy and a successful on-device Google-to-Laravel journey remain unverified under 66G.
- No Backend source, environment variable, OAuth client, Firebase provider, secret, deployment or account policy was changed.


## 11. Google Credential Manager recovery after failed attempts — 22 December 2026

A follow-up source review compared the current retry/sign-out lifecycle with Flutter issue [#190296](https://github.com/flutter/flutter/issues/190296). In that report, the first account selection succeeded but subsequent account reauthentication failed because the app did not call `GoogleSignIn.instance.signOut()` when ending the app session. The issue author verified that clearing Google's own sign-in state alongside app logout restored repeat sign-in. This is an upstream reproduction, not proof that every device has the same cause.

RAVEN23 already cleared Google state after an authenticated session logout, but left provider state untouched when:
- Credential Manager authentication threw before returning an ID token.
- Google returned an ID token but Laravel rejected it, the request failed, or local session persistence failed.
- A tracked guest chose to return to the sign-in screen (the prior early-return path).

**Correction:** added best-effort Google provider cleanup on those failure/guest-exit paths. Provider cleanup must never replace or hide the original error. A Laravel device-limit response is deliberately excluded: the ID token remains cached only while the user selects a device to replace, and the retry reuses that token without reopening Google.

Focused regressions cover native authentication failure cleanup, Laravel exchange failure cleanup, guest exit cleanup, and preservation/reuse of the ID token for the device-limit replacement flow. Phase66G still requires a physical-phone repeat-sign-in test and live backend acceptance; this correction is not marked device-verified.


### Contract migration follow-up — CI #435 — 22 December 2026

Android CI #435 correctly caught one additional test-only implementation of `GoogleIdentityClient`: `test/integration/laravel_backend_http_e2e_test.dart::_NoopGoogleIdentity` still exposed the retired nullable return type. The fixture now throws `UnsupportedError` if invoked, because this Laravel HTTP integration test does not exercise Google UI authentication; it implements the same non-null contract without pretending to return a token. The focused Android and Laravel integration workflows are rerun on the updated `main` head.


### CI #437 analyzer warning correction — 22 December 2026

Android CI #437 stopped at Flutter Analyze after the non-null Google session contract compiled. The only warning elevated to a failing analyzer exit was `invalid_null_aware_operator` in `test/data/device_limit_sign_in_test.dart:103`: the test still used `session?.user.id` even though `signInWithGoogle()` now returns `Result<AuthSession>` with a non-null session. The test now reads `session.user.id`. The formatter and OAuth metadata/signing checks had passed; Flutter tests, Android tests and APK packaging were skipped by the Analyze gate. Laravel HTTP Integration #33 passed completely on the same pre-correction head.


## 12. CI #438 acceptance and Google exception-detail repair — 23 December 2026

**Validated App head:** `f339d07e59a75579caf67d9873a5b2307345be73`.

- Android CI #438: SUCCESS. Flutter Analyze completed with exit code 0 (66 info-level lints, no warnings/errors); all 580 focused Flutter tests passed; Gradle wrapper generation passed; both selected Android contract test classes passed; ARM64 release APK built, audited and uploaded.
- Laravel HTTP Integration #34: SUCCESS (18/18 workflow steps).
- APK: application ID `com.m5ham3ds.raven23`, version `4.4.0` / versionCode `12`, target SDK `36`, ARM64 only, 47,483,349 bytes.
- Actual APK signer SHA-1: `5f5910d24c0328b2ae71ab4ec4c24340fd961610`, matching the repository's local OAuth metadata. The workflow explicitly states that remote Google Cloud OAuth registration is not checked.
- Historical provenance: commit `44f61db` introduced the current `server_client_id` and described it as the Web OAuth client ID from the current Firebase project. The repository's legacy Firebase options identify project `raven23-m5ham3ds` / sender ID `1021333219041`. This proves only what the source tree contains; it does not prove that the Google Cloud project is accessible to the owner today, that its Android OAuth client has the package/SHA-1 pair, or that its OAuth consent-screen audience/test-user configuration permits the account being tested.
- A remaining mobile diagnostic defect was found: the `GoogleSignInExceptionCode.canceled` UI branch discarded `GoogleSignInException.description`. The plugin documents that some Credential Manager configuration failures are reported as `canceled`, so dropping the description could hide the useful native detail. The UI now appends the sanitized description and a regression uses the exact `[16] Account reauth failed.` shape.
- This follow-up does not change OAuth client IDs, Firebase Auth usage, Backend validation, email/password login or account-linking policy. CI #439 must pass before this diagnostic APK is considered validated. Physical-device Google sign-in remains open under 66G.


## 13. Landing-screen Google diagnostic coverage correction — 23 December 2026

Android CI #439 completed successfully on `db99af38ebd9221a7132ed5f62ad495c1e5f2dc9` (581 focused Flutter tests, Android contract tests and ARM64 APK build/audit). The owner installed that artifact and confirmed that the initial Google sign-in still showed the localized generic message.

A route-level review identified why the prior correction was not visible: the signed-out handheld experience starts at `LandingScreen`, whose Google button has its own `_continueWithGoogle` handler. That handler still converted all non-`AuthActionException` / non-`PlatformException` errors into `google_signin_failed`. The diagnostic widget tests added before #439 exercised `LoginScreen`, not the initial landing-screen entry point.

The correction now gives the landing-screen handler explicit handling for `GoogleSignInException` and `GoogleIdentityTokenException`, reports the native code and sanitized description, and includes exception type/details for unexpected failures. A new widget regression exercises the landing-screen Google button with the Credential Manager `[16] Account reauth failed.` signature and asserts that no generic message or Laravel request is produced. The login-screen canceled-detail separator was also corrected to render as an actual newline.

**Validation state at this commit preparation:** new Android CI and ARM64 APK verification are pending. The Google-to-Laravel physical-device success criterion remains open under 66G. This is a client UI/error-reporting correction only; no Backend source, OAuth client IDs, Firebase Auth provider, secrets, account policy, or deployment were changed.


### Physical-device result after #441 — native detail ordering — 23 December 2026

The owner installed #441 and confirmed that the app now enters the explicit `GoogleSignInExceptionCode.canceled` handler. The visible Snackbar text stopped after “...canceled after”. Source review explains the omission: a generic Credential Manager explanation preceded the native `GoogleSignInException.description`, while the landing-screen Snackbar `Text` is limited to three lines.

The cancellation message is shortened and reordered so the first two lines show the cancellation status and the sanitized native description (or an explicit “No native description was supplied” marker). The landing-screen widget regression now asserts the exact visible message order and the three-line UI limit. This is a diagnostic presentation change only; the underlying Google authentication failure has not yet been identified or resolved.

Android CI and a fresh phone test on the new artifact are pending. Phase66G remains open until the Google ID token is exchanged with Laravel and an authenticated session is established.

## 14. Google pre-authentication Credential Manager reset — 23 December 2026

**App commit:** `6f073e3f57cf3168faa19b29a93f91234abbc3d8` (`fix(auth): clear stale Google credential state before sign-in`).

The owner tested two different personal Gmail accounts on the same Android phone; both returned the same native Credential Manager error, `[16] Account reauth failed`. This makes an account-specific issue less likely. The investigation continued inside the RAVEN23 Google integration; email/password authentication and the Laravel password session path were not changed.

### Code change

- Before each fresh interactive Google sign-in, RAVEN23 now calls the provider's `GoogleSignIn.instance.signOut()` as a best-effort preflight reset, then invokes `authenticate()`.
- The application preserves separate diagnostics for the pre-authentication reset and the post-failure cleanup. A cleanup exception does not replace the original authentication error and exception payloads are not exposed/logged.
- The device-limit replacement flow is intentionally exempt from a second reset: it reuses the already acquired ID token and does not reopen the Google account chooser.
- Regression tests verify the order `signOut → authenticate → signOut` on failed authentication, successful token exchange, no Laravel request before Google returns a non-empty ID token, and cached-token preservation for device replacement.

This is a defensive recovery step informed by the matching upstream Credential Manager repeat-sign-in report [flutter/flutter#190296](https://github.com/flutter/flutter/issues/190296). It is **not** claimed as the proven root cause or as a device-verified fix until the owner repeats Google sign-in on the new APK.

### Validation

- Android CI #446, run `51245393124`, attempt 1 stopped before Android JVM tests because Maven Central returned HTTP `429 Too Many Requests` while Gradle downloaded Robolectric's `nativeruntime-dist-compat:1.0.16`. No source/test assertion failed in that attempt.
- The failed Android job was rerun without changing source. Attempt 2 completed successfully: Flutter Analyze, all 584 focused Flutter tests, Android JVM contract tests (25 total: 3 Mihon ABI and 22 Media3/offline-download), Release APK build, APK audit, and artifact uploads all passed. The retry reported zero failed steps.
- Laravel HTTP Integration #42, run `51245393052`, also passed against the app commit; the temporary PostgreSQL migration and Flutter-to-Laravel HTTP contract completed successfully.
- Release APK: `com.m5ham3ds.raven23`, version `4.4.0` / versionCode `12`, target SDK `36`, ARM64 only, `47,485,713` bytes (45.29 MiB).
- Actual APK SHA-1: `5f5910d24c0328b2ae71ab4ec4c24340fd961610`; matched the repository's local OAuth metadata. CI does not independently query the remote Google Cloud OAuth client registration.
- APK artifact ID: `17626239095`; build report artifact ID: `17625884710`.

### Acceptance boundary

**Phase66 remains `IN_PROGRESS`; 66G remains open.** Automated source/build gates and the Laravel HTTP contract passed, but the required physical-device acceptance has not yet passed. Install the APK from this build, test Google sign-in, verify that an authenticated Laravel session is created, and correlate a successful `POST /api/v1/auth/google`. If the native `[16]` error persists, capture the new two-stage cleanup diagnostic and continue the investigation in the app's Android Credential Manager integration. Do not weaken Laravel ID-token signature/audience verification, switch the Web `serverClientId` to an Android client ID, or enable Firebase Auth for this independent Google-to-Laravel flow. Phase67 must not be opened until this acceptance criterion is met.



## 15. Google OAuth SHA-1 evidence reconciliation and Phase66 gate — 24 December 2026

- Rechecked Android CI run `51360891899` on app commit `a2d90f0257645a43e4f4a458640f7a3b63ae3865`, job `158680567393`. The `keytool` output for the CI signing key and the `apksigner` output for the resulting APK are both `5f5910d24c0328b2ae71ab4ec4c24340fd961610` (colon form: `5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10`). This matches the owner's SHA-1. The earlier `AB:1E:C4` value in the OAuth diagnostic report was a documentation error and is superseded by the dated evidence correction in that report.
- The app metadata file `android/google-oauth-clients.json` confirms package `com.m5ham3ds.raven23`, the same verified SHA-1, and Web client `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`. The Gradle application ID and Dart `serverClientId` consistency checks are part of the passing Android workflow.
- Backend `config/services.php` uses that same Web client ID, and `GoogleIdTokenVerifier` continues to verify the ID token using the configured audience as well as Google's token validation. No change to the verifier or audience is warranted.
- Validation runs checked during this reconciliation: Android APK build `51360891899` — SUCCESS; app-to-Laravel HTTP Integration `51360891883` — SUCCESS; Backend Pint `50923217493`, Authentication `50923217500`, Security `50923217517`, and Docker `50923217464` — all SUCCESS on Backend code commit `7115168af60f691394c7c4b119d200eb1debc256`.
- The Android OAuth Client ID and Web OAuth Client ID remain the owner-confirmed values in the OAuth diagnostic record. The Google Console package-name edit to `com.m5ham3ds.raven23` has not yet been confirmed as saved; it remains an owner-side external action.
- **Disposition:** automated source, signer, APK, Laravel HTTP contract, and Backend CI gates pass. Physical-device Google authentication remains OPEN because the latest reported native error is `[16] Account reauth failed`; a non-empty Google ID token, `POST /api/v1/auth/google`, and Laravel session are not yet evidenced. Phase66 remains **IN_PROGRESS**, Phase66G remains **OPEN**, and Phase67 must not be opened until that acceptance gate passes. Do not weaken token signature/audience verification or enable Firebase Auth as a substitute.
- No application or Backend runtime code, OAuth client record, production data, secret, external provider, or deployment setting was changed in this reconciliation.


## 16. Owner confirmation — Android OAuth Console package correction saved — 24 December 2026

- The owner confirms that the Android OAuth Client's Google Auth Platform package name has been saved as `com.m5ham3ds.raven23`. This supersedes the prior owner-action-pending note.
- The Android OAuth Client ID remains `1021333219041-u4n31iqa28upngeffq8goc8r12p6i9rd.apps.googleusercontent.com`. The CI signing key and actual APK signer both match the owner-confirmed SHA-1 `5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10` (run `51360891899`, job `158680567393`).
- The Web `serverClientId` remains `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`, matching Backend `GOOGLE_CLIENT_ID` and the Laravel verifier audience. No source-side OAuth configuration change is indicated.
- **Acceptance boundary unchanged:** Phase66G remains OPEN. The latest reported physical-device attempt returned Credential Manager `[16] Account reauth failed`; no successful Google ID token, `POST /api/v1/auth/google`, or Laravel session is recorded. The owner-side Console package correction is complete, but it is not a substitute for the phone-to-Laravel E2E. Keep Phase66 IN_PROGRESS and do not open Phase67 until a valid session is observed.
- No app runtime code, Web client audience, Google client secret, Firebase Auth configuration, Backend verifier, production resource, or deployment setting was changed.


## 17. Owner-confirmed Google login and same-Gmail account linking — 24 December 2026

- The owner confirms that Google login now succeeds on the physical Android device for a Google-created account. Attempting Google sign-in for an account previously registered with email/password using that same Gmail reached Laravel and returned HTTP 409 `email_password_account_exists`; this is a Backend account-linking policy response, not an OAuth/Credential Manager failure.
- Owner direction D-063 in Backend authorizes attaching the Google identity to the existing RAVEN23 password account when the token is fully validated, `email_verified=true`, the normalized email exactly matches, and Google is authoritative for it (Gmail or verified Workspace with signed `hd`). The Backend keeps Google `sub` as the stable identity key.
- Backend preserves the existing password hash, original `provider=email`, name/email/username/profile and admin verification; the resulting Google and password logins must return the same user ID. External third-party email without Workspace `hd` remains fail-closed.
- App runtime does not need email-based matching or another provider SDK: it already sends the Google ID token to `POST /api/v1/auth/google` and consumes the Laravel Sanctum session. The policy and account-row update belong in Backend only; Firebase Auth and legacy Firebase exchange remain separate.
- Backend implementation: `d47d802dc98c4fdcc8133462b1a43babb01961a2`; PostgreSQL coverage/workflow filter: `e6cee228391eeda1c15513e01d038d4e5a4b31d8`. CI and owner phone re-test are pending before marking the dual-login journey accepted.
- No Flutter runtime/API DTO/OAuth client settings or protected media/player/download behavior changed.



## 18. Owner confirmation — Google/password account linking works; account-action regression follow-up — 24 December 2026

### Google/password account journey acceptance

- After the owner-authorized Render deploy `dep-dcmlmep42hec73f11m7g` of Backend `cb916bffc16e830eb2f4ab279ed9c3c6f0b98ef8`, the owner confirmed that Google sign-in and email/password sign-in using the same Gmail now open the same existing account on the physical phone.
- This supersedes the earlier pending same-Gmail phone re-test note in section 17. No email-based matching was added to Flutter; the account-link decision and identity checks remain Backend-owned.

### Follow-up: password recovery, password change and email change

- Owner reports that Forgot Password, Change Password and Change Email are not working. Source review compared the Flutter request DTOs with Laravel routes and handlers.
- App main commit `c5563113024c329179b86992f13bd4496d370c5e` changes only `test/presentation/auth_screens_test.dart`: it adds a widget regression that simulates Backend HTTP 503 during email change and confirms the current local session email is not changed. No Flutter runtime source changed.
- Backend account-action source commit `071a68a70bd8ccd7b98c79ba79fa489ace88c84d` adds a server lifecycle test for password change and hardens email change so it returns 503 without mutating the account when verification mail is disabled or cannot be queued.
- Backend CI on the implementation SHA: Authentication #51640721050, Pint #51640721108, Security #51640721048 and Docker #51640721085 all SUCCESS. Auth lifecycle: SQLite 33 passed / 306 assertions; PostgreSQL 5 passed / 140 assertions.
- App CI on the test-only SHA: Laravel HTTP Integration #51641064307 and Android Build #51641064193 both SUCCESS. Android validation: 77 focused Flutter test files / 585 tests passed; 27 Android ABI/offline tests passed; ARM64 APK build/audit passed. APK artifact ID `17790904156` is a CI artifact only; no runtime APK update is needed for this test-only change.

### Production boundary and remaining action

- Render still serves Backend `cb916bf` (deploy `dep-dcmlmep42hec73f11m7g`); `071a68a` is not deployed.
- Read-only Render metadata shows no mail transport/action URL variables and no Backend-specific background worker or cron job. Default mail remains disabled/fail-closed. Therefore password-reset and email-verification messages cannot be delivered yet.
- The Backend source patch prevents silent email replacement before verification can be queued, but that guard is not live until a separately approved deploy.
- The change-password handler is now covered by a direct Backend test: correct current password changes the hash and revokes all sessions; invalid current password leaves the account unchanged. The owner’s precise phone error for this feature was not captured in this task, so physical-device password-change acceptance remains open.
- Mail provider selection, sender/domain verification, action URL, queue worker and periodic outbox relay remain WAITING_EXTERNAL under D-050/D-051. No provider, environment value, service, secret or deployment was configured here.

No other app runtime, OAuth/Firebase, player, offline/download, subtitle, Manga, Home or navigation behavior was changed.
