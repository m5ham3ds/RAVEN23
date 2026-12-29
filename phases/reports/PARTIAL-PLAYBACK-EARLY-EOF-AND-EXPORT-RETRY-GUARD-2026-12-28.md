# Partial offline export: cache-span EOF and repeated-start repair

Date: 28 December 2026  
Repository: `m5ham3ds/RAVEN23`  
Branch: `main`  
Baseline: `bfdbad9ea7753a472117c7789538f05994abbd43`

## Reproduced root cause

The cache-only wrapper treated the positive length returned by the underlying `CacheDataSource.open()` as the end of the entire media resource. In this download path that length can describe only the currently cached contiguous span. Once the Transformer consumed that span, `resolvedEndPosition` made the wrapper return EOF even though Media3 still reported `STATE_DOWNLOADING` and further spans were expected.

The Transformer then emitted `onCompleted` for a prefix rather than the full source. That callback could release the export job, and the Activity bridge removed its automatic-export latch. Subsequent DownloadManager progress events or a Play tap could therefore submit another export, which deleted/recreated the staging generation and started processing from the beginning.

## Correction

- The cache wrapper now treats only the caller's finite `DataSpec.length` as the requested boundary. The length returned by opening a cache span is not interpreted as source EOF.
- Open-ended cache requests remain open-ended. When a cache span ends while Media3 is still downloading, the wrapper waits at the current unread byte and reopens the cache source at that same offset. It never uses an upstream/network source.
- The idle-gap timeout resets after every successfully read chunk; long-running downloads are not timed out merely because total export time exceeded the gap timeout.
- A Transformer completion is not allowed to finalize or mark an export ready until the authoritative Media3 download state is `STATE_COMPLETED`.
- If an unexpected early Transformer EOF still occurs, the same export job remains open and the verified partial file stays playable. Only after the real download-completed event may a final, full-cache generation run.
- The Activity bridge latches automatic export per download for its lifetime. Repeated DownloadManager progress callbacks no longer schedule a new export from byte zero.
- READY is not reported until full-media validation succeeds and the export validation marker is written and verified. Pressing Play on an already validated final file reuses that file instead of starting the conversion again.
- Removed the second full-size recovery copy of the partial export. There is one growing MP4 staging file alongside the Media3 cache; an abandoned staging file after a process death is rebuilt from that persistent cache.

## Regression tests

- A cache data source returns a known positive length for each individual cache span while the whole video remains longer; the wrapper must still read all subsequent ranges.
- The finalization policy rejects DOWNLOADING, QUEUED, STOPPED and RESTARTING, and accepts only COMPLETED.
- The focused Android CI expected-case inventory includes both new regression cases, so a green Gradle task cannot pass by skipping them.

## Acceptance boundary

This is a source-level correction pending the new Android CI run. It does not claim physical-device acceptance until testing confirms that a download started at the first cached media data continues exporting without a second generation, and that the only completed/100% state occurs after the full source is downloaded and validated.


## Automated acceptance — 29 December 2026

Current app main `3cadeac2757f9be48cd84e63cf58270b984a931c` passed:
- Android Release APK workflow [#52430935457](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935457): SUCCESS; 0 failed/skipped steps.
- Flutter-to-Laravel HTTP Integration [#52430935235](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935235): SUCCESS against the current Backend main with per-run disposable PostgreSQL and a local Laravel HTTP server.
- Flutter focused regression suite: **736 tests passed across 89 test files**; Analyze completed successfully (76 info-level notices, no errors).
- Android focused contracts: **57 passed** (3 Mihon ABI + 54 offline download/Media3); 0 failures, errors or skipped cases.
- ARM64 Release APK build, APK audit, package verification and signer verification: SUCCESS.

APK evidence: artifact `18108065852`, `47,534,521` bytes (45.33 MiB), application ID `com.m5ham3ds.raven23`, native ABI `arm64-v8a` only, signer SHA-1 `5f5910d24c0328b2ae71ab4ec4c24340fd961610`, SHA-256 `2a80b64036f2772741207d9ae1eaf9c1e98ccb81e9ff144f751ac514992c9f4f`.

**Acceptance boundary:** these are automated source/build/contract results. They do not verify the remote Google Cloud OAuth registration, deployed Render API behavior, actual phone/TV update prompts, physical uninstall/reinstall fingerprint persistence, real progressive export while downloading, or retry on the user's phone. No Render deploy, published release, production setting, or real device block was performed.
