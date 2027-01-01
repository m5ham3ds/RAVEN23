# Phase37 RAVEN23 client initial audit — 1 January 2027

**Status:** IN_PROGRESS — source audit complete; no Phase37 runtime code changed.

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