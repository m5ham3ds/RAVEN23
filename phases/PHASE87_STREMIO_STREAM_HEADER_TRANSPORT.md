# PHASE87 — Header-aware Stremio health transport with redirect isolation

Date: 2027-01-02  
Repository: RAVEN23  
Status: implementation and regression tests committed; CI acceptance pending.

## Audited gap

The production Stremio adapter merges stream.headers and behaviorHints.proxyHeaders.request into each UnifiedStreamOption. The source-health probe previously extracted and validated the direct URL but discarded those request headers. A provider requiring Referer, Authorization, Cookie or User-Agent could therefore play through the normal adapter while the health probe incorrectly reported a transport failure.

Passing headers blindly through redirects would create a separate security problem: Authorization, Cookie, Referer or provider-specific values could be forwarded to a different CDN or origin.

## Implementation

- Read behaviorHints.proxyHeaders.request first, then merge explicit stream.headers so explicit values override case-insensitively, matching the production adapter.
- Bound the request header set to 16 entries, 2,048 characters per value and 8,192 aggregate key/value characters.
- Reject malformed header names, CR/LF/NUL values, and hop-by-hop or transport-controlled fields (Host, Connection, Content-Length, Transfer-Encoding, Proxy-Authorization, Range and related headers). The health probe always supplies its own bounded Range request.
- Pass the sanitized headers to the initial direct MP4/WebM, HLS or DASH validation.
- Preserve provider headers for nested HLS/DASH requests only when the resolved child remains on the original stream origin.
- Preserve provider headers across same-origin HTTP redirects. When a redirect changes scheme, host or port, strip provider headers and retain only the internal Range control.
- Keep SourceHostPolicy validation, HTTPS downgrade protection, retry budget, 512 KiB response cap, global/per-host concurrency and timeouts unchanged.

The Phase86 two-distinct-URL transport ceiling remains shared across all selected metadata entries. This phase does not add a request or a transport candidate.

## Regression coverage

1. Direct MP4: verifies proxy request headers and explicit stream headers are merged, explicit values win, internal Range overrides an upstream Range, and Host/hop-by-hop/CRLF-injected values are excluded.
2. HLS: verifies declared request headers reach the playlist and a same-origin segment Range request.
3. Cross-origin redirect: verifies stream Authorization/Cookie/Referer/User-Agent/custom values reach the initial media host but are not forwarded to the redirect host; only the internal Range header survives.

All tests use fake HTTP adapters. No live provider credentials or third-party media URLs are contacted.

## CI acceptance gates

Pending verification on the exact implementation-and-test main head:

- Dart formatting and Flutter Analyze.
- Focused Flutter pre-build suite, including the three new Phase87 regressions.
- Android ABI/offline-download contract tests.
- ARM64 Release APK build and package/ABI audit.
- Laravel HTTP Integration.

Passing CI proves bounded header handling under deterministic fixtures; it does not prove provider uptime, media decoding or physical-device playback.
