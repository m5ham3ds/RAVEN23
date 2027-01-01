# PHASE77 — Evidence-based source-health outcomes and category evidence

Date: 2027-01-01  
Repository: m5ham3ds/RAVEN23  
Branch: main  
Plan stage: Phase 2 — correct outcome semantics and preserve category-level evidence.  
Preceding accepted commit: afdbc105b9294f1cd134257bd440b0d90d05f626 (PHASE76).

## 1. Objective

Stop reporting a source as healthy merely because its search function answered. Preserve every tested QuickJS category outcome so success in one category cannot hide a failure or empty result in another.

PHASE76's read-only catalogue audit invariant remains in force: this phase changes result semantics only. It does not install/uninstall sources, alter disabled-default settings, or read/write/reorder PRIMARY/BACKUP lists.

## 2. Outcome definitions

| Outcome | What it means |
|---|---|
| Healthy | The engine contract produced at least one valid sample stream option for every tested QuickJS category. This proves extraction only, not URL reachability, decoding or playback. |
| Reachable | Search, endpoint or manifest responded, but no stream was validated. A well-formed empty QuickJS search is explicitly zero results and Reachable. |
| Partial | Results exist but sample extraction failed, or category outcomes are mixed (for example, Movies extracted a stream while Series failed or returned no content). |
| Needs configuration | The source explicitly requires setup, authentication or authorization. |
| Temporarily blocked | A Cloudflare challenge or rate-limit response (HTTP 429) prevented a reliable check. |
| Failed | The tested operation failed because of an invalid response/endpoint, DNS/network/timeout/TLS/path or server error. |
| Not tested | The engine has no supported health-check contract. It is not counted as offline. |

Legacy serialized attention and unsupported values remain readable so persisted sessions do not fail to restore. Old QuickJS rows marked healthy with no extracted stream are migrated to Reachable when the search returned zero results, or Partial when it returned results but extraction was absent.

## 3. Per-category evidence

Each checked category now persists:
- category name;
- result count and extracted stream count;
- elapsed time;
- category status and reason;
- HTTP status code when the error classifier can determine one;
- extracted quality, container, audio and subtitle metadata.

QuickJS records an outcome for both successful and failed category calls. An empty list records Reachable / emptySearchResults; a non-empty list without a valid extracted stream records Partial / streamExtractionFailed; errors retain their classified status and reason. Mixed category outcomes produce an overall Partial result rather than inheriting the best category's status.

For sources whose current provider contract maps the same sub query to both Series and Anime tags, the existing category mapping remains; the report does not claim that one query independently tested two separate API contracts.

## 4. Other engine limits retained

- Stremio manifest validation remains Reachable, not stream success.
- VidKing Direct remains reachability-only when there is no stable media ID.
- VidKing WebView, Web Embed and Anime Site remain endpoint/page reachability checks.
- Unsupported engines are Not tested.
- Mihon remains excluded from Check Server Status.
- The UI states these evidence boundaries; it does not present extracted stream URLs as playback-tested.

Bounded media fetches, HLS/DASH manifest inspection, deterministic fixtures for other engines, shared/per-host concurrency budgets and bounded retry handling remain separate future stages.

## 5. UI changes

- Reworked the deep-scan summary to distinguish stream-validated, merely reachable, partial, action-required and not-tested sources. The standard-user endpoint-only view keeps its own Reachable/Issues summary and does not show a misleading zero stream-validation rate.
- Replaced search-responds-as-success with explicit Healthy, Reachable, Partial, Needs configuration, Temporarily blocked, Failed and Not tested labels.
- Added per-category summaries to each source row so an independent Movies/Series/Anime outcome is visible.
- The failed-source review includes partial, configuration-required, temporarily blocked and failed records; unsupported/not-tested entries are not treated as failures.

## 6. Regression coverage

Added five tests to the existing focused CI test file test/provider_health_session_controller_test.dart:

1. All checked QuickJS categories return an empty list: overall status is Reachable, not Healthy, and each category stores zero-result evidence.
2. A source becomes Healthy only after the fake engine returns a valid sample stream; category quality evidence is retained.
3. Movies has a candidate result but cannot extract a stream while Series receives HTTP 503: overall status is Partial, with independent Movie and Series evidence.
4. Both category searches receive HTTP 429: overall status is Temporarily blocked, with the status code persisted per category.
5. Legacy search-only healthy/searchResponded snapshots migrate to Reachable or Partial, including category evidence with the older schema.

The tests use a fake QuickJS runtime; they verify classification and persistence contracts, not live provider behavior.

## 7. Validation and CI acceptance

PHASE77 is accepted by its source CI gate on the final main head:

- Final implementation/test head: `46e246c8632fb0a6f70bb8584db2fc51219f5c1f`.
- Android CI [run #53093533865](https://github.com/m5ham3ds/RAVEN23/actions/runs/53093533865): **35/35 steps passed**. Scoped Dart formatting, Flutter Analyze, focused Flutter tests, Gradle Wrapper generation, Android ABI/offline contract tests, ARM64 Release APK build, ABI/size audit and artifact uploads all passed.
- The focused Flutter log ended with **899 tests passed**. It includes the five new QuickJS tests plus the updated legacy extraction-failure test.
- APK artifact [`RAVEN23-apk`, ID 18383059051](https://github.com/m5ham3ds/RAVEN23/actions/runs/53093533865): uploaded archive size **45,228,370 bytes**.
- Laravel HTTP Integration [run #53092937582](https://github.com/m5ham3ds/RAVEN23/actions/runs/53092937582): passed against the final implementation commit `179231e9ba37ad808ea3d0afb1c0b6a0f33fbc23`. The only later commit changed a Flutter test expectation and added category assertions.

### CI failures found and repaired

1. Android run `53092503008` failed Flutter Analyze because the source-removal sheet had a second exhaustive reason switch that did not include the two new reasons. Both localized cases were added in `179231e9ba37ad808ea3d0afb1c0b6a0f33fbc23`.
2. Android run `53092937566` then exposed one stale legacy assertion expecting `attention` for search results without extracted streams. The intended Phase77 state is `partial`; the assertion was updated and per-category evidence added in `46e246c8632fb0a6f70bb8584db2fc51219f5c1f`.
3. Final Android run `53093533865` passed all configured gates.

The successful CI artifact uses the repository's CI development-signing configuration. CI does not establish physical-device installation, production-signing compatibility, stream URL reachability, decoding or playback. Those remain separate verification boundaries.
