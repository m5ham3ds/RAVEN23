# PHASE80 — Bounded source-probe concurrency, deadlines and cancellation

Date: 2027-01-01  
Repository: m5ham3ds/RAVEN23  
Base: Phase79 CI accepted on \`7f81c320ea187fb29d0cb936a25fc2ef4eeb2681\`.

## Objective

Make diagnostic source scans predictable under large catalogues and overlapping endpoint checks. This phase changes only the health-probe execution budget; it does not modify source priority, installation, disabled-default overrides, repository contents, or playback selection.

## Limits

- At most 3 source probes are active in one batch.
- At most 4 HTTP requests are in flight across a probe service, and at most 2 may target the same host. The budget is shared by full source checks and lightweight endpoint checks.
- Each video source has a 75-second wall-clock deadline. A timeout cancels that source's own Dio/QuickJS work and records Failed/timeout. It does not cancel sibling sources.
- A separate batch cancellation token can stop all active requests and prevent queued sources from starting. Already completed evidence is preserved; unstarted sources become Not tested/cancelled.

## Transient retry contract

Only idempotent diagnostic GET/HEAD requests can be retried, once, for 429/502/503/504. Retry-After seconds or HTTP dates are honored. The delay is capped at 2 seconds; a longer server-requested delay is not shortened into an early retry. If Retry-After is absent or malformed, a 250 ms fallback is used. Cloudflare challenge responses are not retried.

## Invariants

- Every request and redirect still passes SourceHostPolicy.
- Existing 512 KiB response cap and 12-second request/stream receive timeout remain.
- HTTPS downgrade, private/reserved hosts, and embedded credentials stay blocked.
- No media is downloaded beyond existing bounded samples, decoded, stored, or played.
- Mihon manga checks remain outside the video scan budget and are unaffected by video batch cancellation.
- PRIMARY/BACKUP order, source installation, disabled-default state, and source catalogue data are unchanged.

## Deterministic coverage

Fake-adapter tests validate global/per-host concurrency caps independently, one Retry-After=0 retry, no early retry when Retry-After exceeds the cap, per-source deadline cancellation, and batch cancellation. Controller regression verifies cancellation reaches its probe batch and leaves a partial session snapshot intact.

## CI acceptance

**Accepted on implementation SHA:** `086afd960e50fdd86516d31065dba94fea476ff8`.

- [Android APK CI #694](https://github.com/m5ham3ds/RAVEN23/actions/runs/53167745907) — **SUCCESS**. Flutter Analyze, focused Flutter tests, Android ABI/offline-download contract tests, ARM64 release APK build, APK size/ABI audit, artifact upload, and final job cleanup all passed.
- [Laravel HTTP Integration #290](https://github.com/m5ham3ds/RAVEN23/actions/runs/53167745891) — **SUCCESS**.
- APK artifact `RAVEN23-apk` was uploaded by the accepted run (45,257,064 bytes). Build report and raw diagnostics were also uploaded.
- Analyzer regression repaired on this SHA: both exhaustive `SourceHealthReason` switches now represent `cancelled`; source-probe test doubles accept the optional `cancellationToken`; an unused test import was removed.
- The fixes are contract/test compatibility only. They do not alter the bounded concurrency budget, source priority, playback selection, or probe cancellation semantics.

This is source and automated-CI acceptance, not a new production deployment or physical-device playback validation.
