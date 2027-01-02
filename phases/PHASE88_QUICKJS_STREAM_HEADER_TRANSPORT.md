# PHASE88 — Bounded QuickJS stream-header transport parity

Date: 2027-01-02  
Repository: RAVEN23  
Status: implementation and regression tests committed; CI acceptance pending.

## Audited gap

The QuickJS production mapper in `lib/video_providers/unified/quickjs/quickjs_stream_mapper.dart` already reads each stream result's `headers` map and stores it in `UnifiedStreamOption.headers`. The source-health path then passed only the URL and container to media validation, dropping the stream headers. QuickJS sources that require Referer, Authorization, Cookie or User-Agent could therefore play through the normal adapter while being reported as failed by source health.

## Implementation

- Pass each QuickJS `UnifiedStreamOption.headers` map into the same media validator used by Stremio.
- Reuse a single generic provider-header sanitizer shared with Stremio:
  - maximum 16 headers;
  - maximum 2,048 characters per value;
  - maximum 8,192 aggregate key/value characters;
  - reject malformed names and CR/LF/NUL values;
  - reject Host, Range, hop-by-hop and transport-controlled headers.
- The health probe continues to supply its own bounded `Range: bytes=0-0` control header.
- Preserve provider headers only for the original media origin and same-origin HLS/DASH children.
- When a redirect changes scheme, host or port, strip all provider-supplied values and retain only the health probe's Range control header.
- Preserve the Phase86 two-distinct-URL transport budget and existing per-host/global concurrency, redirect validation, HTTPS downgrade protection, response-size caps, retry policy and request deadlines.

No change is made to QuickJS execution, provider search, source selection, installation, PRIMARY/BACKUP ordering or playback behavior.

## Regression coverage

1. **Same-origin MP4:** QuickJS `stream.headers` supplies Referer, Authorization, Cookie and User-Agent. The test verifies they reach the original media host, the probe's Range header overrides any provider Range, and invalid/hop-by-hop fields are removed.
2. **Cross-origin redirect:** verifies provider credentials reach only the original media host, do not reach the redirected edge host, and only the internal Range control survives.

Both tests use a fake QuickJS runtime and fake HTTP adapter. They do not use live provider credentials or network calls to third-party media URLs.

## CI acceptance gates

Pending verification on the final implementation-and-test main head:

- Dart formatting and Flutter Analyze.
- Focused Flutter pre-build suite, including both QuickJS header regressions and existing Stremio/Phase87 header tests.
- Android ABI/offline-download contract tests.
- ARM64 Release APK build and package/ABI audit.
- Laravel HTTP Integration.

CI acceptance proves bounded header forwarding and redirect isolation against deterministic fixtures; it does not prove provider uptime, media decoding or physical-device playback.
