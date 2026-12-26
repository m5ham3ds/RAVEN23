# PHASE72 — Playback source lock and exact rendition selection

- Date: 26 December 2026
- Repository: `m5ham3ds/RAVEN23`
- Branch: `main`
- Status: GitHub Actions CI passed on main commit a8c812207cd2666bc2b410016c8fd5b458080eca; physical-device playback and actual-download acceptance remain open.

## User-visible defects

1. Playback could start on one server, then stop/reinitialize after the app-owned Auto quality sample selected a higher rendition from another provider/server.
2. The startup Auto catalogue considered resolutions from other sources when the active source exposed only one fixed quality. A 720p active stream could therefore be replaced by a different server's 1080p link after playback had already begun.
3. The stream recovery callback could automatically replace the current URL with another link, refresh the provider, or move to another provider after a playback error.
4. HLS/DASH downloads passed the selected resolution as a maximum-height ceiling. Media3 could legally choose a lower rendition while the download remained labelled with the higher selected quality.

## Playback contract after this phase

- The first app-owned Auto decision is limited to the exact active source identity: provider bucket, source key and stream URL. It can select a concrete native rendition exposed by that active adaptive stream, but it cannot choose a different catalogue provider or call a source-switch operation.
- Background provider and manifest discovery remains catalogue-only. A new 1080p result from another server cannot alter the active source.
- The one-time startup measurement may pin a single active-stream rendition. The pin is applied only to the active BetterPlayer track group and leaves the stream URL unchanged. If the transfer counter is unavailable, the player uses a deterministic rendition from that same active stream after a bounded wait; it never searches another provider.
- When the user has an explicit saved resolution instead of Auto, the initial player setup also waits for late adaptive tracks and pins that exact resolution (or the existing deterministic in-source fallback) rather than leaving the provider's Auto mode active. A source that cannot expose selectable renditions is paused with an explanation.
- Manual quality/source selection cancels any pending or in-flight startup Auto generation before changing the active stream. A stale Auto callback cannot overwrite the user's new choice.
- Manual quality selection continues to resolve the exact catalogue row's provider/source key, URL, headers and format. Every HLS/DASH URL is treated as potentially adaptive even when the provider labels it with a concrete height such as `1080p`; the player waits for the exact requested native height and does not trust that label alone. If the manifest does not expose it, the action fails closed instead of selecting another quality.
- A manual server change cancels the old Auto generation and pins the previously selected (or configured) height on the new adaptive source when available. If that height is absent, a deterministic rendition from that new source is pinned; no second provider/server is consulted. If the new adaptive source does not expose any selectable native tracks, playback is paused with an explanation instead of leaving the provider's Auto mode active.
- Playback recovery no longer replaces the failed stream, selects another link, or hops providers automatically. It reports the blocked automatic switch and returns control to the viewer. The user can choose another server or quality explicitly.
- HLS/DASH links marked Auto/Master are recognized even before manifest scanning has completed. The startup policy waits for native renditions; if none become available within the bounded window, it pauses that source rather than accepting server-owned adaptive selection.

## Exact offline quality contract

- `OfflineDownloadRequest.selectedVideoHeight` is now separate from the legacy `maxVideoHeight` field and is passed from the exact quality-catalogue row by all five download entry points: the in-player action, unified and legacy movie downloads, and unified and legacy episode downloads.
- The Android Media3 path parses that value and creates a `TrackSelectionOverride` for the exact supported video rendition in every HLS/DASH period.
- The selected video height is verified after the override and again after source-identity restoration. If the exact rendition is missing or cannot be selected, preparation fails with an explicit error rather than downloading a lower track.
- The selected height is retained in native download metadata and used with the existing source/track identity during signed-link renewal. A renewed manifest that no longer contains the selected rendition cannot silently downgrade the saved request.
- Fixed progressive links continue downloading the exact URL selected in the catalogue. The explicit Media3 rendition override applies to adaptive HLS/DASH manifests.

## Implementation and regression coverage

- `PlaybackQualityCatalog.forActiveSource` filters startup Auto candidates using the active provider, source key and URL.
- `test/quality_catalog_test.dart` covers an active 720p source while another server advertises 1080p; startup Auto sees only the active 720p candidate. It also verifies that a concrete-quality HLS manifest still requires exact native track selection.
- `player.dart` no longer has an automatic next-link/provider failover loop in the stream recovery callback. It cancels pending Auto work on manual source/quality changes and pins adaptive quality after a manual source change.
- `DownloadVideoTracks.kt` adds exact rendition discovery and override creation.
- `StreamDownloadStore.kt` applies and verifies exact video overrides without dropping the selected audio override.
- `StreamDownloadStorePlayerContractTest.kt` asserts exact 1080p selection and failure when only 720p/480p are available.
- `test/offline_download_test.dart` asserts that the exact selected video height is serialized into the offline request. The movie and TV loaders now forward the same exact height in both unified and legacy download paths.
- `.github/workflows/android-ci.yml` requires the new exact-resolution Android test methods to appear in the test results.

## Superseded PHASE63.30 behavior

PHASE63.30 previously allowed the first app-owned Auto pass to switch to a concrete quality URL from a different server when the active server exposed only one fixed quality. This was the direct cause of the delayed source restart described in the user's report. PHASE72 supersedes that cross-server Auto behavior. PHASE63.30's catalogue, provider Auto-row filtering, and bounded manifest discovery remain in effect.

## Validation and acceptance

| Gate | Status |
|---|---|
| Active-source-only startup quality regression | **Passed** in the focused Flutter suite |
| Exact offline request payload regression | **Passed** in the focused Flutter suite |
| Media3 exact HLS/DASH rendition contract tests | **Passed** — 24 offline-download/Media3 cases |
| Flutter formatter and analyzer | **Passed** |
| Focused Flutter regression suite | **Passed** — 697 tests |
| Android unit tests and ARM64 APK build | **Passed** — 27 Android contract cases and Release APK |
| Runtime movie/series/anime playback without source switching | Physical-device test required |
| Manual cross-server quality selection | Physical-device test required |
| Actual downloaded HLS/DASH rendition compared with selected label | Physical-device test required |
| Error recovery leaves source unchanged | Physical-device test required |

All automated PHASE72 CI gates passed. Physical-device acceptance remains open until playback stays on the selected source, manual cross-server quality selection works, error recovery leaves the source unchanged, and the downloaded HLS/DASH file is verified to contain the selected rendition. No physical-device pass is claimed by CI alone.


## CI evidence — 26 December 2026

- Android APK workflow: https://github.com/m5ham3ds/RAVEN23/actions/runs/51990411057 — success.
- Flutter-to-Laravel HTTP E2E: https://github.com/m5ham3ds/RAVEN23/actions/runs/51990411015 — success.
- Android focused Gradle task: BUILD SUCCESSFUL; 27 cases (3 Mihon ABI + 24 Media3/offline-download), 0 failures, 0 errors, 0 skipped.
- Release APK: 47,502,089 bytes (45.30 MiB), application ID com.m5ham3ds.raven23, native ABI arm64-v8a only (6 native libraries).
- GitHub Actions artifact ID: 17929335403 (RAVEN23-apk).
- APK SHA-256: 70ba1adfc8d76da85958e2580808f29c706dc765dcc7c1b22f9f2f62567812a3.
