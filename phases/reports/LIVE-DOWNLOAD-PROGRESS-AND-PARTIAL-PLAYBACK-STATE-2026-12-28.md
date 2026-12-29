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

The current source lineage passed Android workflow [#52430935457](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935457) and HTTP integration [#52430935235](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935235). The Android gate passed 736 Flutter tests across 89 files and 57 Android contract cases, then built and audited the ARM64 APK.

The player still obtains its media timeline from the growing MP4 exposed by the Android provider. CI does not prove live progress or seeking across cache gaps on the physical phone. Device acceptance must still verify: live progress while the Downloads page remains open; pause/resume without leaving the page; continued download while playback is open; seeking within available media; and continuation when later media fragments arrive.


## Automated acceptance — 29 December 2026

Current app main `3cadeac2757f9be48cd84e63cf58270b984a931c` passed:
- Android Release APK workflow [#52430935457](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935457): SUCCESS; 0 failed/skipped steps.
- Flutter-to-Laravel HTTP Integration [#52430935235](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935235): SUCCESS against the current Backend main with per-run disposable PostgreSQL and a local Laravel HTTP server.
- Flutter focused regression suite: **736 tests passed across 89 test files**; Analyze completed successfully (76 info-level notices, no errors).
- Android focused contracts: **57 passed** (3 Mihon ABI + 54 offline download/Media3); 0 failures, errors or skipped cases.
- ARM64 Release APK build, APK audit, package verification and signer verification: SUCCESS.

APK evidence: artifact `18108065852`, `47,534,521` bytes (45.33 MiB), application ID `com.m5ham3ds.raven23`, native ABI `arm64-v8a` only, signer SHA-1 `5f5910d24c0328b2ae71ab4ec4c24340fd961610`, SHA-256 `2a80b64036f2772741207d9ae1eaf9c1e98ccb81e9ff144f751ac514992c9f4f`.

**Acceptance boundary:** these are automated source/build/contract results. They do not verify the remote Google Cloud OAuth registration, deployed Render API behavior, actual phone/TV update prompts, physical uninstall/reinstall fingerprint persistence, real progressive export while downloading, or retry on the user's phone. No Render deploy, published release, production setting, or real device block was performed.
