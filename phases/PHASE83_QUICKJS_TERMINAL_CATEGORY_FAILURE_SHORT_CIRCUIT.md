# PHASE83 — QuickJS terminal category failure short-circuit

Date: 2027-01-02  
Repository: `m5ham3ds/RAVEN23`  
Implementation: `0e01049780dc7529f986b813e88de33c3a41ae5c`  
Regression tests: `8af214d36ff5add59c00990b1c5184127ba841b7`  
Final validation head: `e1c0beef7fead3214ecfa14f410648bb538f632b`

## Gap addressed

The QuickJS source-health loop continued into later content categories after a provider-wide barrier had already been observed. For example, a provider returning HTTP 401 for its first category could still receive searches for Series and Anime; a 429 while validating the first category could likewise trigger more calls. Those later requests could not establish independent availability while the same provider-wide restriction remained active and could amplify rate limits.

## Implementation

- Added a shared terminal-outcome predicate for mandatory setup/authentication barriers, temporary blocks, unauthorized/forbidden responses, rate limits and Cloudflare challenges.
- After a terminal result is recorded, the QuickJS scan stops before starting the next category.
- The existing category evidence collected before the barrier is preserved; untested categories are not fabricated as failures or empty results.
- When the first and only checked category is terminal, the top-level result retains its precise status, reason and HTTP code. When earlier category results already exist, the aggregate remains Partial and retains the evidence already collected.
- Existing Phase80 retry semantics remain unchanged: idempotent diagnostic GET/HEAD requests may be retried once for 429/502/503/504 when Retry-After permits. The terminal category barrier stops later content-category work; it does not remove the one bounded transport retry.

No source installation/removal, source preference, PRIMARY/BACKUP ordering, playback selection, or backend contract was changed.

## Regression coverage

Two fake-runtime/fake-HTTP tests were added:

1. `QuickJS stops later category searches after an authorization barrier` — the first Movie search returns 401; the test verifies only Movie was attempted, with Needs configuration / Unauthorized and HTTP 401 retained in the result.
2. `QuickJS stops later categories after a rate-limited media transport sample` — the first media validation returns 429; the test verifies the one permitted Phase80 retry occurs for that media URL, but Series is not searched and no later category is started. The final result retains Temporarily blocked / Rate limited and HTTP 429.

An older provider-session test expected two category results after a provider-wide 429. Its expectation was updated to one category, aligning it with the new terminal barrier. The 429 transport test also now explicitly accounts for the single bounded retry.

## CI acceptance — 2027-01-02

**Accepted.** The final Android and Laravel workflows completed successfully on the same `main` head `e1c0beef7fead3214ecfa14f410648bb538f632b`:

- Android APK CI [#725](https://github.com/m5ham3ds/RAVEN23/actions/runs/53230121675) — **SUCCESS, 35/35 steps**.
- Flutter Analyze — **SUCCESS**.
- Focused Flutter suite — **108 test files; 955 tests passed**. The logs explicitly show both Phase83 regressions completing successfully:
  - `QuickJS stops later category searches after an authorization barrier`
  - `QuickJS stops later categories after a rate-limited media transport sample`
- Android ABI/offline-download contract tests — **62/62 methods passed** across the six focused Android test classes.
- Gradle wrapper generation — **SUCCESS**.
- ARM64 release APK build — **SUCCESS**.
- APK size/ABI audit — **SUCCESS**; APK payload **47,790,405 bytes (45.58 MiB)**, native ABI `arm64-v8a` only.
- APK artifact [`RAVEN23-apk`, ID 18437981239](https://github.com/m5ham3ds/RAVEN23/actions/runs/53230121675) — uploaded archive size **45,280,903 bytes**.
- Laravel HTTP Integration [#321](https://github.com/m5ham3ds/RAVEN23/actions/runs/53230121703) — **SUCCESS, 17/17 steps**.

## Failure diagnosis and recovery

The first Phase83 Android run, #721 on `8af214d`, failed two tests:
- The new 429 transport test expected one request, but Phase80 correctly issued its one permitted retry. The test now expects the two requests to the same media URL and still verifies that no next category is queried.
- An existing provider-session test expected the old two-category behavior after rate limiting. Its assertion now verifies that only the blocked category is retained.

A subsequent Laravel HTTP test run #320 failed because a newly added Phase39 test account used a 31-character username against the API's 30-character limit. The fixture was corrected to use `ci_$secondSuffix`, preserving uniqueness within the limit. Final Laravel run #321 passed. These corrections did not require a backend behavior change.

## Scope limitations

The tests use deterministic local fixtures and prove the control-flow contract, not live third-party host availability. Healthy still requires bounded transport evidence, not media decoding or playback. CI uses development signing and does not imply production deployment or physical-device playback.

## Next source-health phase

**Phase84 — stable Stremio category priority under the three-category budget.** Reserve the three bounded catalogue slots for Movies, Series and Anime when present, then use any remaining slot for other distinct catalogue types. A provider whose Manifest lists secondary types first must not starve RAVEN23's core media categories.
