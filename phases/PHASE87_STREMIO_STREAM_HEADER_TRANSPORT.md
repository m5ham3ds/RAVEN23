# PHASE87 — Header-aware Stremio health transport with redirect isolation

Date: 2027-01-02  
Repository: RAVEN23  
Status: **ACCEPTED** on final CI-validated main head 7d43ac0b9cf2edbeb2948c1d3e9f32e0eb8faf30.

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


## CI acceptance — 2027-01-02

**Accepted.** Android and Laravel workflows completed successfully on the same final main head:

- Android APK CI [#744](https://github.com/m5ham3ds/RAVEN23/actions/runs/53251898306) — **SUCCESS, 36/36 steps**.
- Flutter Analyze and Dart formatting — **SUCCESS**.
- Focused Flutter pre-build suite — **965 tests passed**. The log explicitly records all three new Phase87 regression tests as passed:
  - Stremio health validation forwards bounded stream request headers
  - Stremio health validation preserves request headers for same-origin HLS segments
  - Stremio health validation strips stream credentials on cross-origin redirects
- Android ABI/offline-download contract tests — **62/62 methods passed**.
- ARM64 Release APK build and package/ABI audit — **SUCCESS**.
- APK payload — **47,793,329 bytes (45.58 MiB)**; native ABI arm64-v8a only.
- APK artifact [RAVEN23-apk, ID 18448280422](https://github.com/m5ham3ds/RAVEN23/actions/runs/53251898306) — archive size **45,284,516 bytes**.
- Laravel HTTP Integration [#340](https://github.com/m5ham3ds/RAVEN23/actions/runs/53251898325) — **SUCCESS, 17/17 steps**.

The Phase42 security/repository contract gate also ran as part of Android #744: 11 explicit files and 115 tests passed. No step failed in the final Android or Laravel workflows.

## Scope limitations

The tests use deterministic fake Stremio manifests and HTTP responses. They prove header extraction, bounded pass-through and cross-origin redirect isolation; they do not prove live add-on availability, media decoding or physical-device playback. CI signing is developmental, not a production release.

## Next audited source-health gap

The QuickJS production stream mapper already carries each result's headers into UnifiedStreamOption, but the health probe's QuickJS validation path calls the transport validator without passing stream.headers. A QuickJS source that requires Referer, Authorization or Cookie can therefore be playable through the production mapper while its health probe reports a false transport failure.

**Phase88 is in progress.** The same audited header-parity gap exists in QuickJS: the production mapper attaches `stream.headers`, but the health checker previously ignored them. The next phase reuses the common bounded sanitizer and redirect isolation without changing the two-stream ceiling.
