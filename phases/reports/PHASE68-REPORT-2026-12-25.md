# PHASE68 report — Playback discovery and account-state sync safety

Date: 25 December 2026  
App repository: `m5ham3ds/RAVEN23`  
Backend repository: `m5ham3ds/RAVEN23-BACKEND`  
Branch: `main`

## Baseline inspected

- App main before the change: `944430bc324e691e887a4e8dd4a78a6367c87637`.
- Backend main inspected: `699330f092e35a5260ca606ff6e5b797afa98ff5`.
- App Android APK workflow and Flutter-to-Laravel HTTP integration passed on the baseline.
- Backend Docker, Security, Authentication and Pint workflows passed on the baseline.
- Those CI results do not prove physical-device playback or cross-device restore.

## Regressions investigated

### Playback source loading

The player awaited `SourceRepositoryManager.sync()` through `orderedInstalledSourcesFor()` before publishing its provider list. The process-local catalogue is empty after app restart, so the first playback could block on multiple remote repository indexes even though verified revisions had been persisted locally. The loader then repeated the same repository/source ordering work to calculate VixSrc's insertion point.

The new path uses verified local revision snapshots first, launches stale refresh in the background, and computes the exact PRIMARY-based VixSrc position from the same ordered snapshot. Movie and TV use the same API. Explicit repository-management refresh remains synchronous.

### Account-state reconciliation

The app's account-state engine could leave the four-attempt conflict loop without a successful upload but still apply the merged document and advance its base/revision markers. The guard now refuses to advance those markers until the merge is already equal to the server snapshot or Laravel accepts a write.

The backend endpoint `POST /api/v1/sync/account-state` and its authenticated routes/validation were inspected. No backend code change was required for this client-side retry-state defect.

## Files changed

- `lib/video_providers/unified/source_repository_manager.dart`
- `lib/video_providers/unified/unified_source_service.dart`
- `lib/video_providers/provider_loader.dart`
- `lib/screens/movie/movie_video_loader.dart`
- `lib/screens/tv/tv_video_loader.dart`
- `lib/data/sync/account_state_sync_engine.dart`
- `test/video_providers/source_repository_manager_test.dart`
- `test/data/account_state_sync_engine_test.dart`
- `phases/PHASE68_PLAYBACK_DISCOVERY_AND_SYNC_SAFETY.md`
- `phases/reports/PHASE68-REPORT-2026-12-25.md`
- `phases/README_MASTER_IMPLEMENTATION.md`

## Verification still required

The commit's own CI must pass before the APK is accepted. After that, device checks must cover movie and episode playback, a slow/offline repository refresh, preservation of the exact source ordering, search-history/manga/preferences sync, same-account restore on a second install, and account switching. No local data was intentionally removed.
