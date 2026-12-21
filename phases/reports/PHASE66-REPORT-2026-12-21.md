# PHASE66 Report — Laravel Backend client integration

**Date:** 21 December 2026  
**App current main at report creation:** `2639d79dc21345cf6b9ec2d1f75b0d00d61182f5`  
**Backend API manifest:** `9a71792808e21634f4c4cb115ce9fbda1c1e09d6` (42 route/method/auth records)  
**State:** implementation commits are in main; complete current-head CI and live E2E remain open.

## 1. Work performed

The owner reopened the primary application repository for integration. Work remained on main in both repositories without feature branches.

App commits:
- `221a9a8a556d9bea99184be2d48ab0b2e2a7d971` — Hosted Ads loader shutdown and password minimum alignment.
- `2639d79dc21345cf6b9ec2d1f75b0d00d61182f5` — imports the BannerAd model into the new regression test.

Exact files modified:
- `lib/core/config/migration_flags.dart`
- `lib/services/hosted_ads_repository.dart`
- `lib/main.dart`
- `lib/screens/user/password_change.dart`
- `test/data/ads_repository_test.dart`
- `test/presentation/auth_screens_test.dart`
- `.github/workflows/android-ci.yml`

## 2. Defects corrected

**Unsupported Hosted Ads calls:** Backend has no campaign catalog/impression/click routes. The app previously configured `HostedAdsRepository` unconditionally even when the ads flag was false. Added a repository disable mode and conditional initialization. Regression asserts that disabled loads return empty, emit no telemetry and produce no HTTP request.

**Password validation mismatch:** Flutter accepted seven-character new passwords; Laravel requires at least eight. The app validator now uses eight. Regression asserts that a seven-character new password is rejected without calling the API.

## 3. Verification

- App CI #384: SUCCESS on pre-fix source `69129e9`; full Flutter pre-build tests, Gradle Wrapper, focused Android ABI/offline tests, ARM64 APK build, size/ABI audit and artifact upload passed.
- App CI #385: cancelled automatically by the next source push; not counted as failure.
- App CI #386: cancelled when docs commit `5442a2f` was pushed. Before cancellation it passed format, analyze, focused Flutter tests (including both Phase66 regressions) and Gradle Wrapper; Android ABI/offline tests were not completed.
- App CI #387: cancelled by the next docs push `feceee0`; not counted as failure.
- App CI #388: latest run on docs head `feceee0`, validating app source `2639d79`. At last poll, format/analyze/focused Flutter tests were successful and Gradle Wrapper generation was active. Docs-only pushes also trigger this Android workflow; do not state otherwise.
- Backend CI on `5fe45c8`: Docker #880, Security #626, Auth #502 and Pint #624 all SUCCESS.
- Backend docs head `a481b52`: Auth #503 and Pint #625 SUCCESS; Docker #881 and Security #627 were still running at this report refresh.

## 4. Functional state

- Email/password register/login, Google OAuth, guest account, session restore/logout and profile/account methods already exist in app source and have mocked contract coverage.
- Google OAuth is separate from Firebase Auth. Legacy Firebase account exchange is still absent and gated by Phase65C/Backend Phase12A.
- Password reset and email-verification routes exist in Backend, but external mail is fail-closed and the app lacks complete reset/verify deep-link UX.
- Backend account-device list/revoke routes exist; Flutter lacks full signed-in device management UI.
- No disposable staging endpoint or physical-device Backend E2E target was present. Therefore no live Google sign-in, real mail or phone-to-Backend transaction is claimed.

## 5. Not performed

No real account writes, external mail, Push/payment provider setup, Firebase console changes, secrets, production DB, schema changes, data re-key/deletion, deployment, DNS, bucket or staging provisioning. No player/offline/download/subtitle/Manga/Home/navigation files were touched.

## 6. Next acceptance work

1. Complete a full latest-main app CI run on app source SHA 2639d79, including Android tests, ARM64 APK, ABI/size audit and artifacts. The current run at this report edit is #388; this report correction is a docs push and will create a newer run, which becomes the authoritative latest validation.
2. Build owner-scoped account-device list/revoke UI, ensuring revoke-all clears the current local session.
3. Design reset/verify deep-link contract and UI; keep external email disabled until a provider decision.
4. Create or approve a disposable staging environment before real Android E2E.
5. Continue route-by-route validation for all app-consumed sync endpoints.

**Conclusion:** Phase66 is active, not complete. The app has a real Laravel account foundation and two integration defects are fixed, but real server/device end-to-end verification and several user-facing account workflows remain open.


## Addendum — device-session UI/API acceptance on Android CI #394 — 21 December 2026

App main validation head: `a9e9a5ae68322ac066a6b0dae8bf2132d29d4afb`.

- App CI #394: SUCCESS. Flutter formatting, Analyze, focused Flutter tests, Gradle wrapper generation, Android ABI/offline-download tests, ARM64 release APK build, size/ABI audit and artifact/diagnostic uploads all passed.
- APK artifact `RAVEN23-apk`, GitHub Actions artifact ID `17401536307`.
- Implementation entry point: Account/Profile settings → Signed-in devices.
- API calls use the Backend routes already present: `GET /api/v1/user/devices`, `DELETE /api/v1/user/devices/{tokenId}`, and `DELETE /api/v1/user/devices`. Response fields `device_name` and `created_at` are mapped explicitly; owner-scoped no-store requests are used. Confirmations precede revocation, and revoking the current session or all sessions clears local session state.
- DeviceRepository tests cover Bearer auth, current-owner scoping, rejection of a stale owner, payload mapping and both deletion routes. The widget test uses an injected repository and fake response, separate from auth state tests.
- CI #390/#391/#392/#393 exposed only test setup/lifecycle/expectation issues; after each was diagnosed, the fix was applied and the complete #394 workflow passed.
- This is automated build/contract acceptance. No live staging endpoint, real email, live Google sign-in, production account, production database or physical-phone API round trip was used.

Next: implement `/auth/action` routing plus reset-password completion, email-verification confirmation and resend UX against existing Backend contract. Keep external mail disabled. Then continue sync route-by-route E2E and obtain a disposable staging target for phone validation.

Phase66 remains IN_PROGRESS, not production-ready.
