# PHASE89 — Provider-header sanitizer boundary and control-character hardening

Date: 2027-01-02  
Repository: RAVEN23  
Status: implementation and regression tests committed; CI acceptance pending.

## Audited gap

The shared provider-header sanitizer rejects NUL, CR and LF, but still accepts other C0 control characters and DEL in field values. HTTP field values must not carry arbitrary control bytes; horizontal tab is the one C0 whitespace control retained for compatibility.

The existing budgets are described as character limits but transport operates on encoded header bytes. Counting Dart string code units can undercount multi-byte UTF-8 values. The aggregate loop also stops at the first header that does not fit, which can suppress later smaller valid headers unnecessarily.

## Implementation

- Reject C0 controls U+0000–U+001F except horizontal tab U+0009, and reject DEL U+007F.
- Measure each header value using its UTF-8 encoded byte length; keep the 2,048-byte per-value cap.
- Measure the aggregate using ASCII header-name bytes plus UTF-8 value bytes; keep the 8,192-byte aggregate cap.
- Preserve the 16 provider-header limit and existing forbidden header-name list.
- When a safe header would exceed the aggregate budget, skip that entry and continue considering later entries that may fit; stop only when the 16-header count is reached.
- Continue folding duplicate names case-insensitively, with the later value winning; preserve the winning entry's supplied casing.
- Keep the probe-owned Range header separate from provider values, so providers cannot override the bounded bytes=0-0 request.
- Keep cross-origin redirect isolation, same-origin HLS/DASH delivery, host policy, downgrade checks, concurrency, deadlines and two-candidate ceiling unchanged.

## Regression coverage

1. Reject an embedded non-CR/LF C0 control and DEL; preserve horizontal tab; case-insensitive Referer/referer duplicates resolve to the later value.
2. Reject a single value whose UTF-8 encoding exceeds 2,048 bytes, including a multi-byte value whose Dart code-unit length would otherwise appear smaller.
3. Enforce at most 16 provider headers.
4. Verify an aggregate-overflow entry is skipped and a later small Authorization/Referer header is still retained under the 8,192-byte total.

Tests use fake QuickJS and HTTP adapters only. No live credentials or provider requests are involved.

## CI acceptance gates

Pending verification on the final implementation-and-test main head:

- Dart formatting and Flutter Analyze.
- Focused Flutter pre-build suite, including Phase89 boundary regressions and Phase87/88 redirect/header coverage.
- Android ABI/offline-download contract tests.
- ARM64 Release APK build and package/ABI audit.
- Laravel HTTP Integration.

Passing CI validates sanitizer behavior against deterministic fixtures; it does not prove external provider uptime, playback decoding or physical-device behavior.