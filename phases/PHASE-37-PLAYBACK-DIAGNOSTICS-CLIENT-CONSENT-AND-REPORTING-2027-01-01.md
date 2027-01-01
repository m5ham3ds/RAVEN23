# Phase37 — Playback diagnostics client consent and reporting contract

- **Status:** IN_PROGRESS — client source audit only.
- **Date:** 1 January 2027.
- **Repository:** `m5ham3ds/RAVEN23`.
- **Last inspected source head:** `c40a907e590efcbde6e5978e7ec782372ae9d5bd`.
- **Implementation acceptance reference:** Phase80 code SHA `086afd960e50fdd86516d31065dba94fea476ff8`, Android #694 and Laravel HTTP #290 succeeded.
- **Phase37 runtime changes in this opening audit:** none.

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