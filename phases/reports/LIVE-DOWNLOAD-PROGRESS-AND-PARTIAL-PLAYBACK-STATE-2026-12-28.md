# Live download progress and partial-playback completion gate

Date: 2026-12-28  
Base: `52b68ccbd1a55b364e339315abc582b0afb553cc`  
Implementation branch: `main`

## Confirmed causes

1. The Flutter event bridge emitted a snapshot every 750 ms, but the store populated that snapshot exclusively from `DefaultDownloadIndex` (SQLite). Media3 does not send listener callbacks for byte-level progress changes. The UI therefore repeatedly received persisted values instead of the live in-memory values from `DownloadManager`.
2. The same stale lookup was used by `CacheWaitingDataSource` to determine the download state. A pause/resume transition could therefore be hidden from readers until the index caught up.
3. The player completion fallback and native `finished` event accepted the duration reported by a growing partial MP4 as the end of the whole offline download.

## Changes

- Added an immutable, volatile snapshot sourced from `DownloadManager.currentDownloads`, refreshed on `DownloadManager.applicationLooper`.
- Merge live rows over persisted rows, retaining completed and failed rows from the index (which are not part of `currentDownloads`).
- Use the same live snapshot for both `getDownloads()` and `getDownload(id)`, so Flutter UI and cache-wait state checks observe the same progress/state.
- Update/remove snapshot rows on Media3 listener state changes and publish the first event only after obtaining a live snapshot.
- Gate native and position-based offline playback completion until the source download is actually in `completed` state. This prevents a short partial-prefix duration from being accepted as completion or triggering next-episode logic.

## Regression coverage

- Kotlin: live snapshot bytes/percentage override persisted active rows while terminal rows remain visible.
- Dart: a partial offline download cannot be reported as playback completion; completed offline and online playback retain their completion behavior.
- Android workflow's exact expected-test inventory includes the new Kotlin regression.

## Verification boundary

A fresh CI run is required for the final `main` head. No new APK or green build is claimed in this report until that run finishes.

The player still obtains its media timeline from the growing MP4 exposed by the Android provider. The completion gate fixes false end-of-video handling, but this source-level change alone does not prove seeking beyond the currently exported prefix or across a cache gap on a physical device. Device acceptance must verify: live progress while the Downloads page remains open; pause/resume without leaving the page; continued download while playback is open; seeking within available media; and continuation when later media fragments arrive.
