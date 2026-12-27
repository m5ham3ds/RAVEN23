# Subtitle download, embedded tracks, and source catalog startup report

Date: 27 December 2026  
Repository: `m5ham3ds/RAVEN23`  
Branch: `main`  
Code head at report time: `2e5b73f0f1511f3a0e2bf0b82a7ef1a4d2951ee9`

## Reported symptoms

- External subtitle entries were discoverable, but applying a selected subtitle failed with a generic download-count message.
- Arabic preferred-subtitle auto-application stopped succeeding.
- English subtitle tracks supplied by the playback source were no longer visible in the player.
- The source-catalog startup banner appeared on every launch and was accompanied by repeated automatic repository refreshes.

## Changes made

### Source catalog startup

- `SourceRepositoryManager.sync()` now has an explicit `refreshIfStale` option. Existing cache-first playback behavior remains unchanged by default.
- `UnifiedSourceService.initializeForAppStartup()` reads the verified on-disk catalog first and skips network refresh when the configured repository snapshot is complete.
- A genuine cold or incomplete local catalog still performs the first automatic fetch.
- Explicit repository refresh continues to call the existing force-refresh path.
- `SourceCatalogBootstrapRuntime` checks local readiness before displaying the startup banner. A verified local catalog initializes silently.
- Existing source priority lanes are read after initialization; the startup path does not rebuild PRIMARY/BACKUP ordering.

### External subtitle download diagnostics

- The Laravel subtitle proxy client now reports only the HTTP status and a bounded allow-listed error code from the JSON response.
- The signed download URL is no longer attached to the download exception.
- The player snackbar now appends the safe HTTP/error-code hint when the provider proxy returns a recognized Laravel failure. Other failures retain the generic message.
- A dedicated test verifies status/code extraction and ensures signed URLs or unrelated error text are not exposed.

### Embedded provider subtitles

- The QuickJS result mapper already accepts each stream's `subtitles` array, including `url/file`, `language/lang`, `label`, headers, format, and default-selection fields.
- The legacy player adapter carries those tracks into `RegularSubtitleLinks`, which the movie/episode loader forwards to the player.
- Added a regression test that maps an English track through the QuickJS mapper and player adapter.
- The focused Android CI test list now explicitly includes this regression test.

## Production and backend checks

- The production Neon database contains `shared_subtitle_files`; migrations `2026_12_27_000031_create_shared_subtitle_files_table` and `2026_12_27_000032_add_language_to_shared_subtitle_files` are recorded as applied. Missing shared-cache schema is therefore not the current explanation.
- Render exposes the key names `OPENSUBTITLES_API_KEY`, `OPENSUBTITLES_USERNAME`, and `OPENSUBTITLES_PASSWORD`, but the read-only environment-variable audit does not reveal their values.
- Backend code requires all three non-empty values for authenticated OpenSubtitles downloads. Missing settings return `subtitle_provider_not_configured`; failed account authentication returns `subtitle_provider_authentication_failed`; an unavailable provider link can return `subtitle_download_unavailable`.
- The new app diagnostic will make the safe server code visible after installing the updated APK. The actual Render secret values and a real production subtitle-file download have not yet been verified.
- No backend source or Render environment variables were changed, and no Render deployment was triggered.

## Verification status at report time

- Flutter Analyze: passed.
- Scoped Dart formatting: passed.
- Focused Flutter pre-build suite on the preceding code head `a4e8759f48e6c1583e20ad157d972cb87df713e3`: passed. This suite included the embedded QuickJS subtitle handoff regression.
- Flutter-to-Laravel HTTP E2E on `2e5b73f0f1511f3a0e2bf0b82a7ef1a4d2951ee9`: passed (run 52175444252).
- Focused Flutter pre-build suite including the new safe snackbar diagnostic test: running on run 52175444301; no failure was reported at report time.
- Gradle Wrapper generation, focused Android/Kotlin tests, ARM64 APK build, APK size/ABI audit, and APK artifact upload: not yet confirmed complete.

## Acceptance boundary

The source-startup behavior is covered by local-cache/runtime regression tests, and the subtitle conversion and safe-diagnostic behavior are covered by focused tests. These tests do not by themselves prove that an individual live movie/episode provider returns an English subtitle track or that Render holds valid OpenSubtitles account credentials. Those two production checks remain separate from the CI code gates.
