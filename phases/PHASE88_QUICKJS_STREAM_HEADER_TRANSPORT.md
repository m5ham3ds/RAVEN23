# PHASE88 — Bounded QuickJS stream-header transport parity

Date: 2027-01-02  
Repository: RAVEN23  
Status: **ACCEPTED** on final CI-validated main head d70827de688ac0c2d5f0e14a376d8fdf52e21c53.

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


## CI acceptance — 2027-01-02

**Accepted.** Android and Laravel workflows completed successfully on the same final main head:

- Android APK CI [#746](https://github.com/m5ham3ds/RAVEN23/actions/runs/53254827006) — **SUCCESS, 36/36 steps**.
- Flutter Analyze and Dart formatting — **SUCCESS**.
- Focused Flutter pre-build suite — **967 tests passed**. The log explicitly records both Phase88 regressions as passed:
  - QuickJS health validation forwards sanitized stream request headers
  - QuickJS health validation strips custom headers on cross-origin redirects
- Existing Phase87 Stremio header regressions also passed in the same suite.
- Phase42 repository/security gate — **115 tests passed** across 11 explicit files.
- Android ABI/offline-download contract suite — **60/60 cases passed**, failures 0, errors 0, skipped 0.
- ARM64 Release APK build and archive/package/ABI audit — **SUCCESS**.
- APK payload — **47,793,597 bytes (45.58 MiB)**; native ABI is arm64-v8a only.
- APK artifact [RAVEN23-apk, ID 18448298005](https://github.com/m5ham3ds/RAVEN23/actions/runs/53254827006) — archive size **45,284,885 bytes**.
- Laravel HTTP Integration [#342](https://github.com/m5ham3ds/RAVEN23/actions/runs/53254827029) — **SUCCESS, 17/17 steps**.

No step failed in either final workflow.

## Scope limitations

The tests use a fake QuickJS runtime and fake HTTP adapter. They prove that existing stream headers are sanitized and passed to the media request, and that provider values are not forwarded to a different redirect origin. They do not prove external provider uptime, media decoding or physical-device playback. APK signing is developmental, not production signing.

## Next audited hardening scope

The shared provider-header sanitizer currently rejects NUL, CR and LF, but accepts other C0 control characters and DEL in values. It also stops processing at the first aggregate-size overflow, which can suppress later small valid headers, and the tests do not explicitly prove the 16-header / 8,192-character budgets or case-insensitive duplicate handling.

**Next: Phase89 — provider-header sanitizer boundary and control-character hardening.** Reject forbidden control bytes (retaining permitted horizontal tab), preserve the existing 16-header / 2,048-per-value / 8,192-total budgets, continue past an over-budget item where later safe headers still fit, and add deterministic boundary/case-folding tests.
