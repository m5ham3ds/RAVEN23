# Continue Watching detail actions and quick-download menus

Date: 28 December 2026  
Repository: `m5ham3ds/RAVEN23`  
Branch: `main`  
Feature commit: `6f0a601ba887cb01771c844f87362c27eba5c62d`  
Current code head: `3662ab81b117d54330b9608f231dad8f01b4a126`

## Reported issues

- A title in Continue Watching opened its detail page, but the Play and Download actions could be absent.
- The general long-press title sheet had no Download action below “Save to a list”.
- The Continue Watching long-press sheet had no Download action below Resume.

## Root cause and implementation

### Watched-title detail actions

Movie entries built from Continue Watching retain the release year as a year-only string such as `2024`. That string is not a complete ISO-8601 calendar date, so `DateTime.tryParse` returns null. The detail-page availability guard previously used that parse result without considering the fact that the title was already in watch history.

The movie Play and Download visibility checks now account for a matching, non-deleted watch-history record. A watched title remains actionable even when its source record has only the release year. The year-only case is covered by a regression test that confirms Resume and Download remain visible.

The detail page now also displays a Download action for series. It uses the existing episode resolver, resumable episode / up-next selection and TV download loader, rather than creating a separate download implementation.

### General title long-press sheet

A Download action is inserted directly after “Save to a list”. It uses the existing `PlaybackAction` busy/duplicate-tap guard and delegates to `MobilePlayback.download`.

### Continue Watching long-press sheet

A Download action is inserted immediately below Resume. It appears before the existing series Episodes action and Details action. The existing Remove from Continue Watching action remains unchanged.

### Shared download pipeline

`MobilePlayback.download` reuses the established movie and series playback loaders with their download mode enabled. It carries the existing watch-progress / next-episode context, applies the current download feature flag, handles completed or active local downloads, closes the originating sheet at the appropriate point, and reports successful queueing when the loader returns success.

No separate provider-resolution, quality-selection, subtitle or offline-file path was introduced. Existing source order and PRIMARY/BACKUP priority are not changed.

## Tests added or extended

- `test/title_details_screen_test.dart`
  - Adds a watched movie with `releaseDate: '2024'` and a partial progress record.
  - Confirms that the year-only string is rejected by `DateTime.tryParse` but the detail page still exposes Resume and Download due to watch history.
  - Adds an assertion that a series detail page exposes Download.
- `test/mobile_quick_action_sheets_test.dart`
  - Confirms Download is below “Save to a list” in the general title sheet.
  - Confirms Download is below Resume and before Details in the Continue Watching sheet.
  - Confirms Details and Remove from Continue Watching remain present.
- The new test files are included in the Android CI focused Flutter test list.

## CI status

CI is being tracked against code head `3662ab81b117d54330b9608f231dad8f01b4a126`.

| Gate | Result at report time |
|---|---|
| Scoped Dart formatting | Passed |
| Flutter Analyze | Passed |
| Focused Flutter pre-build suite, including the new regression tests | Passed |
| Gradle Wrapper generation | Passed |
| Flutter client to Laravel HTTP E2E | Passed — run `52187719256` |
| Android ABI and offline-download contract tests | Running — run `52187719375` |
| ARM64 APK build | Not reached / not confirmed |
| APK size and ABI audit | Not reached / not confirmed |
| APK artifact upload | Not reached / not confirmed |

A previous CI attempt against the first feature commit exposed a nullable `OfflineDownload?` passed to `OfflinePlayerScreen`; this was corrected in the follow-up commit before the successful Analyze and Flutter test gates on the current head.

## Scope and acceptance boundary

- Only the RAVEN23 app repository was changed.
- No backend source, production database, Render settings, secrets, deployment or RAVEN23-PLAYER files were changed.
- Tests prove UI visibility, action ordering, and that actions call the shared download path. They do not prove that a specific external provider returns a downloadable link for every media title.
- Do not treat this as a device-verified release until the current Android ABI gate and ARM64 APK build/audit complete, then install and verify the actions on the phone.
