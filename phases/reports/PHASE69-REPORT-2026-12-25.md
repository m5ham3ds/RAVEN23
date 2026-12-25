# PHASE69 report — Portable Manga binding restore

Date: 25 December 2026  
Repository: `m5ham3ds/RAVEN23`  
Branch: `main`

## Evidence

The account-state payload already contained portable Manga bindings and `applyAccountState()` persisted them under `_cloudBindingsKey`. However, the UI's `bindingFor()` read only `_bindingsKey`, the local installation mapping with its numeric Mihon source ID. A second installation therefore could not reuse the stored cloud hint. We also confirmed `setRead()` wrote a different key shape from `saveProgress()`, making those chapter status changes difficult to match after account restore.

## Implemented

- Read-only portable binding hint lookup by AniList work ID.
- Local binding save/remove mirrors a safe hint into the current account's cloud collection.
- New installs prioritize the hinted source by name, but still require strict title matching; numeric source IDs are resolved locally.
- Mark-read state now uses the canonical portable progress identity.
- Added tests for owner-scoped hints and mark-read/export identity.

## Validation boundary

CI is pending on this commit. No claim is made that Manga has already restored on a physical second device or that account switching has been verified. Backend source was unchanged.
