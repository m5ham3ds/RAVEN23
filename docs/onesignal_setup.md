# OneSignal / Push integration — DEFERRED

> **Do not follow the historical setup steps below.** The former setup instructions are intentionally retired because they conflict with the current owner decisions D-050/D-051 and with the Firebase-independent Google OAuth architecture accepted in Phase65E.

## Current verified state

- RAVEN23 does **not** have an approved Push provider. Do not create or configure an FCM/OneSignal app, upload a service-account key, generate REST credentials, set `ONESIGNAL_ENABLED=true`, set `ONESIGNAL_APP_ID`, or send test/real campaigns.
- Backend Push defaults remain `RAVEN23_PUSH_ENABLED=false` and `RAVEN23_PUSH_PROVIDER=none`. Provider selection is deferred until the complete Backend development plan and an explicit owner decision.
- Backend currently supports only storing/revoking device/OneSignal subscription registrations:
  - `POST /api/v1/devices/register`
  - `POST /api/v1/push/subscriptions`
  - `DELETE /api/v1/push/subscriptions/{subscriptionId}`
  These are registration records only. They do not send notifications and do not prove delivery.
- The Flutter client expects `GET /api/v1/messages/active` and `GET /api/v1/push/messages/{id}`, but neither route exists in the current Backend. The client gates public announcement polling behind `RAVEN23_PUBLIC_ANNOUNCEMENTS_ENABLED`, defaulting to `false`.
- The Google Services Gradle plugin and `android/app/google-services.json` were removed in Phase65E. Google Sign-In uses the separate `android/google-oauth-clients.json` contract and Laravel `auth/google`. Do not restore the old Firebase JSON instructions from this document.
- The OneSignal and FCM Dart adapter sources are retained only as dormant, injectable compatibility code; they are not selected or activated by normal startup.

## Conditions for reopening this work

1. Complete the Backend development plan and explicitly reopen D-050/D-051 for a provider decision.
2. Approve a provider-neutral notification/read contract and the public announcement source-of-truth and operator publication workflow. The proposed Backend Phase15 specification is entry-blocked until that decision.
3. Implement and pass Backend route, authorization, ETag/no-store, privacy, queue and failure tests.
4. Separately approve real provider credentials, sender configuration, staging devices and delivery tests. No actual provider credentials belong in Flutter or in this repository.

Until those gates are accepted, keep Push disabled. A stored subscription row is not a sender, and a Flutter repository wrapper is not proof that a Backend endpoint exists.
