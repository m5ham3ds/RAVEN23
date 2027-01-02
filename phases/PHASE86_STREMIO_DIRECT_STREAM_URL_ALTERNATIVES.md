# PHASE86 — Bounded direct Stremio stream URL alternatives

Date: 2027-01-02  
Repository: `m5ham3ds/RAVEN23`  
Status: implementation and regression tests committed; CI acceptance pending.

## Gap addressed

A Stremio stream response can contain multiple direct HTTP(S) stream entries. The previous probe selected only the first direct URL from each metadata response. If that URL was broken but a later direct URL from the same real response was valid, the checker could miss a usable stream.

## Implementation

- Inspect direct HTTP(S) stream entries from each of the at most two real metadata items selected for a category.
- Validate up to two distinct direct URLs per category, regardless of whether they occur in one stream response or across two metadata responses.
- Ignore URLs with unsupported schemes, empty hosts or embedded credentials, as before.
- Deduplicate repeated direct URL strings across metadata entries.
- Preserve the existing SourceHostPolicy validation, HTTPS downgrade protection, response-size cap, per-host/global request budget, timeout, cancellation and transient retry behavior.
- Keep torrent/magnet/external handoff entries excluded.
- Stop using further candidates when the two-URL transport budget is exhausted; terminal status handling at the stream endpoint remains unchanged.

This changes only how the existing two direct transport candidates are chosen. It does not increase the two-real-metadata-item cap or the two-direct-URL transport cap.

## Regression coverage

1. One metadata response contains a broken first direct URL and a valid second direct URL. The test expects the second URL to be range-validated and the category to become Healthy.
2. One metadata response contains two broken direct URLs and a second real metadata item is available. The test verifies that the two-URL transport budget is exhausted before requesting the second item's stream endpoint.

The tests use fake HTTP responses and do not contact live Stremio services.

## CI acceptance gates

Pending verification on the final implementation-and-test commit:

- Dart formatting and Flutter Analyze.
- Focused Flutter suite, including both Phase86 URL-budget regressions.
- Gradle Wrapper generation.
- Android ABI/offline-download tests.
- ARM64 APK build and ABI/size audit.
- Laravel HTTP Integration.

Passing CI proves bounded URL selection with deterministic fixtures, not live add-on availability, media decoding or playback.
