# Google Android OAuth diagnostic — 22 December 2026

**Disposition:** Application and backend source agree on the Web OAuth client ID. The latest GitHub-built APK has a locally allowlisted signing certificate. The remaining unverified gate is the *remote Android OAuth client registration* in Google Cloud; the live backend received no `POST /api/v1/auth/google` request during the inspected post-deploy window.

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

## Required Google Cloud Console verification

In the Google Cloud project associated with Firebase project `raven23-m5ham3ds` (project number `1021333219041`), open **Google Auth Platform / Clients** or **APIs & Services / Credentials** and verify:

1. An OAuth client of type **Android** exists for package `com.m5ham3ds.raven23`.
2. That Android client includes the SHA-1 for the exact APK installed on the phone. For GitHub run #419, use `5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10`.
3. A **Web application** OAuth client exists in the same Google Cloud project, and its client ID equals `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`. Keep it as the app's `serverClientId` and the backend verifier audience.
4. If the project is in OAuth testing mode, the Google account used on the phone is included in the test-user list.

Do not replace the Web client ID with the Android client ID. Do not put client secrets in Flutter or GitHub. Do not enable Firebase Authentication merely to repair this independent Google Sign-In flow.

## Acceptance test

After verifying/saving the Android and Web OAuth clients:

1. Reinstall/launch the same APK #419 (or use the SHA-1 of the actual installed APK if different).
2. Tap Continue with Google and complete the Google account chooser.
3. Confirm that the app returns to RAVEN23 with a Laravel session.
4. Confirm a new `POST /api/v1/auth/google` request appears in Render logs.

If Google returns a token but Laravel rejects it, inspect the response and effective `GOOGLE_CLIENT_ID` next; do not weaken ID-token signature or audience validation.

## Current status

- Flutter Google ID-token request code: PRESENT.
- Flutter ↔ Backend Web client ID agreement: VERIFIED in source.
- Local package/SHA allowlist: VERIFIED.
- Latest GitHub APK actual signer: VERIFIED.
- Remote Google Cloud Android client package/SHA registration: WAITING_EXTERNAL_VERIFICATION.
- Successful Google sign-in on physical Android: WAITING_OWNER_TEST.
