# PHASE66 account-action client regression — 24 December 2026

**Repository:** `m5ham3ds/RAVEN23`  
**Branch:** `main` only  
**Test commit:** `c5563113024c329179b86992f13bd4496d370c5e`  
**Parent:** `a7debc785b14e7d9be0a74b3e2ada0fef9f748d6`  
**Status:** ACCEPTED — test-only client regression and full Android/HTTP CI passed; external mail delivery remains WAITING_EXTERNAL.

## Exact scope

Only `test/presentation/auth_screens_test.dart` changed. Added `email change reports unavailable verification and keeps the current email`, which:

- signs in using the existing test harness;
- opens the email-change screen and enters the current password/new email;
- simulates Backend HTTP 503 with the fail-closed email-verification message;
- verifies the request path and payload;
- verifies the session's current email remains unchanged and the UI shows the failure dialog.

No application runtime widget, repository, DTO, session, network or API implementation changed. The screen already catches `AuthActionException` and displays the server message.

## CI evidence

- Laravel HTTP Integration #51641064307 — SUCCESS.
- Android Build #51641064193 — SUCCESS:
  - Flutter Analyze passed.
  - 77 focused Flutter test files; 585 tests passed.
  - Android contract tests: 4 Mihon ABI + 23 Media3/download = 27 passed.
  - ARM64-only APK build, size/ABI audit and artifact uploads passed.
- APK: `com.m5ham3ds.raven23`, version `4.4.0`, versionCode `12`, ABI `arm64-v8a`, 44,973,928 bytes.
- APK CI artifact ID: `17790904156`; this artifact is evidence only and is not required on-device because there is no runtime-source change.

## Cross-repository finding

Backend implementation commit `071a68a70bd8ccd7b98c79ba79fa489ace88c84d` added a password-change lifecycle regression and made email changes fail closed/transactional if verification cannot be queued. Backend Authentication #51640721050, Pint #51640721108, Security #51640721048 and Docker #51640721085 all passed.

Render remains live on Backend `cb916bf`; the new Backend source is not deployed. External mail/action-link configuration and the backend queue worker/scheduler remain absent, so Forgot Password and actual email-change verification remain WAITING_EXTERNAL.

## Protected-scope impact

- No player/offline/download/DCIM, subtitles/source-order, quality, Manga/Mihon, Home or navigation source or tests changed.
- No OAuth/Firebase code, secrets, production configuration or external services changed.
- Changed file list: `test/presentation/auth_screens_test.dart` only.

## Acceptance matrix

| Item | Result |
|---|---|
| Email-change 503 is rendered and local email remains unchanged | PASS |
| Flutter Analyze + focused Flutter tests | PASS (77 files / 585 tests) |
| Android ABI/offline contracts | PASS (27 tests) |
| ARM64 APK build and audit | PASS |
| Laravel HTTP Integration | PASS |
| Actual outbound reset/verification email | WAITING_EXTERNAL |
| Physical-phone password-change behavior | NOT TESTED in this change; exact device error is still needed if it persists |
| New Backend fail-closed email-change source deployed | NOT DEPLOYED |

**Next:** keep PHASE66 IN_PROGRESS. Do not select or enable a mail provider before the owner reopens D-050/D-051; deploy the Backend guard only after separate explicit approval.
