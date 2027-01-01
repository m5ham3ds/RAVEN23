# Phase37 RAVEN23 client initial audit — 1 January 2027

**Status:** ACCEPTED — the source audit is historical; the follow-up client, Backend and ADMIN implementation passed the final CI gates recorded below.

## Files reviewed

- `lib/services/analytics_service.dart`
- `lib/services/automatic_stream_report.dart`
- `lib/services/stream_feedback_service.dart`
- `lib/services/stream_feedback_session.dart`
- `lib/provider/settings_provider.dart`
- `lib/functions/subtitle_failure_diagnostic.dart`
- `docs/stream_feedback_analytics.md`
- associated stream analytics tests and the Laravel API/network construction path.

## Confirmed facts

1. Automatic reports use a 20% random sample, but require at least 300,000 ms of observed content watch time and send only at player exit/disposal. Failures before this threshold are not represented.
2. The optional exit survey is drawn from 10% of eligible exits, with eligibility of at least 60,000 ms watch time or an observed playback/setup error, then a three-day per-installation cooldown.
3. Both event writers call AnalyticsService/Mixpanel. StreamFeedbackService explicitly says there is no extra Backend/Firestore destination.
4. Existing context may include TMDB ID, season/episode numbers and channel IDs; AnalyticsService also identifies signed-in users in Mixpanel.
5. Mixpanel starts with `optOutTrackingDefault: false` and automatic events. SettingsProvider has no independent first-party diagnostics consent setting.
6. SubtitleFailureDiagnostic currently produces a bounded HTTP status and an allow-listed error code; it does not submit a report to Backend.
7. The player flow currently has no direct first-party playback diagnostics POST.

## Decision

Do not reuse or mirror the legacy Mixpanel property map. First implement a separate explicit opt-in setting (default OFF), a strict privacy-safe typed DTO and negative serialization/network tests. Upload must be best-effort and must not wake a permanent background worker.

See companion ADMIN and Backend Phase37 specifications for the aggregate API and UI contract.

## Final acceptance — 1 January 2027

The initial findings were resolved by the following accepted source heads:

- RAVEN23 client \`245fb48eecbe1324116713c256f70a77360a520b\`: Android CI #700 (35/35) and Laravel HTTP Integration #296 passed. ARM64 APK artifact ID \`18425177399\` (\`RAVEN23-apk\`, 45,264,303-byte archive).
- RAVEN23-BACKEND \`cd2c09b5f6dd7fe2d7ef4fe4123456045ecea253\`: Docker/Neon #1124, Auth #746, Pint #868 and Security #870 passed.
- RAVEN23-ADMIN \`229e01ebd3a6f8404b35f768c5ab8a6c3bab348d\`: Android CI #194 passed 29/29; ARM64 APK artifact ID \`18425820180\` (10,596,277-byte archive).

The implementation keeps Mixpanel unchanged and separate. The first-party client payload is typed and redacted; Backend consent/ingest is authenticated and bounded; ADMIN reads only privacy-thresholded aggregates. This acceptance is CI/source acceptance, not proof of a production deployment or physical-device playback. Apply migration 000038 and verify Laravel Scheduler/hash-key configuration in the target environment before enabling production reporting.
