# PHASE75 — Source-health audit, fairness findings and Mihon scan exclusion

**Date:** 2027-01-01  
**Repository:** `m5ham3ds/RAVEN23`  
**Branch:** `main`  
**Starting commit:** `3373ad378ceba99a888aace09e2912200f4ce2b4`  
**Scope:** `Check server status`, administrator-only video SOURCE CATALOG health checks and project phase documentation.

## 1. Purpose and decision

The deep scan is useful for diagnostics, but it does not yet prove that every listed source can return playable content. Different engine adapters provide different evidence depth, so a single “online” percentage is not a fair universal playback score.

**Mihon is excluded from all Check server status health-scan operations for now.** The admin deep scan covers video SOURCE CATALOG only. Ordinary users keep the separate installed-provider endpoint check. Mihon source discovery, extension installation, browsing, manga details, reader and other manga features outside this screen are unchanged.

## 2. Current behavior after this phase

- Laravel's read-only admin capability remains the gate for the full catalogue scan. Ordinary users continue to see Provider Health only.
- The admin session no longer invokes `MihonRuntimeService.listSources()` or `SourceHealthProbeService.checkMihonSources()`.
- The Mihon health panel, Mihon failed-row navigation and Mihon extension-removal path are removed from Check server status.
- Old persisted sessions are migrated: legacy Mihon rows/errors/progress are cleared; compatibility fields are normalized to empty results, zero progress and an excluded/completed phase. Interrupted old sessions resume only unfinished video catalogue checks.
- The source-health result model retains legacy Mihon serialization compatibility so older data can be read safely. This is not an active Mihon scanning path.

## 3. What the current deep scan proves

| Engine / path | Probe evidence currently gathered | What this does not prove |
|---|---|---|
| QuickJS / JavaScript VOD | `getInfo`, generic category search (currently `M`), sample result/detail/episode selection and `getVideoSources` extraction | The extracted URL is not fetched or played. Empty search may still be treated as healthy, and one successful category may hide another category's failure. |
| Stremio | Manifest fetch and basic `id` / `resources` structure | Catalog and stream resources are not exercised; no stream is extracted. |
| VidKing Direct | Seed API response without a real media identity; expected 400/422 may mean endpoint responds but needs media metadata | It does not prove a selected title resolves to a stream. |
| VidKing WebView, Web Embed and Anime Site | Website/host reachability, usually by HEAD with bounded fallback | It does not prove title search, episode resolution or playback. A HEAD 401/403 may be method-specific rather than proof that GET is unavailable. |
| Unsupported engine | Explicit unsupported classification | It is not a failed/offline provider and must not be counted as one. |

The HTTP layer already has valuable protections: bounded response reading, timeouts, redirect host validation and HTTPS-downgrade prevention. Keep these safeguards.

### Fairness and accuracy risks

1. Generic `M` is not a representative availability corpus. A working provider may return no titles for that query; a provider may return results for one category while another declared capability is broken.
2. A syntactically valid empty list can currently be marked `healthy/searchResponded`. Search answered is not content success.
3. A successful movie check can hide a failed series check (or vice versa), because partial category failures are not fully represented.
4. Stream extraction is not proof that HLS, DASH or progressive media is reachable or decodable. A bounded range/manifest check is a separate evidence tier; a full media download is not required.
5. Stremio, VidKing, Web Embed, Anime Site and QuickJS do not currently run equivalent test depth. Their raw online percentages are not directly comparable.
6. Per-call timeouts exist, but there is no unified per-source deadline or shared host-level concurrency cap across scanner families. Transient DNS/timeouts/5xx do not have a consistent single bounded retry policy.
7. Current tests cover only a limited part of scanner behavior. Empty results, partial categories, 401/403/429, Cloudflare, retries, HEAD/GET behavior, redirect safety and preference invariance need dedicated regressions.

## 4. Important configuration side effect still open

The inspected video controller currently refreshes the full repository catalogue, explicitly installs every non-excluded catalogue source, uninstalls excluded and stale blocked source keys, and removes Hentai/Hanime stable keys from PRIMARY/BACKUP lanes.

This is an existing behavior; **this phase does not claim that the deep scan is read-only**. It is a high-priority follow-up because a diagnostic scan should not silently change installed-source preferences or global priority lanes. The mandatory source-priority guardrail already forbids health checks from rewriting PRIMARY/BACKUP ordering. Phase75 documents but does not silently change this separate behavior.

Manual removal through an administrator review action is distinct from probe execution.

## 5. Recommended next implementation sequence

1. **Read-only catalogue audit:** stop health scans from installing/uninstalling sources or mutating PRIMARY/BACKUP keys. Keep source-level safety filtering in the test population without changing saved preferences.
2. **Evidence-based status:** distinguish `Healthy` (validated stream evidence), `Reachable` (endpoint/manifest/search answered without playable-stream proof), `Partial`, `Needs configuration`, `Temporarily blocked`, `Failed` and `Not tested`. Empty search must not become healthy.
3. **Per-category evidence:** retain success, zero-result and error evidence for every declared category; do not hide failures behind another successful category.
4. **Engine-specific contracts:** Stremio manifest plus supported catalog/stream resources; QuickJS category-specific search and extraction; VidKing is reachability-only unless a stable sample media ID is supplied; Web Embed/Anime Site remain endpoint-only until deterministic title fixtures exist.
5. **Bounded stream validation:** use safe HTTP range, HLS playlist or DASH manifest checks where supported. Do not download whole files or claim device playback without a separate playback test.
6. **Efficiency controls:** start with one shared global worker budget of three, per-host concurrency one, an overall per-source deadline, one bounded retry for transient network/5xx failures and explicit `Retry-After` handling for 429. Keep output order stable.
7. **Coverage tests:** empty search, mixed category outcomes, transient errors, 401/403/429, Cloudflare, redirects/downgrade, HEAD-only rejection, response caps, timeout budget and proof that scans do not mutate installation/priority preferences.

## 6. Priority and safety invariants

- Preserve Movies, Series and Anime PRIMARY order exactly; health results do not reorder or promote PRIMARY.
- Do not promote providers into BACKUP based only on reachability or extraction. BACKUP remains gated by actual playback evidence.
- Keep source-level Hentai/Hanime filtering; never infer that every source in a repository is excluded from its repository URL alone.
- Keep unsupported engines visible as unsupported/untested instead of silently counting them as offline.
- Mihon is outside this phase's scan denominator and outside its result/review/removal actions.

## 7. Files changed and validation

- `lib/screens/common/source_health_session_controller.dart` — video-only scan flow, migration of legacy Mihon session data and empty compatibility fields.
- `lib/screens/common/server_status_screen.dart` — remove Mihon health UI and Mihon scan-result actions while preserving the rest of manga functionality.
- `test/provider_health_session_controller_test.dart` — regression test for clearing old persisted Mihon health state.
- `phases/IMPLEMENTATION_TRACKER_PHASE36_58.md`
- `phases/README_MASTER_IMPLEMENTATION.md`
- `phases/README_CHANGED_FILES.txt`
- `phases/MASTER_SOURCE_CATALOG_AND_VALIDATION_MATRIX.md`
- `phases/PHASE75_SOURCE_HEALTH_AUDIT_AND_MIHON_SCAN_EXCLUSION.md`

The regression test extends an existing Flutter test file already present in the Android CI focused-test inventory and scoped formatter targets; no new inventory entry is required.

**Validation boundary:** a fresh CI run for the Phase75 source commit and physical Android acceptance are required. CI does not prove live provider playback. The remaining catalogue-install/priority side effect is explicitly not claimed as fixed.

## 8. Historical document reconciliation

`PHASE63.15`, `PHASE63.17` and `PHASE63.29` remain dated historical records and are not rewritten retroactively. This Phase75 report and the current master implementation index supersede their Mihon health-scan descriptions for current Check server status behavior.


## Follow-up resolution — PHASE76 (2027-01-01)

The catalogue-scan side effect recorded above was removed in PHASE76. The controller no longer calls source install/uninstall APIs, reads installed-source keys to purge them, or accesses priority managers to remove keys. Source-level Hentai/Hanime filtering now changes only the scan candidate list and its counters. Existing installation preferences (including explicit disabled-default overrides) and every Movies/Series/Anime PRIMARY/BACKUP lane remain untouched. A regression test snapshots these preferences before and after a full catalogue audit, verifies no mutation API is invoked, and confirms that safe providers which are not installed are still included in the test population.


## Follow-up resolution — PHASE78 engine contracts (2027-01-01)

The Phase75 sequence item 4 is implemented in PHASE78. Stremio health now validates a compatible catalog and stream resource instead of stopping at manifest JSON; VidKing Direct is explicitly reachability-only without a real media ID; Web Embed and Anime Site remain homepage-origin checks, not fabricated title searches. Unsupported engines remain Not tested. The work does not change the read-only scan/preferences invariant and does not claim HLS/DASH fetch or real playback.


### PHASE78 CI acceptance

The engine-specific contract work passed its own CI on commit `edf5d3dfd96fe04736868d2c553761746b146cdc`: Android [#53132195073](https://github.com/m5ham3ds/RAVEN23/actions/runs/53132195073) (35/35 steps, 914 focused Flutter tests, 60 Android ABI/offline cases, ARM64 APK audit and artifact [#18399871127](https://github.com/m5ham3ds/RAVEN23/actions/runs/53132195073)); Laravel Integration [#53132194788](https://github.com/m5ham3ds/RAVEN23/actions/runs/53132194788) passed. This closes Phase75 sequence item 4 at the code/contract level only; bounded media manifest/range validation and device playback remain separate.
