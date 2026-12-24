# Google Android OAuth diagnostic — 22 December 2026

**Disposition:** Application and backend source agree on the Web OAuth client ID. The owner has now confirmed the Android package/SHA-1 pair and Web client ID shown in Google Cloud Console. The exact GitHub-built APK signer matches the owner-confirmed Android SHA-1. Nevertheless, the physical-device attempt still fails with `com.google.android.gms.common.api.ApiException: 10`, before Laravel receives `POST /api/v1/auth/google`. The investigation therefore moves from basic ID comparison to the Android sign-in SDK/runtime path.

## Verified application source

- RAVEN23 `main` inspected at `85bf7e41b9a62111e35e8d7d89b6721734f285a7`.
- Android Gradle application ID: `com.m5ham3ds.raven23`.
- `lib/data/sources/google_identity_client.dart` uses `GoogleSignIn(serverClientId: ...)` and sends the returned ID token (not an access token) through `AuthRepository.signInWithGoogle()`.
- App Web/server client ID: `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`.
- Backend `config/services.php` uses the same Web client ID as its fallback verifier audience.
- `android/google-oauth-clients.json` locally records the correct application ID and this Web client ID. Its fingerprint allowlist includes the CI signer.
- This is intentionally Firebase-independent. The app's normal runtime keeps Firebase disabled by default; the direct Google → Laravel flow does not require enabling the Firebase Authentication Google provider.

## Exact installed-artifact signer evidence

Android CI #419: https://github.com/m5ham3ds/RAVEN23/actions/runs/50840349332

The job built and uploaded `RAVEN23-apk.apk` successfully. It independently extracted the signer from the actual APK with `apksigner verify --print-certs`:

- APK package: `com.m5ham3ds.raven23`.
- Actual APK SHA-1: `5f5910d24c0328b2ae71ab4ec4c24340fd961610`.
- The value matches the repository's local metadata allowlist.
- The workflow explicitly prints: `Remote Google Cloud OAuth client registration: not checked by this workflow`.

If the APK on the physical device came from a different build or a locally signed release, its installed package signer may differ. The fingerprint above is exact for GitHub artifact #419.

## Runtime evidence

- Render service is still `live` on deploy `dep-dckr1hi9lscs73a64tn0`.
- Request-log search for `/api/v1/auth/google` from 2026-12-21 23:11:19 UTC through 2026-12-22 00:37 UTC returned no matching requests.
- Therefore the recent failure did not reach Laravel's Google ID-token verifier. It is upstream in Android/Google Sign-In configuration or the native sign-in exchange.
- Backend main at audit time: `9c1cec8af72e4af717d742fdeea7bedc3a2797fd`; Docker #904, Security #650, Authentication #526 and Pint #648 all succeeded.
- No backend code change or new deployment was needed for this diagnosis. Email/password login remains untouched.

## Google Cloud Console values — owner-verified 22 December 2026

The owner opened the two Android clients and the Web client in the Google Cloud project associated with Firebase project `raven23-m5ham3ds` (project number `1021333219041`) and supplied these values:

- Android Client 1 package: `com.m5ham3ds.raven23`.
- Android Client 1 SHA-1: `5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10`.
- Android Client 2 uses the same package and a different SHA-1: `4B:8E:3E:CF:F5:73:93:A3:96:E1:4F:D8:42:D1:A4:E2:93:A6:87:D0`.
- Web client ID: `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`.

The Android Client 1 package/SHA-1 pair matches the signer extracted from GitHub APK #419. The Web client ID also matches both Flutter's configured `serverClientId` and Laravel's fallback verifier audience. The second Android client is retained; it is not deleted because it may represent another legitimate build signer.

The owner retried Google Sign-In after checking these values and confirmed that the same `ApiException: 10` still occurs. No OAuth client was deleted or edited during this investigation. The OAuth consent-screen audience/test-user settings have not yet been independently confirmed; they remain a separate external check only if the new Android flow reports a relevant configuration error.

Do not replace the Web client ID with the Android client ID. Do not put client secrets in Flutter or GitHub. Do not enable Firebase Authentication merely to repair this independent Google Sign-In flow.

## Acceptance test

After the Credential Manager migration passes CI, install the new ARM64 APK artifact produced from the latest `main` commit:

1. Install that newly built APK (not an earlier artifact).
2. Tap Continue with Google and complete the Google account chooser.
3. Confirm that the app returns to RAVEN23 with a Laravel session.
4. Confirm a new `POST /api/v1/auth/google` request appears in Render logs.

If Google returns a token but Laravel rejects it, inspect the response and effective `GOOGLE_CLIENT_ID` next; do not weaken ID-token signature or audience validation.

## Current status

- Flutter ↔ Backend Web client ID agreement: VERIFIED in source.
- Local package/SHA allowlist: VERIFIED.
- GitHub APK #419 actual signer: VERIFIED and matches the owner-confirmed Android Client 1 SHA-1.
- Google Cloud Android Client 1 package/SHA-1 and Web client ID: OWNER-VERIFIED from Console values supplied on 22 December.
- Old native Google Sign-In 6.x path: REPLACED on `main` by the 7.1.1 Credential Manager-based API; CI validation pending.
- Successful Google sign-in on a physical Android device using the new APK: PENDING.


## Android sign-in SDK remediation — 22 December 2026

The inspected build resolved `google_sign_in 6.3.0` with `google_sign_in_android 6.2.1`. The latter uses the legacy Google Sign-In Android SDK. Flutter's official migration guide states that the 6.x API was designed around the legacy SDK, which has been deprecated on Android and replaced by the Credential Manager-based implementation in 7.x.

A focused remediation has now been applied on `main`:

- Upgrade `google_sign_in` to 7.1.1, compatible with the repository's Flutter 3.35.7 / Dart 3.9 toolchain.
- Use the singleton `GoogleSignIn.instance` and await `initialize(serverClientId: ...)` exactly once before authentication.
- Use the new `authenticate()` flow and read only `account.authentication.idToken`.
- Preserve the current public Web client ID and the Laravel `auth/google` contract.
- Map ordinary account-picker cancellation separately, and expose non-cancellation `GoogleSignInException.code` / description in the login UI for diagnostic value.
- Add focused tests for the exact Web client ID, ID-token-only return path, cancellation and sign-out delegation.

This does not enable Firebase Authentication, re-add `google-services.json`, or change the backend. CI must prove dependency resolution, analysis, focused tests and APK build before the new artifact is sent for owner testing.


## Physical-device feedback and silent-cancellation repair — 22 December 2026

The owner installed the new ARM64 APK and confirmed that the installed signer matches the expected certificate. Email/password registration and login continue to work. Google now opens the Android account chooser, but after an account is selected the app returns to the login form without an authenticated session. The same behavior occurred with both an address already registered through email/password and an address not previously registered.

### Source-level diagnosis

The previous app code treated both `GoogleSignInExceptionCode.canceled` and `interrupted` as an ordinary user cancellation and returned `null`. `SessionViewModel.signInWithGoogle()` treats a null token as a successful no-op, so the login screen resets its loading state without showing an error or calling Laravel. This exactly explains the observed silent return; the actual native exception from the device was not captured by the previous build, so its code is not claimed as confirmed.

The Flutter Android plugin README documents that Credential Manager may return `canceled` after account selection when the Android OAuth configuration is wrong; it specifically lists package name, signing SHA-1 and `serverClientId` as common sources. It also states that the plugin cannot distinguish this configuration failure from the user canceling. The existing package/SHA-1 pair and Web client ID are already owner-verified and match the GitHub APK signer, so the OAuth consent-screen audience and test-user status remain a separate unverified setting.

### Applied client repair

- Do not swallow Google Sign-In `canceled` or `interrupted` exceptions in the native driver.
- Surface the error code and description in the login UI. When the code is `canceled`, explain why selecting an account can still end in a configuration cancellation.
- Treat a selected account with a null/empty ID token as an explicit `GoogleIdentityTokenException`, not as user cancellation.
- Make the driver token contract non-nullable after successful authentication.
- Add regression tests for cancellation propagation, missing-token rejection, empty-token rejection and the exact configured Web client ID.

### Account matching is a separate policy

The current Backend `AuthController::google()` looks up by Google subject and verified email, but deliberately returns HTTP 409 `email_password_account_exists` when that email already belongs to a password account without a Google identity. It does not automatically attach Google to that password account. A Google address not already present is allowed to create a new Backend account once a valid ID token reaches Laravel. This behavior is independent of the silent chooser return; no Backend code or deployment was changed in this repair. An explicit, user-authorized account-linking flow remains a separate product/security change.

### Validation status

- App CI #428: SUCCESS on 22 December 2026; Flutter formatting/analyze/focused tests, Android ABI/offline contract tests, production ARM64 APK build and artifact upload all passed.
- Backend Laravel HTTP Integration #24: SUCCESS; no Backend source change was needed for this client-side diagnostic repair.
- Physical-device Google login with the corrected exception handling: PENDING a new APK installation. Phase66G remains IN_PROGRESS.
- Firebase Auth remains disabled for this Google → Laravel sign-in path; no `google-services.json`, Firebase provider or secret was added.


## Generic Google failure and missing Laravel request — 22 December 2026

The owner reports that the updated APK now displays the localized generic message `Google sign-in failed. Please try again.` after selecting an account. In the app source, this exact text is the fallback in the final catch-all handler; it does not identify the thrown exception.

### Server-side correlation

Render request logs for the Backend service `srv-dbus821srm7s73fr32ig` were checked from 22 December 2026 01:00 UTC through 04:30 UTC (03:00–06:30 Africa/Khartoum). No request matching `/api/v1/auth/google` was present. Other app requests were visible in the same log window, so the API service was emitting access logs. This indicates that the observed Google attempt did not reach the Laravel Google exchange endpoint in that window; it does not identify the exact local exception.

### Diagnostic correction

- Replace the final generic catch-only message with the exact flow stage, exception runtime type and a bounded/sanitized exception message.
- Emit a local developer log with the exception type and stack trace only. Do not log the exception payload or token-bearing request data.
- Redact Bearer values, JWT-shaped values and explicit `id_token` / `access_token` assignments from the user-visible detail.
- Add a widget regression that simulates an unexpected Google identity failure and asserts that stage, exception class and safe detail are visible while no Laravel request is sent.

### Validation

- Prior app CI #429: SUCCESS on `5644379a9b9cca06b01e781ce2a0b2461b1e2072`; ARM64 APK artifact was built and uploaded.
- Prior Laravel HTTP Integration #25: SUCCESS on the same app commit.
- This change only improves client-side diagnostics and regression coverage; it does not change OAuth client IDs, Firebase settings, Backend code or account-linking policy.
- The precise exception behind the owner's generic error remains unconfirmed until the diagnostic APK is exercised on the physical phone.


### Follow-up — unexpected-error dialog lifecycle test

Android CI #433 reached the focused Flutter test suite. The new unexpected-error widget test exposed a test-lifecycle issue: the catch-all handler awaited the error dialog Future, keeping the Google button in its busy state while the test called `pumpAndSettle`. The production handlers for the typed Google and Platform exceptions already show the dialog without awaiting its dismissal. The catch-all handler now follows the same pattern so the loading state resets as soon as the dialog is presented. This is a UI lifecycle correction; the exception diagnostic content is unchanged.

- The #433 Flutter test suite reported 575 passing and one failure: `unexpected Google authentication failures show stage and exception details`, caused by the test waiting for an indeterminate loading animation behind an open dialog.
- Flutter analysis and formatting both passed.
- The Laravel HTTP integration #29 passed.
- CI #433 did not proceed to Android wrapper/tests/APK because its Flutter test prerequisite failed.
- The next full run will validate the corrected dialog lifecycle and both new Google diagnostic widget tests.


## Non-null identity contract follow-up — 22 December 2026

### CI #434 artifact evidence

- Android CI #434 completed all workflow steps successfully on App main `1f8b0592d479a84b56ba9340f98ae1a5e27b7026`.
- It built and uploaded ARM64 APK artifact ID `17512555130`.
- The workflow extracted the actual APK signer SHA-1 as `5f5910d24c0328b2ae71ab4ec4c24340fd961610` and confirmed it matches `android/google-oauth-clients.json`.
- The workflow's own output says remote Google Cloud OAuth registration was not checked. A local match is not evidence that Google accepts the OAuth request.

### Remaining source-level no-op path

The mobile login screen already displays native Google and unexpected exception details, but the lower-level interface still allowed `authenticate()` to return null. `SessionViewModel.signInWithGoogle()` then returned `Result.ok(null)`, which represented a successful result without an authenticated session. This was an invalid and misleading contract for the Android Credential Manager path.

The correction makes the contract non-nullable end-to-end:

- `GoogleIdentityClient.authenticate()` returns a non-empty ID token or throws.
- `SessionViewModel.signInWithGoogle()` returns `Result<AuthSession>`; it no longer returns `Result.ok(null)`.
- `Raven23AuthService.signInWithGoogle()` exposes a non-null authenticated session on success.
- The test fake rejects a missing/empty ID token, and a session regression verifies that this failure is thrown, no request is sent to Laravel, and no token is persisted.

### Live diagnostic boundary

A Render request-log query for 22 December from 04:30 UTC through 16:00 UTC returned no request records at all, including unrelated paths. Therefore that empty result cannot be used to conclude that a Google attempt did or did not reach Laravel. Correlation must be repeated in a window where normal app requests are also visible.

The exact on-device exception from the latest APK still has not been captured in this audit. Owner-confirmed package/SHA-1/Web-client values remain consistent, while OAuth consent-screen audience and test-user settings have not been independently verified. Do not weaken Laravel ID-token signature/audience validation, switch to an Android client ID as `serverClientId`, enable Firebase Auth for this separate Laravel flow, or change account-linking policy as a speculative fix.

**Status:** source contract correction committed pending fresh CI; physical-device Google sign-in and the first successful `POST /api/v1/auth/google` remain acceptance criteria for Phase66G.


## Credential Manager repeat-sign-in cleanup — 22 December 2026

A relevant upstream Flutter report, [flutter/flutter#190296](https://github.com/flutter/flutter/issues/190296), documented a first Google account selection succeeding while later selections failed in the Credential Manager `AccountReauth` path. The reporter isolated the cause to their app not calling `GoogleSignIn.instance.signOut()` when the app session ended; adding the provider sign-out fixed repeat authentication on the same device. The report's resolution is specific to that app and is treated here as a diagnostic lead, not a universal platform rule.

RAVEN23 did call Google sign-out after ordinary authenticated logout, but the source audit found incomplete cleanup after failed provider authentication, failed Laravel token exchange/session save, and tracked-guest exit. These paths now clear Credential Manager state best-effort while preserving the original failure. A device-limit rejection is intentionally exempt: the ID token is retained for the explicit replace-device retry and is not discarded prematurely.

New focused tests assert provider cleanup after Google authentication failure and Laravel 401, cleanup when leaving a tracked guest, and no cleanup plus token reuse for device-limit replacement. Physical-device verification remains pending.


### Interface implementer cleanup — 22 December 2026

The first full CI attempt after making `GoogleIdentityClient.authenticate()` non-nullable identified one remaining test-only override in `test/integration/laravel_backend_http_e2e_test.dart`. Its `_NoopGoogleIdentity` fixture returned null. The fixture now throws an explicit `UnsupportedError` if accidentally used; the Laravel HTTP test does not call Google authentication. This was a compile/analyze contract mismatch, not a runtime OAuth failure. Fresh CI is required on the corrected head.


### CI #437 analyzer result and repair — 22 December 2026

Android CI #437 progressed through dependency resolution and Dart formatting, then Flutter Analyze failed on one warning: `test/data/device_limit_sign_in_test.dart:103` used the null-aware operator on the successful Google session value. The API is now correctly non-nullable, so the test assertion was corrected from `session?.user.id` to `session.user.id`. The analyzer output contained numerous pre-existing infos, but only this warning caused the non-zero Analyze exit. No APK was built in #437. Laravel HTTP Integration #33 succeeded on the same head. A fresh Android build/test workflow is required after this test-only repair.


## CI #438 review and canceled-error detail follow-up — 23 December 2026

Android CI #438 and Laravel Integration #34 both succeeded on `f339d07`:

- 580 focused Flutter tests passed.
- Flutter Analyze exited 0; 66 info-level lints remained, with no warning/error.
- Gradle wrapper and focused Android contract suites passed.
- Release APK package/version: `com.m5ham3ds.raven23`, `4.4.0` / code `12`; target SDK 36; ARM64 only; 47,483,349 bytes.
- APK signer SHA-1: `5f5910d24c0328b2ae71ab4ec4c24340fd961610` (matched local metadata).
- CI does not query Google Cloud; remote Android/Web OAuth client registration and consent-screen audience/test users remain unverified.

The current static Web client ID was introduced in commit `44f61db`, whose source comment says it came from the then-current Firebase project. Legacy app options in source identify `raven23-m5ham3ds` / sender ID `1021333219041`. Neither this source provenance nor local SHA-1 matching establishes present-day Google Cloud ownership or registration.

The mobile UI also discarded `GoogleSignInException.description` for the `canceled` code. Because Android Credential Manager can report some OAuth configuration errors as `canceled`, this could suppress a native detail such as `[16] Account reauth failed.` The canceled branch now appends the sanitized description, and an auth-screen regression covers that exact native-error shape. The correction is pending CI #439 and physical-device verification.


## Landing-screen diagnostic gap found after CI #439 — 23 December 2026

The owner installed Android CI #439 and reconfirmed the initial Google button still displayed the generic localized text. Review of the actual handheld navigation path found that the signed-out shell opens `LandingScreen` first. Its separate `_continueWithGoogle` method still had a final `catch (_)` that always called `tr('google_signin_failed')`. The prior #439 UI regression covered `LaravelLoginScreen` only, so it did not cover the button used from the initial landing screen.

This explains the unchanged message without assuming that the APK was stale: #439 contained the intended login-screen code, but the user exercised another entry point. The landing-screen handler is being aligned with the login screen to expose `GoogleSignInException.code` and the sanitized native description, handle a missing ID token explicitly, and show bounded/redacted details for other unexpected failures. A new widget regression uses `GoogleSignInExceptionCode.canceled` with the `[16] Account reauth failed.` description while pressing the Google button on `LandingScreen`; it asserts that the generic translation is not shown and no Laravel exchange request occurs.

The Google Cloud screenshot review has separately confirmed `External` / `Testing` and that the same test account is being used. These facts do not identify the native exception and do not prove that consent-screen configuration is the cause. No Backend or Firebase Authentication changes are included. CI and a fresh physical-device retest are still required before claiming that this correction captures the real native error or resolves Google login.


## Native Google detail was hidden below the Snackbar line limit — 23 December 2026

After installing CI #441, the owner reported the new cancellation message but only its opening portion. The phone UI displays the landing-screen Snackbar text with `maxLines: 3`; the handler had put a two-sentence Credential Manager explanation before the native exception description, so the most useful part could fall beyond the visible limit.

The cancellation message now puts `Google detail: ...` immediately after the short status line. The focused widget regression checks the exact Snackbar text ordering, including the `[16] Account reauth failed.` shape and the configured three-line limit. No OAuth setting, app identity, Firebase Auth provider, Laravel code or Backend deployment was changed.

This patch improves diagnostic visibility only. It does not assert that `[16]` is the definitive live-phone error until the owner can read the native detail from the new artifact, and Google-to-Laravel sign-in remains unaccepted pending a successful physical-device session.

## Pre-authentication Credential Manager reset — 23 December 2026

### Device evidence

The owner retried with two distinct personal Gmail accounts on the same phone. Both returned the same native detail, `[16] Account reauth failed`; the app continued to report the provider's post-failure `signOut()` as successful. This shifts attention away from a single-account issue and toward shared application/provider state in RAVEN23. It does not by itself prove the underlying SDK root cause.

### RAVEN23 correction on main

Commit `6f073e3f57cf3168faa19b29a93f91234abbc3d8` adds a best-effort Google provider `signOut()` **before each fresh interactive authentication attempt**, followed by the existing `authenticate()` call. A separate diagnostic records the pre-authentication reset and post-failure reset. A cleanup failure remains secondary and does not mask the native exception. The device-limit replacement retry continues to reuse its cached ID token without another reset or account-picker launch.

The test harness now records provider call order; focused tests cover preflight reset, failure cleanup, Laravel exchange, no request without an ID token, and device-limit token reuse. This is based on the matching upstream repeat-sign-in incident [flutter/flutter#190296](https://github.com/flutter/flutter/issues/190296), but remains a diagnostic mitigation until confirmed on the owner's phone.

### CI results for commit 6f073e3

- Android CI run `51245393124`, attempt 1, hit Maven Central HTTP `429 Too Many Requests` downloading Robolectric's `nativeruntime-dist-compat:1.0.16`; Gradle did not reach execution of the Android JVM contract tests.
- The failed Android job was rerun without a source change. Attempt 2 succeeded end-to-end: Flutter Analyze; 584 focused Flutter tests; 25 Android JVM contract tests (3 Mihon ABI + 22 download/Media3); Release ARM64 APK; ABI/package audit; and artifact upload. Zero CI steps failed in the successful attempt.
- Laravel HTTP Integration #42 (run `51245393052`) succeeded, including temporary PostgreSQL setup/migrations and the Flutter-to-Laravel HTTP contract.
- APK package/version: `com.m5ham3ds.raven23`, `4.4.0+12`, target SDK `36`, ARM64 only, 47,485,713 bytes (45.29 MiB).
- Actual APK signer SHA-1 `5f5910d24c0328b2ae71ab4ec4c24340fd961610` matched local metadata. Remote Google Cloud OAuth registration was not inspected by CI.
- APK artifact ID `17626239095`; build-report artifact ID `17625884710`.

**Still pending:** physical-device sign-in using this exact APK and confirmation of a Laravel-authenticated session plus `POST /api/v1/auth/google`. Email/password success and CI success do not satisfy that Google acceptance test. Preserve strict backend token verification; do not substitute the Android OAuth client ID for the Web server client ID or turn on Firebase Auth for this flow.



---

## Authoritative owner-transcribed Google Auth Platform snapshot — 24 December 2026

**Purpose and precedence:** This section records the owner's latest text transcription of Google Auth Platform. It supersedes any earlier statement in this report that the remote Android OAuth client's package/SHA-1 pair was confirmed to match the current RAVEN23 application and CI signer. The console transcription contains material mismatches; do not silently normalize them.

### 1. Branding page — transcribed values

- App name: `RAVEN23`.
- User support email: `msalah564s@gmail.com`.
- Authorized domain shown: `raven23-m5ham3ds.firebaseapp.com`.
- Developer contact email: `msalah564s@gmail.com`.
- The supplied transcription does not show configured homepage, privacy-policy URL or terms-of-service URL values. Do not infer that they are configured.
- This is consent-screen branding/domain information. It does not establish that Android package/SHA-1 registration is correct.

### 2. Android OAuth client — transcribed values

- Client ID: `1021333219041-u4n31iqa28upngeffq8goc8r12p6i9rd.apps.googleusercontent.com`.
- Client type: Android.
- Console name: `Android client for com.m5ham3d.raven23 (auto created by Google Service)`.
- Package name shown: `com.m5ham3d.raven23`.
- SHA-1 as transcribed by the owner: `5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10`.
- Console note says changes may take 5 minutes to a few hours.

**Mismatch requiring verification:** RAVEN23's Gradle/application package and CI-built APK package are `com.m5ham3ds.raven23` (with an additional `s` after `m5ham3d`), not the package string transcribed from this Android OAuth client. Also, the CI signer SHA-1 recorded in the build evidence is `5F:59:10:D2:4C:03:28:B2:AE:71:AB:1E:C4:C2:43:40:FD:96:16:10`; the transcription above says `AB:4E:C4`, not `AB:1E:C4`. These are not exact matches. The console client therefore must **not** be described as matching the current APK until the owner rechecks/corrects the exact console fields. No OAuth client was edited or deleted by this report update.

### 3. Web OAuth client — transcribed values

- Client ID as transcribed: `102133219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`.
- Client type: Web application.
- Console name: `Web client (auto created by Google Service)`.
- Authorized JavaScript origins transcribed:
  - `http://localhost`
  - `http://localhost:5000`
  - `https://raven23-m5ham3ds.firebaseapp.com` (the supplied text had URL punctuation/formatting corruption; this normalized form is an interpretation, not independently verified).
- Authorized redirect URI transcribed:
  - `https://raven23-m5ham3ds.firebaseapp.com/__/auth/handler` (normalized from the supplied text; exact console spelling should be checked if used).
- The Web client ID expected by current RAVEN23 source and Backend configuration is `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`.

**Mismatch requiring verification:** The transcribed Web client ID appears to omit/reorder digits in its project-number prefix. Do not assume it is the same client as the source-configured Web client. Compare the complete ID character-by-character in the Console. Do not change Flutter's `serverClientId` or Laravel's verifier audience based only on this transcription.

### 4. Source/build baseline (separate from console transcription)

- App repository: `m5ham3ds/RAVEN23`, branch `main`.
- Application package: `com.m5ham3ds.raven23`.
- CI artifact signer SHA-1: `5F:59:10:D2:4C:03:28:B2:AE:71:AB:1E:C4:C2:43:40:FD:96:16:10`.
- Web/server client ID configured in app source and expected by Backend: `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`.
- Flow remains Google Android identity → ID token → Laravel `POST /api/v1/auth/google`; Firebase Authentication is not enabled as a substitute.
- CI can verify the APK package and signing certificate and source consistency; it cannot verify the live Google Cloud Console client records.

### 5. Immutable evidence and change-control rule

Treat this dated snapshot as a fixed evidence record, not as permission to edit Google Cloud configuration. Preserve the exact values as transcribed, including apparent errors, so the audit trail remains faithful. Do not overwrite or silently “correct” this snapshot. Any later verified correction must be added as a separately dated addendum with the exact source of verification. Do not modify/delete OAuth clients, alter app identifiers, change the Web client audience, or change Laravel token verification without explicit owner authorization and a documented reason.

### 6. Current diagnostic conclusion

The latest transcription does **not** establish that the Android client is registered for the exact RAVEN23 package and CI signer, nor that the displayed Web client ID is the exact Web client ID configured by the app and Backend. These are now concrete configuration discrepancies to resolve before further speculative code changes. The Branding domain entry alone cannot resolve either discrepancy. Physical-device Google sign-in remains unaccepted until a valid ID token is obtained, Laravel receives `POST /api/v1/auth/google`, and a Laravel session is established.



---

## Owner clarification — corrected OAuth client IDs and intended Android package correction — 24 December 2026

This addendum records the owner's latest clarification. It does not alter the earlier dated transcription; the earlier values remain preserved as historical evidence.

### Values now explicitly confirmed by the owner

- Android OAuth Client ID: `1021333219041-u4n31iqa28upngeffq8goc8r12p6i9rd.apps.googleusercontent.com`.
- Web OAuth Client ID (the `Web client (auto created by Google Service)`): `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`.
- Android SHA-1 supplied again by the owner: `5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10`.

### Package name correction planned by the owner

The owner intends to change the Android OAuth client's package name in Google Auth Platform to the exact RAVEN23 application ID:

`com.m5ham3ds.raven23`

This is a planned owner-side Console edit. It has not been independently observed or verified as saved yet. Until the owner confirms the edit has been saved, report the Console package correction as **PENDING**, not complete.

### Web client ID comparison

The clarified Web client ID exactly matches the Web/server client ID configured in RAVEN23 source and expected by the Laravel verifier:

`1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`

This resolves the prior numeric-prefix transcription discrepancy for the Web client ID. Keep this Web client ID as the `serverClientId` / ID-token audience. Do not substitute the Android OAuth client ID in Flutter or Laravel.

### Android SHA-1 comparison — still unresolved

The owner-reconfirmed Console SHA-1 is:

`5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10`

The CI-extracted signer SHA-1 for the recorded RAVEN23 APK remains:

`5F:59:10:D2:4C:03:28:B2:AE:71:AB:1E:C4:C2:43:40:FD:96:16:10`

They differ at one hexadecimal pair: the owner-supplied value has `4E`; the CI signer has `1E`. These fingerprints are not equal. Do not mark the Android OAuth client as matching the CI APK until the exact certificate fingerprint is rechecked against the intended installed/build artifact and the Console value is corrected or otherwise verified.

### Change-control and current state

- Android OAuth Client ID: owner-confirmed value recorded above.
- Android package correction to `com.m5ham3ds.raven23`: **OWNER ACTION PENDING**.
- Android SHA-1 exact match with CI APK: **UNRESOLVED**.
- Web OAuth Client ID source/Backend match: **CONFIRMED** by exact string comparison.
- No repository application code, Backend code, client IDs, signing configuration, or live Google Cloud settings were changed by this documentation update.
- Preserve this addendum as a later evidence point; do not rewrite the earlier snapshot. After the owner saves the Console package correction and the Android SHA-1 is verified, append another separately dated addendum with the observed values.


## Verified CI signer evidence correction — 24 December 2026

This dated addendum supersedes the earlier conclusion in this report that the owner-supplied Android SHA-1 differed from the CI APK signer. The earlier `AB:1E:C4` transcription in this report was incorrect.

### Direct evidence from the build job

- Repository: `m5ham3ds/RAVEN23`, branch `main`.
- Tested app source commit: `a2d90f0257645a43e4f4a458640f7a3b63ae3865`.
- GitHub Actions Android build run: `51360891899`.
- Job: `Build Android APK`, job ID `158680567393`.
- The job derived the CI development signing certificate fingerprint with `keytool` and emitted:
  `5f5910d24c0328b2ae71ab4ec4c24340fd961610`.
- The same job inspected the built APK signer using `apksigner verify --print-certs` and emitted the exact same digest:
  `5f5910d24c0328b2ae71ab4ec4c24340fd961610`.

The two independently logged values are identical. In colon-separated form, the verified fingerprint is:

`5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10`

This exactly matches the SHA-1 the owner reconfirmed. The current `android/google-oauth-clients.json` also contains that compact fingerprint, and the workflow's metadata/signing checks passed. Therefore:

- Owner-supplied Android SHA-1 vs CI signing key: **CONFIRMED MATCH**.
- CI signing key vs actual APK signer: **CONFIRMED MATCH**.
- Android package in app source/Gradle: `com.m5ham3ds.raven23`.
- Web OAuth client in app metadata and Dart `serverClientId`: `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`.
- Backend Web-client audience configuration: exact same Web client ID.

### Remaining external and device gates

This CI evidence does not query or prove that the Android OAuth client record in Google Auth Platform has the corrected package name saved. The owner said the package name will be corrected to `com.m5ham3ds.raven23`; until the owner confirms that save, the Console package field remains **OWNER ACTION PENDING**.

The last reported physical-device Google attempt still returned Credential Manager detail `[16] Account reauth failed`; no successful ID token, `POST /api/v1/auth/google`, or Laravel session has been established for that attempt. Google Android live E2E remains **OPEN**. Keep Phase66G / Backend Phase16 physical-device acceptance open, and do not open Phase67 until the required phone-to-Laravel acceptance is observed.

No OAuth client, remote Google setting, Flutter runtime, Laravel verifier, API, schema, migration, secret, or deployment setting was changed by this evidence correction. Preserve all prior transcriptions as history; this addendum records the verified correction.


## Owner confirmation — Android OAuth package correction saved — 24 December 2026

The owner explicitly confirms that the Android OAuth Client record in Google Auth Platform has now been saved with the exact package name:

`com.m5ham3ds.raven23`

This addendum supersedes the preceding **OWNER ACTION PENDING** status for the Console package field. The Android client identity values now recorded as owner-confirmed are:
- Android OAuth Client ID: `1021333219041-u4n31iqa28upngeffq8goc8r12p6i9rd.apps.googleusercontent.com`.
- Android package name saved in Console: `com.m5ham3ds.raven23` (owner-confirmed).
- Android SHA-1: `5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10` (matches both the CI signing key and actual APK signer in run `51360891899`).
- Web OAuth client/server audience: `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com` (matches app source and Laravel verifier configuration).

The Console record itself has not been independently queried through a Google API; this state is based on the owner's direct confirmation. The external package correction is therefore recorded as **OWNER-CONFIRMED COMPLETE**.

This does **not** close Google physical-device E2E. The most recent reported phone result remains Credential Manager `[16] Account reauth failed`. A non-empty Google ID token, `POST /api/v1/auth/google`, and a valid Laravel session have not yet been evidenced. Keep Phase66G / Backend Phase16 physical-device acceptance **OPEN** and do not open Phase67 until that end-to-end acceptance succeeds. No app or Backend OAuth code change is required merely because the Console package field was corrected.
