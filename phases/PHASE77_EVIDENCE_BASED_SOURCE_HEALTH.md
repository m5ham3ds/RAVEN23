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

## 7. Validation boundary

PHASE77's own formatting, Flutter Analyze, focused test, Android ABI/offline contracts, ARM64 APK build/audit and Laravel HTTP integration must pass before this phase is accepted. No CI success or APK artifact is claimed by this report until the new commit's actions finish. A successful CI run will still not substitute for physical-device installation or actual stream playback verification.
