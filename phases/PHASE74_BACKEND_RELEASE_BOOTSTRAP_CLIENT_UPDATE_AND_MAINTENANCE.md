# Phase 74 — Backend release bootstrap, client policy and maintenance gate

**Date:** 28 December 2026  
**Repository:** `m5ham3ds/RAVEN23` — `main`  
**Companion backend phase:** Backend Phase 20.  
**Status:** Source + automated CI accepted on app main `3cadeac`; deployed API and physical-device acceptance pending.

## Implemented

- Laravel Dio requests carry installed build, semantic version and Android / Android TV platform headers. Public catalogue requests do not receive app-version metadata.
- Sparse bootstrap updates merge into the last validated snapshot or legacy preferences during first cutover, preserving existing branding, source URLs, banners and theme settings.
- Latest build drives the optional update notice independently from minimum supported build.
- Mandatory update gating compares the installed build with the effective minimum supported build.
- Phone and TV update gates use the same mandatory threshold.
- Maintenance settings from public bootstrap block the complete phone / TV app shell and show the administrator's public message. Bootstrap stays reachable while maintenance is active.

## Tests

Added regressions for sparse bootstrap preservation, Laravel version headers, optional-versus-mandatory build thresholds and maintenance screen transitions.

## Acceptance boundary

The source change does not deploy the backend, distribute an APK or prove physical-device behavior. Verify it against the deployed API and phone/TV packages before activating the policy for users.


## Automated acceptance — 29 December 2026

Current app main `3cadeac2757f9be48cd84e63cf58270b984a931c` passed:
- Android Release APK workflow [#52430935457](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935457): SUCCESS; 0 failed/skipped steps.
- Flutter-to-Laravel HTTP Integration [#52430935235](https://github.com/m5ham3ds/RAVEN23/actions/runs/52430935235): SUCCESS against the current Backend main with per-run disposable PostgreSQL and a local Laravel HTTP server.
- Flutter focused regression suite: **736 tests passed across 89 test files**; Analyze completed successfully (76 info-level notices, no errors).
- Android focused contracts: **57 passed** (3 Mihon ABI + 54 offline download/Media3); 0 failures, errors or skipped cases.
- ARM64 Release APK build, APK audit, package verification and signer verification: SUCCESS.

APK evidence: artifact `18108065852`, `47,534,521` bytes (45.33 MiB), application ID `com.m5ham3ds.raven23`, native ABI `arm64-v8a` only, signer SHA-1 `5f5910d24c0328b2ae71ab4ec4c24340fd961610`, SHA-256 `2a80b64036f2772741207d9ae1eaf9c1e98ccb81e9ff144f751ac514992c9f4f`.

**Acceptance boundary:** these are automated source/build/contract results. They do not verify the remote Google Cloud OAuth registration, deployed Render API behavior, actual phone/TV update prompts, physical uninstall/reinstall fingerprint persistence, real progressive export while downloading, or retry on the user's phone. No Render deploy, published release, production setting, or real device block was performed.


## Phase14B public snapshot compatibility gate — 29 December 2026

A client regression now consumes the exact allowlisted public snapshot shape produced by Backend Phase14B: features, branding, updates, public network values, ad display settings, banner display metadata, seasonal-theme schema v2 and maintenance state. It verifies that the private TMDB credential and internal Backend URL remain absent, that the DTO defaults the missing TMDB key safely, and that the complete validated payload survives a process restart with ETag 304 and a later offline read.

This is a client contract test only. It does not enable the migration flag, remove Firebase support, publish a production snapshot, or claim Android TV / physical-device rollout acceptance. Run the app Android CI and Laravel HTTP integration against the corresponding Backend commit before accepting the contract.


## Phase65A / Phase74 client CI acceptance — 30 December 2026

**App source commit:** `e6c6e7dba1c5fd26e43dbe324d52c9370cfa3d93`.

- Android Release build run [52623098351](https://github.com/m5ham3ds/RAVEN23/actions/runs/52623098351): success.
- Laravel HTTP E2E run [52623098636](https://github.com/m5ham3ds/RAVEN23/actions/runs/52623098636): success against the Backend's versioned public bootstrap contract.
- Flutter pre-build suite: **792 passed**, across 96 selected test files.
- Flutter analysis: no errors and no warnings; 76 info-level notices and two deprecated-method notices.
- Focused Android JUnit suite: **60 passed**, zero failures/errors/skips across six classes (Mihon ABI, Media3/download-store/player contract, partial MP4, cache waiting, growing export callback and offline export journal).
- APK size/ABI audit: **47,692,653 bytes (45.48 MiB)**, app ID `com.m5ham3ds.raven23`, version `4.4.0`, versionCode `12`, native ABI `arm64-v8a` only.
- APK SHA-256: `74990ada5bba0324115bce415d2e1c6290900cc183cb5d02ac5675888c780d00`.
- CI development signer SHA-1: `5f5910d24c0328b2ae71ab4ec4c24340fd961610`. This is the persistent CI development signing identity, not the production distribution key.
- The new client contract regression verifies the public snapshot survives a fresh HTTP 200, repository recreation/process restart with ETag 304, and a subsequent offline read; secret TMDB key and internal Backend URL remain absent.
- Build diagnostics include known localization-key warnings (145 additional unique warning messages), the Gradle file-watcher notice `Already watching path`, and Kotlin metadata 2.3.0 versus a 2.2.0 parser ceiling. These did not fail analysis, tests, APK assembly, audit or signing.

**Cutover boundary:** `MigrationFlags.config` remains `false`. Passing this client contract and APK CI does not publish or activate a production config snapshot. Physical-device install/playback and Android TV cold-start/offline acceptance remain pending. The app configuration source migration is therefore still not accepted for production rollout. No Render deploy, production database migration, active config publication or production setting change occurred.
