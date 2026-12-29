# Phase 22 — Android stable device fingerprint client

**Date:** 28 December 2026  
**Repository:** `m5ham3ds/RAVEN23` — `main`  
**Backend contract:** optional `device_fingerprint` (64 lowercase hexadecimal characters), implemented in Backend Phase22.  
**Status:** Source + Android CI accepted on app main `3cadeac`; physical reinstall acceptance pending.

## Implemented

- The existing persisted installation UUID remains the primary `device_id`; it is not regenerated or migrated.
- A new Android MethodChannel `raven23/device_identity` reads `Settings.Secure.ANDROID_ID` only in native code.
- Native code computes a namespaced SHA-256 value and returns only that digest to Dart. The raw Android ID never reaches Flutter preferences, Laravel, logs or analytics.
- Dart includes the optional digest as `device_fingerprint` only on Android and only when it is exactly 64 lowercase hexadecimal characters.
- If Android ID is unavailable or native hashing fails, existing UUID-only registration continues to work.
- The MethodChannel is registered on every Activity attachment, including the retained FlutterEngine path, and cleaned up with the Activity channels.

## Tests and acceptance

Flutter tests cover stable digest payload inclusion and omission of invalid digest values while preserving the UUID path. Android CI must pass format, analyze, tests, ABI/offline contract suite, ARM64 APK build and package audit before accepting this phase. Physical reinstall behavior still requires device-level verification; CI proves only the synthetic alias behavior.


## Automated acceptance — 29 December 2026

Current app main `3cadeac2757f9be48cd84e63cf58270b984a931c` passed:
- Android Release APK workflow [#52430935457](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935457): SUCCESS; 0 failed/skipped steps.
- Flutter-to-Laravel HTTP Integration [#52430935235](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935235): SUCCESS against the current Backend main with per-run disposable PostgreSQL and a local Laravel HTTP server.
- Flutter focused regression suite: **736 tests passed across 89 test files**; Analyze completed successfully (76 info-level notices, no errors).
- Android focused contracts: **57 passed** (3 Mihon ABI + 54 offline download/Media3); 0 failures, errors or skipped cases.
- ARM64 Release APK build, APK audit, package verification and signer verification: SUCCESS.

APK evidence: artifact `18108065852`, `47,534,521` bytes (45.33 MiB), application ID `com.m5ham3ds.raven23`, native ABI `arm64-v8a` only, signer SHA-1 `5f5910d24c0328b2ae71ab4ec4c24340fd961610`, SHA-256 `2a80b64036f2772741207d9ae1eaf9c1e98ccb81e9ff144f751ac514992c9f4f`.

**Acceptance boundary:** these are automated source/build/contract results. They do not verify the remote Google Cloud OAuth registration, deployed Render API behavior, actual phone/TV update prompts, physical uninstall/reinstall fingerprint persistence, real progressive export while downloading, or retry on the user's phone. No Render deploy, published release, production setting, or real device block was performed.
