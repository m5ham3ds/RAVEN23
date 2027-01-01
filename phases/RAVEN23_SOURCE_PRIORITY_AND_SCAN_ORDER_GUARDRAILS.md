# RAVEN23 Source Priority and Scan Order Guardrails

Status: Mandatory repository invariant
Applies to: Choose Source Priority, Check Server Status, Movies, Series, Anime, provider playback scans and stream-quality presentation
Change authority: Only a direct, explicit user request may authorize changing these rules.

## Non-negotiable global source-priority rules

1. Movies, Series and Anime PRIMARY/BACKUP lists are global application policy, not user-owned account data. Their canonical initial positions are defined by `SourcePriorityPolicy`.
2. Never include these lists, their stable source keys, or their order in account-state sync, account preferences, guest-to-account transfers, user backups, or account exports.
3. Never rewrite an existing lane during startup, login, logout, account reconciliation, repository refresh, connectivity recovery or health checks. A missing/unavailable catalog entry is skipped at runtime; its saved position remains intact if the source returns.
4. On a new installation only, seed a missing lane from the canonical application policy. This seed must never replace an existing key, including a deliberately empty list.
5. The Choose source priority screen displays the global lists read-only. It must not add, remove, swap, reorder or promote sources into either lane.
6. Automatic playback learning and health ranking must not mutate the global lists. Health and playback telemetry can be diagnostics only; they are not permission to change PRIMARY or BACKUP.
7. SourcePriorityManager stores these values under app-global preference keys, never under an account owner key. AccountStateLocalStore uses an explicit preference allowlist and discards unknown remote fields before account merge/apply.
8. Removing a repository does not delete or reorder its global priority identities. If the repository is restored, the source retains its previous category position.
9. Only a direct owner request may change the canonical application policy. Such a change is an app-wide policy update, never an individual account sync.
10. A diagnostic Check Server Status scan is read-only with respect to provider configuration: it must not call install/uninstall operations, alter installed-source keys, change disabled-default overrides, or write/remove/reorder PRIMARY/BACKUP entries. Source-level safety exclusions filter only the scan candidate list. The repository catalogue/cache may refresh so the audit can inspect the current manifest snapshot.
11. Health labels must describe only evidence actually collected. Healthy requires successful sample stream extraction; search response or endpoint/manifest reachability alone is Reachable, and an empty result must never be counted as healthy. Keep zero-result and failed-category evidence separate for every tested category. A mixed or incomplete category outcome is Partial; Needs configuration, Temporarily blocked, Failed and Not tested remain distinct. Extraction is not playback proof.
12. Engine-health checks must follow the provider's declared content contract and may only report evidence actually obtained. Stremio must honor manifest resource names/types/ID prefixes and a compatible catalog/stream route without fabricating media IDs; count only direct HTTP(S) URLs as extracted. Torrent/infoHash, magnet and external/YouTube links do not count as direct streams unless a separately authorized resolver is implemented. VidKing Direct without a real media ID, VidKing WebView, Web Embed and Anime Site remain reachability-only. Unsupported engines remain Not tested.

## Scan-order rules

- The initial Check Server Status sequence is the exact order of the safe source catalogue supplied to the probe service.
- Results must be written back to the matching original source position; completion order must never become display or priority order.
- A playback scan has a global budget of three concurrent providers (or fewer only when fewer than three are eligible).
- Supported engines must not silently reduce the default three-source budget to one or two. All three worker slots remain available while existing deferred-fallback/head-start policy is respected.
- Different QuickJS provider namespaces may run concurrently on Android's dedicated JS isolate. Calls to the same provider remain serialized, and per-source network cancellation remains isolated.
- Unsupported engines are reported as not tested (legacy unsupported snapshots remain readable) and do not consume a source-extraction slot.
- Playback and download must use the same source discovery order and same three-worker scan policy. Download may continue collecting results until its quality catalog is ready, but it must not use a separate sequential first-success loop or reorder the source list.

## Quality-list rules

- A resolution may appear only once in a user-facing quality list.
- When several servers expose the same resolution, keep the actively playing exact source; otherwise use the established source/host selection rules for a deterministic choice.
- Deduplicating a visible resolution row must not erase the underlying provider/server alternatives used for recovery, source switching or diagnostics.
- Size display must be based on the link's signed size token and the configured size-estimation API. Never fabricate a size from resolution, runtime, transfer rate or a different quality entry. Preserve unknown state when no valid estimate is available, and ensure token-to-link association is exact.
- Quality presentation must not mutate PRIMARY/BACKUP priorities or the initial source-scan order.

## Partial offline playback rules

- Download byte percentage is not a playable timeline percentage.
- Partial playback may expose only a verified contiguous playable prefix from time zero; never infer a playable 40% timeline from 40% downloaded bytes.
- Verify manifest/init data and the required audio/video segments for HLS/DASH, or the progressive container's index and readable ranges.
- Playback of partial media must use only locally cached data, stop at the first missing segment/range, prevent seeking beyond the verified boundary and never fall through to network access.
- Preserve downloader writes while playback reads the verified cache prefix. Update the available range as contiguous segments arrive.
- Do not enable partial playback until the above cache-only and contiguous-timeline conditions are implemented and covered by tests for HLS, DASH and progressive files.

## Required regression coverage

- Keep tests proving health results cannot reorder the complete PRIMARY lists for Movies, Series or Anime.
- Keep tests proving automatic BACKUP promotion/ranking works as intended without changing PRIMARY or manually pinned BACKUP order.
- Keep a test proving three same-engine sources can be active at once in the global scan.
- Test that all supported execution engines can use the three scan slots.
- Test that playback and download use the same scan mechanism, source ordering and concurrency budget.
- Test stable source/result positions in Check Server Status under deliberately out-of-order completion.
- Test one visible row per resolution, exact link-size-token association and stable host selection.
- Test size-estimation API failures, missing tokens and mismatched/expired tokens remain safely unknown rather than showing a wrong size.
- Test partial playback's verified contiguous prefix and cache-only behavior before exposing it to users.
- Any future change to these invariants requires a direct user request and tests recording the newly authorized behavior.

## Clarification from the project owner

BACKUP automatic management is an intentional project feature. The guardrail protects PRIMARY from automatic changes; it does not disable the BACKUP recovery system. Automatic BACKUP additions and ranking remain allowed under the sustained real-playback verification rules, while manually configured BACKUP entries keep their pinned positions.
