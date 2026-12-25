# PHASE68 — Playback source discovery and account-state sync safety

- Date: 25 December 2026
- Repository: `m5ham3ds/RAVEN23`
- Branch: `main`
- Status: implementation authored; CI validation pending; device acceptance open.

## Scope

Address the playback loader stall reported after the account-sync integration and prevent account-state synchronization from falsely marking conflicted local data as uploaded.

## Confirmed findings

1. Movie and TV playback awaited repository discovery before publishing the provider list. The process-local catalogue is empty after app restart, even when verified repository revisions already exist on disk.
2. Playback fetched the ordered repository source set, then fetched it a second time to calculate the VixSrc insertion point. These calls were sequential and both could wait on remote repository refresh.
3. `AccountStateSyncEngine` allowed four optimistic-lock conflicts to exhaust the loop and then still applied the pending merge and advanced the local base/revision. This could mark changes as synchronized even though no write was accepted by Laravel.

## Implementation

- Added a cache-first repository sync path for playback. It restores the newest verified local repository revision (or the exact pinned/rollback revision) before starting background refresh.
- Cache-first playback gives a cold network refresh a short bounded head start; a slow or unavailable repository no longer holds the source-loading screen indefinitely.
- Repository management screens retain the existing full-refresh behavior. Explicit repository refresh and force-refresh semantics remain intact.
- Movie and TV loaders now obtain installed sources and the VixSrc PRIMARY insertion slot from one immutable ordered snapshot. PRIMARY/BACKUP ordering, manual choices, engine concurrency, quality targets and stream selection policy are unchanged.
- Account-state sync now requires a confirmed convergence or accepted write before applying the merged document and advancing revision/base markers. Exhausted conflicts raise an error and preserve the previous local base.
- Added regression tests for disk-cache-first playback with a deliberately blocked refresh and for exhausted account-state conflicts.

## Compatibility / safety

- No repository pins, installed-source settings, PRIMARY/BACKUP lists or source-priority keys are rewritten by this change.
- Existing repository revision integrity checks remain mandatory before a cached manifest is used.
- Existing local account data is not deleted or reset.
- No backend schema or endpoint changed in this phase.
- No playback URL, subtitle, download, cache, source execution or player presentation contract was changed.

## Validation

| Gate | Status |
|---|---|
| Targeted source-repository test | Pending CI |
| Account-state sync conflict regression test | Pending CI |
| Flutter analyze / app test inventory | Pending CI |
| ARM64 APK build and artifact audit | Pending CI |
| Backend CI | Existing `699330f` gates passed; backend code unchanged |
| Device playback smoke test | Not run in this environment |
| Same-account two-install restore and account switching | Not run; required before claiming full sync completion |

## Acceptance boundary

This phase does not claim the playback regression is fixed on a physical device or that all data domains now restore between devices. Acceptance requires CI success, installation of the new APK, an actual playback attempt, and the two-install/account-switch tests listed above.
