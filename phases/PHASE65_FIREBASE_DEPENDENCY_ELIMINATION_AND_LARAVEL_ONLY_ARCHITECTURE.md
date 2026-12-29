# PHASE65 — Firebase Dependency Elimination & Laravel-Only Architecture

**Audit date:** 2026-12-06  
**Repository:** `m5ham3ds/RAVEN23`  
**Audited ref:** `main` @ `8ca50c40a9da619a77d31e039e5b18978afe3f52`  
**Status:** IN PROGRESS — source audit and cutover plan recorded; runtime removal has not started.  
**Branch policy:** `main` only. No branch is created by this phase.

## 1. Owner direction and scope

The owner has clarified that RAVEN23 must not depend on Firebase as an application platform. Laravel is the authoritative backend for accounts, sessions, user data, synchronization, configuration, hosted ads, billing, and server-owned announcements. Google Sign-In remains required, but it must be independent of Firebase SDKs and Firebase project configuration.

This directive supersedes the older retention decision recorded in `docs/flutter_laravel_migration_phases.md` on 2026-10-04 for Firebase Remote Config, Crashlytics, Analytics and Messaging. That historical decision is retained as an audit record; this phase is the newer implementation authority.

This phase does **not** authorize:
- deleting or clearing local user data, SQLite databases, preference journals, sync queues, or legacy owner namespaces;
- changing video providers, PRIMARY/BACKUP order, player behavior, downloads, subtitles, manga, or playback;
- selecting or enabling a real push provider while the Backend's provider-selection deferral remains active;
- changing Backend production data, Firebase Console settings, OAuth Console settings, DNS, or deployed services.

## 2. Baseline and CI evidence

- The audited `main` head is `8ca50c40a9da619a77d31e039e5b18978afe3f52`; the recursive repository tree contains 2,097 paths.
- GitHub reports `main` as the only branch.
- CI run [#355](https://github.com/m5ham3ds/RAVEN23/actions/runs/47239127429) completed successfully on `73d6befced77a36bd42e2f05120ff346bc477a92`.
- A commit comparison from `73d6bef` to the audited head `8ca50c40a9da619a77d31e039e5b18978afe3f52` reports **zero changed files**. Therefore #355 exercised the same source tree as the current head.
- The first attempt of [CI #356](https://github.com/m5ham3ds/RAVEN23/actions/runs/47240183622) passed Flutter analysis and the focused Flutter pre-build tests, then failed while Gradle resolved `org.robolectric:nativeruntime-dist-compat:1.0.16`: Maven Central returned HTTP 429 (Too Many Requests). This is dependency-host throttling, not a Dart/Android test assertion.
- The failed job was re-run to distinguish transient repository throttling from a reproducible failure. The re-run was still in progress when this audit entry was prepared; its final conclusion must be recorded separately and must not be inferred from the earlier attempt.

## 3. Confirmed application architecture

### Laravel-owned capabilities

The current app contains Laravel-oriented client repositories and service layers for the new account/backend architecture. These describe Flutter-side requests and models; they are not proof that every expected endpoint exists in the Backend. The cross-repository route audit below distinguishes the implemented server contract from client-only wrappers:

| Capability | Current client implementation |
|---|---|
| HTTP API and bearer sessions | `lib/data/sources/laravel_api.dart`, `lib/core/network/interceptors/auth_interceptor.dart` |
| Email/password, Google-token and guest auth | `lib/data/repositories/auth_repository.dart`, `lib/presentation/session/session_view_model.dart` |
| User profile/account operations | `AuthRepository` and `Raven23AuthService` |
| Bookmarks, recents, playlists and wellness sync | `lib/data/sync/laravel_sync_coordinator.dart` and repositories; each feature must be matched to the current Backend route inventory before claiming end-to-end availability |
| Hosted ads and events | `lib/data/repositories/ads_repository.dart` — client wrapper only; Backend inventory marks `ads` and event routes missing |
| Plus, entitlements and wallet | `lib/data/repositories/billing_repository.dart` — Backend has selected entitlement/wallet read contracts; client top-up/payment expectations are not all implemented server-side |
| Bootstrap settings DTO/repository | `lib/data/repositories/config_repository.dart`, `lib/presentation/config/bootstrap_view_model.dart` — client-side only; Backend `GET config/bootstrap` is missing |
| Scraping and stream extraction | `lib/video_providers/scraper_api.dart` |
| Analytics currently wired in app code | Mixpanel through `lib/services/analytics_service.dart` |

The application does not declare `cloud_firestore` in `pubspec.yaml`; the README's description of Cloud Firestore as the current bookmark-sync implementation is stale. Current bookmark and playback synchronization uses Laravel repositories and local stores.

### Firebase runtime is opt-in, not the default

`lib/core/config/app_runtime.dart` sets `ENABLE_FIREBASE` to false by default. Android startup only calls `Firebase.initializeApp()` and installs Crashlytics handlers when `AppRuntime.firebaseEnabled` is true. CI also builds with `ENABLE_FIREBASE=false`.

This means Firebase SDK declarations and Firebase-specific source files remain in the repository, but the normal runtime preset does not initialize them. Their presence must not be confused with the active account or sync backend.

### Backend contract verification — critical 65A blocker

The Flutter-side `ConfigRepository` and `BootstrapViewModel` are client implementations only; they do not prove that Laravel currently serves the endpoint. A fresh read-only review of `m5ham3ds/RAVEN23-BACKEND@8c7e32bc2cfd727c3f0b03565271300538d10f56` found:

- `routes/api.php` has no `GET /api/v1/config/bootstrap` route.
- Backend `phases/API_CONTRACT_INVENTORY.md` explicitly classifies `GET config/bootstrap` with ETag as **not implemented**.
- Backend `phases/FEATURE_MATRIX.md` classifies configuration bootstrap as client-only / backend missing.
- The inspected Backend tree has no configuration controller/model/migration or persisted runtime-settings subsystem, and `composer.json` has no Filament/admin-panel dependency.
- The application also expects separate `ads` and announcement endpoints that the Backend inventory classifies as missing; this phase does not claim those client repositories are active server capabilities.

Therefore 65A cannot safely be implemented by simply replacing `ConfigSourceController` with `RefreshController`: the app would call a missing route and fall back to local settings. A stable default Laravel URL is not a substitute for the missing runtime configuration contract or an operator-controlled way to publish configuration.

**Disposition:** 65A is **BLOCKED** pending a Backend configuration-bootstrap phase that defines the public settings schema, storage/source-of-truth, safe defaults, ETag/304 semantics, and approved operator publication workflow. Do not enable this client path, force the `config` migration flag, or fabricate a static response until that contract exists and passes Backend CI.

## 4. Firebase dependency inventory

| Dependency / path | Current role and finding | Required disposition |
|---|---|---|
| `firebase_core` | Gates `Firebase.initializeApp()`, background FCM initialization and Crashlytics setup in `lib/main.dart`. | Remove after all retained Firebase SDK paths are gone. |
| `firebase_auth` | Used by `LegacyFirebaseSession` and `FirebaseSessionBridge` to read a persisted 4.2-era Firebase user and ID token. It is not the current Laravel login implementation. | Do not delete until legacy identity/data migration has an explicit safe disposition. The Backend exchange endpoint is currently absent; see §6. |
| `firebase_remote_config` | Used by `FirebaseConfigSource`, `FirebaseConfigController`, and `FirebaseBackendConfigController`; it supplies a second config source and the optional backend-URL override. | Replace with Laravel bootstrap and a stable, deployment-configured API entry point; then remove the Firebase config source/controllers. |
| `firebase_crashlytics` | Removed in 65D together with `GoogleErrorReporting`, its dedicated test, and the conditional Android Crashlytics Gradle plugin. | No replacement crash-reporting destination is added; Flutter's normal error handling remains in place. |
| `firebase_messaging` | Used by `SdkPushMessagingClient` as the FCM implementation. | Remove direct FCM use. Push delivery remains disabled unless/until a provider is explicitly selected under the Backend decision policy. |
| `firebase_analytics` | Removed in 65D: no Flutter source import or app initialization was present; the active app analytics wrapper remains Mixpanel. | Retain Mixpanel only; no Firebase Analytics event export or replacement telemetry is introduced. |
| `lib/core/config/legacy_firebase_options.dart` | Temporary explicit `FirebaseOptions` used only by opt-in legacy Firebase session/config/push adapters while old-account migration and push separation remain open. It is not used for Google Sign-In. | Remove together with `firebase_core`, legacy auth/config/messaging adapters after 65C/65F acceptance. |
| `android/app/google-services.json` | Removed in 65E. Its public Google OAuth package/fingerprint/Web client fields moved to `android/google-oauth-clients.json`; temporary Firebase-only app options are retained separately for old-session compatibility. | Keep OAuth metadata independent; delete the temporary legacy Firebase options only after 65C/65F retire the dependent Firebase adapters. |
| Google Services / Crashlytics Gradle plugins | Both Crashlytics and Google Services plugin IDs/classpaths/app application are removed in 65D/65E. Google Sign-In certificate validation now uses the independent OAuth metadata contract. | No Firebase or Google Services Gradle plugin is required for the Android build. |
| Firebase-specific tests and docs | Firebase bridge/config controller tests, test fakes, Remote Config guide, and older migration decisions remain. | Preserve historical decisions; retire or replace executable tests and update current README/setup documentation when the corresponding code is removed. |

## 5. Google Sign-In must remain independent

The current sign-in path is not Firebase Authentication:

1. `PlatformGoogleIdentityClient` uses the `google_sign_in` package and obtains a Google ID token.
2. `AuthRepository.signInWithGoogle()` sends that ID token to Laravel's `POST auth/google`.
3. Backend `AuthController::google()` validates the token through `GoogleIdTokenVerifier` and issues a Laravel Sanctum session.

The Android OAuth package ID, accepted signing-certificate SHA-1 fingerprints and Web OAuth server client ID now live in `android/google-oauth-clients.json`, independent of Firebase. `scripts/verify_google_oauth_metadata.py` validates that contract against the real `applicationId` in Gradle and the Dart `GoogleSignIn.serverClientId`; it checks both the CI keystore before building and the actual APK signer after building. Its Python unit tests run in the Android workflow. The Google Services Gradle plugin and `android/app/google-services.json` have been removed.

The old Firebase session bridge, Remote Config compatibility and FCM adapter are not being silently deleted in this subphase. Their opt-in Android initialization now passes explicit values through `LegacyFirebaseOptions`, so the transitional legacy path remains independent of Google Services Gradle resource generation. This file is temporary and must be removed only after the Phase12A/65C legacy identity disposition and 65B/65F Firebase-service retirements are accepted.

Retain:
- `google_sign_in` and `GoogleIdentityClient`;
- the Laravel `auth/google` contract;
- the backend Google token verifier and configured Web OAuth client ID;
- Google Play services / ML Kit dependencies used by manga OCR and translation. Those are not Firebase SDK dependencies and must not be removed as collateral cleanup.

## 6. Blocking compatibility and data-preservation findings

### Legacy Firebase account exchange is not implemented end-to-end

The Flutter app still contains:
- `AuthRepository.exchangeFirebaseSession()`, which calls `auth/firebase/exchange`;
- `FirebaseSessionBridge`, which reads the legacy Firebase session and then re-keys local ownership from `user:<firebase uid>` to `user:<laravel id>`;
- `LaravelSyncCoordinator.rekeyLocalOwner()`, which contains the local transfer safeguards.

However, the current Backend `routes/api.php` exposes Laravel email/password, Google and guest auth routes, but **does not expose `POST /auth/firebase/exchange`**. The Backend's `phases/PHASE-12A-FIREBASE-SESSION-EXCHANGE-CONTRACT.md` explicitly marks the exchange route, verifier, identity mapping and tests as design-only/not implemented. Its Google ID-token verifier must not be reused as a Firebase Secure Token verifier.

Therefore:
- the Flutter Firebase bridge is not evidence of a working Backend migration path;
- the old Firebase UID → Laravel owner mapping is not accepted as complete;
- no local owner namespace, journal, playlist, bookmark or sync queue may be deleted as part of Firebase cleanup;
- Phase12A must decide whether an actual legacy cohort exists and whether the supported outcome is a validated exchange, an owner-approved alternative account recovery path, or a documented no-legacy-cohort retirement;
- email/password or Google sign-in must never silently claim a different account's local/remote data based only on an email match.

The Laravel Backend's existing email/password login uses its normal password hash check, and Google login uses Google's ID token. Neither observation by itself proves that every historic Firebase account or its old local data has been migrated.

### Notifications and OneSignal are currently coupled to the Firebase switch

- `MigrationFlags.fromRuntime()` omits `notifications` when Firebase is disabled.
- `main.dart` creates the notification controller only inside `AppRuntime.firebaseEnabled`.
- `OneSignalMessagingClient` exists and is independent of the direct Firebase Messaging client, but it is initialized inside that same Firebase-gated branch.
- Laravel announcements and the in-app message controller are therefore not fully decoupled from the Firebase runtime gate yet.
- The Backend push transport/provider remains deferred and defaults to disabled (`RAVEN23_PUSH_ENABLED=false`, provider `none`). This phase must not choose FCM or OneSignal or enable real push delivery by assumption.

The implementation must separate Laravel in-app announcements from device-push transport. With no approved push provider, push stays disabled and the app must not fall back to FCM.

## 7. Laravel-only cutover sequence

| Subphase | Work | Acceptance gate |
|---|---|---|
| 65A — Laravel bootstrap as the sole config source | **PARTIALLY UNBLOCKED, NOT ACCEPTED.** Backend Phase20 now implements public `GET /api/v1/config/bootstrap`, ETag/304, published platform-release policy and maintenance mode/message. The full app configuration document and general operator publication workflow are still missing; see Backend `phases/reports/PHASE14A-CONFIGURATION-CONTRACT-RECONCILIATION-2026-12-29.md`. Keep `MigrationFlags.config` disabled until features, branding, network, ads, banners and seasonal themes have a validated Laravel source and fresh-install contract. | Full public allowlist + storage/schema + protected ADMIN publication and audit; then Flutter fresh install, cached offline boot, launch/resume, phone/TV parity, 200/304 and invalid-payload preservation tests with Firebase config disabled. |
| 65B — Notifications separation | **ACCEPTED — CI #370 passed** on `acf8a05bfe3f9132b6fbc16226ceab6bb75e410e`. In-app presentation operates without a Push client; no implicit FCM fallback/background handler, startup permission prompt, device-token registration or OneSignal activation occurs. `RAVEN23_PUBLIC_ANNOUNCEMENTS_ENABLED` remains false by default. The dedicated `in_app_messaging_service_test.dart` is now part of the required CI suite. | 67 focused Flutter test files (528 tests), Flutter analyze, Android ABI/offline-download tests, ARM64 APK build, size/ABI audit and artifact upload passed. APK 44.99 MiB, `arm64-v8a` only; actual signer SHA-1 matched the independent OAuth contract. Live announcements remain BLOCKED until Backend Phase15 provides both read contracts and an approved publication workflow; D-050/D-051 keep real Push disabled. |
| 65C — Legacy identity and local-data disposition | **IN PROGRESS — source audit complete; destructive retirement BLOCKED.** Current client bridge calls the unimplemented `auth/firebase/exchange`; real Firebase Secure Token verification, unique project/UID mapping and account-conflict policy have not been implemented/approved by Backend Phase12A. Local re-key code now copies four LocalLibrary stores, playlists/items/operations/share metadata, bookmark known/deletion journals and Wellness ownership, with pending marker and ACK-gated source cleanup. However, successful end-to-end ACK, process-death at all boundaries, global cross-store write barrier, aggregate manifest and durable delta/high-water replay are not yet accepted. Physical-device update/signing compatibility also remains to be smoke-tested under the fixed original application ID `com.m5ham3ds.raven23`; no package-ID migration is approved. | Synthetic tests must prove no cross-account claim, no source deletion before full server ACK, retry-safe preservation of every store/journal, global snapshot/replay integrity and old-install compatibility. Keep Firebase Auth and all legacy owner data until Backend Phase12A identity exchange and every client acceptance gate pass. |
| 65D — Telemetry cleanup | **ACCEPTED — CI #361 passed** on `ad011b28b825077a456e40ac0eae71e445d6467d`: Crashlytics and unused Firebase Analytics removed, including startup and player-save hooks; Mixpanel and save/restore semantics retained. | Flutter analyze, focused Flutter tests, Android ABI/offline-download tests, ARM64 release APK build, size/ABI audit and artifact upload all succeeded. APK: 44.98 MiB, `arm64-v8a` only. |
| 65E — Google OAuth decoupling | **ACCEPTED — CI #365 passed** on `2ff740b1978694ae926a494498b3ae8d98ea7da0`. The independent `android/google-oauth-clients.json` contract and validator passed all six Python unit tests; CI confirmed the package/application ID, Dart Web server client ID, CI signing certificate, and actual APK signer. Google Services Gradle plugin/classpath and `android/app/google-services.json` were removed. Legacy Firebase adapters remain opt-in through temporary explicit `LegacyFirebaseOptions`. | Flutter analyze, focused Flutter tests, Android ABI/offline-download tests, ARM64 APK build, package/ABI/size audit and actual signer SHA-1 verification passed. APK: 44.98 MiB, `arm64-v8a` only; actual signer SHA-1 `5f5910d24c0328b2ae71ab4ec4c24340fd961610` matched the OAuth allowlist. |
| 65F — SDK/native/docs removal | Remove unused Firebase packages, Gradle plugins/classpaths, JSON file, Firebase-only fakes/controllers/tests and stale current-state docs. Keep required Google Play Services, ML Kit, Google Sign-In and OneSignal packages. | Whole-tree search finds no direct Firebase SDK imports/configuration; Flutter analyze, focused/full agreed tests, Android JVM gates, ARM64 release APK audit and device upgrade smoke pass. |

Subphases may proceed independently where safe, but 65C is a hard deletion gate for `firebase_auth`; 65B must respect the Backend push-provider deferral; 65E replaces the Google Services JSON with a provider-independent OAuth contract, while temporary `LegacyFirebaseOptions` and remaining Firebase SDKs stay until their own migration/retirement gates pass.

## 8. Protected areas and regression boundaries

Do not opportunistically modify:
- video source discovery, catalogues, priority ordering, PRIMARY/BACKUP semantics or scraper contracts;
- online/offline player surfaces, playback controls, download scheduling/export, subtitle selection/timing or DCIM paths;
- manga source/runtime/reader behavior;
- local account stores, SQLite rows, bookmarks, known/deleted journals, playlists, pending operations or migration snapshots;
- Backend production data, database schema or deployment resources.

The phase's required regressions are auth/Google/guest transitions, Laravel sync, bootstrap caching and offline behavior, announcements, device registration disabled-state, Android package/signature/OAuth checks, and upgrade-in-place data preservation.

## 9. Audit disposition

**65D and 65E ACCEPTED — 2026-12-06.**

**65C IN PROGRESS — 2026-12-06.** Current local owner-rekey source has retry marker and copy/ACK-gated source cleanup, but the real Firebase exchange endpoint/verifier is absent and all device-wide snapshot/delta acceptance is not complete. The original application ID remains `com.m5ham3ds.raven23`; the mistaken alternate applicationId has been corrected. Physical-device update/signing acceptance remains separate and open. See `PHASE65C_LEGACY_IDENTITY_AND_LOCAL_DATA_DISPOSITION.md`; retain every legacy SDK, owner namespace, SQLite row and journal until all identity and data-safety gates pass.



**65B ACCEPTED — 2026-12-06.** CI #370 passed on `acf8a05bfe3f9132b6fbc16226ceab6bb75e410e`: 67 focused Flutter test files (528 tests), including the explicit no-Push in-app messaging test, Flutter analysis, Android ABI/offline-download tests, ARM64 APK build, size/ABI audit and artifact upload. APK is 44.99 MiB, `arm64-v8a` only; actual signer SHA-1 matched the independent OAuth allowlist. In-app presentation is independent from Push transport; no implicit FCM client, FCM background handler, permission request, device-token registration or OneSignal activation occurs on normal startup. Public announcement polling remains disabled by default because Backend lacks `GET /api/v1/messages/active` and `GET /api/v1/push/messages/{id}`. Backend Phase15 is proposed/entry-blocked; real Push remains disabled by D-050/D-051. CI #361 and #365 both completed successfully on their respective implementation commits. Google Sign-In no longer uses Firebase/Google Services Gradle configuration; the independent OAuth contract and actual APK signer verification passed. Firebase is disabled by default, and Laravel is the active backend for the confirmed account/session and implemented sync contracts. The audit also found that some Flutter repositories are client-only: in particular, Backend does not yet provide the configuration bootstrap endpoint, hosted ads catalog/events or announcements endpoints listed in the client contract inventory. Billing is implemented only for the specific routes documented by Backend; client top-up/payment expectations are not proof of server support.

CI #356 passed completely after a transient Maven Central HTTP 429 on its first attempt. The telemetry cleanup was validated by CI #361 on `ad011b28b825077a456e40ac0eae71e445d6467d`; Google OAuth decoupling was then validated by CI #365 on `2ff740b1978694ae926a494498b3ae8d98ea7da0`. Both runs completed with overall `success`. CI #365 passed the six independent OAuth metadata unit tests, certificate check for the CI keystore, Flutter analysis/tests, Android ABI/offline-download tests, ARM64 release APK build, size/ABI audit, and actual APK signer verification. The report records an APK size of 44.98 MiB, only `arm64-v8a`, and the actual APK signer SHA-1 `5f5910d24c0328b2ae71ab4ec4c24340fd961610`, matched against the independent OAuth allowlist. Its APK and diagnostics artifacts are attached to the run.

Phase65D changed only telemetry-related application/Gradle files, dependency declarations/lock entries, and its own phase status. The first 65D CI run exposed one missed direct Crashlytics import in `player_background_save.dart`; the save path remains asynchronous and its injectable error-reporter tests were preserved while removing that SDK call. The 65E implementation removes `google-services.json` and Google Services Gradle wiring, replaces public OAuth fields with the independent contract, and adds temporary explicit Firebase options solely to keep the still-opt-in legacy session/config/push adapters working. It does not delete user/account data, change Backend runtime or databases, or enable a push provider. **65A is BLOCKED** until Backend implements and verifies the missing Laravel configuration-bootstrap API and an approved operator publication mechanism. The next independently reviewable app slice is **65B**: separate Laravel in-app announcements from device-push transport while leaving push delivery disabled; however, the Backend currently lacks the announcements endpoints, so no app wrapper is to be described as a live server capability. Phase12A/65C remains the hard gate for `firebase_auth` removal and any local-owner retirement. Do not start 65F until these gates have explicit acceptance. The missing route is documented with evidence in Backend `API_CONTRACT_INVENTORY.md`; do not wire the Flutter client to a nonexistent endpoint or use Firebase data as an implicit fallback. Legacy data/owner migration and push-provider decisions remain separate hard gates.


## 10. Canonical package build and 65C implementation boundary (2026-12-08)

Android CI [#374](https://github.com/m5ham3ds/RAVEN23/actions/runs/47865621850) passed all 27 job steps on `main` at `aa145b081f32f9d0bb92f37282e99c2462a0aedc`. AAPT verified that the generated APK manifest contains the original `com.m5ham3ds.raven23` application ID; the APK is 44.99 MiB with `arm64-v8a` only. This run confirms the package-identity repair, not the separate 65C code slice. The coordinated owner-transfer write-barrier implementation and its focused tests are the next commit and require a fresh CI run; no local transfer/legacy Firebase retirement is accepted by #374.


## 11. Physical-device Google Sign-In diagnostic — 22 December 2026

- The latest production APK workflow #419 succeeded on app main SHA `85bf7e41b9a62111e35e8d7d89b6721734f285a7`.
- The actual APK signer SHA-1 extracted by `apksigner` was `5f5910d24c0328b2ae71ab4ec4c24340fd961610`; package ID is `com.m5ham3ds.raven23`. Both match the repository's local OAuth metadata contract.
- Flutter's Web/server client ID and the Backend verifier fallback agree: `1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com`.
- The CI validator explicitly does **not** query Google Cloud Console. Therefore a passing local metadata test does not prove that the remote Android OAuth client contains the correct package + signing certificate.
- Render request logs were searched after the production deploy for `/api/v1/auth/google`; no request was observed between 2026-12-21 23:11:19 UTC and 2026-12-22 00:37 UTC. The reported Google flow therefore failed before reaching Laravel's token verifier in that observed window.
- No Firebase Authentication Google provider toggle is required by this current direct Google ID-token → Laravel flow. Keep Google Sign-In Firebase-independent.
- **WAITING_EXTERNAL:** verify/create an Android OAuth client in Google Cloud project `raven23-m5ham3ds`, package `com.m5ham3ds.raven23`, with the exact installed APK SHA-1. For GitHub artifact #419 that SHA-1 is `5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10`. Ensure the Web OAuth client remains the ID above.
- **WAITING_OWNER_TEST:** retry Google Sign-In on the phone after the remote credential is verified; acceptance requires a successful Laravel session and a corresponding `POST /api/v1/auth/google` request.
- Detailed evidence and steps: `phases/reports/GOOGLE-ANDROID-OAUTH-DIAGNOSTIC-2026-12-22.md`.
- This diagnostic made no application-code, Firebase runtime, backend production, or user-data changes.


## 12. Phase14 / 65A cross-repository reconciliation — 29 December 2026

Backend Phase20 means the old finding that `GET /api/v1/config/bootstrap` did not exist is no longer current. The endpoint now returns Laravel as source plus release-policy updates and the two public maintenance settings. It does **not** return the complete `BootstrapConfig` contract: feature flags, branding, scraper/network values, ads, banners and occasional-theme catalog remain absent, and ADMIN has no general configuration snapshot editor/publisher.

The current Flutter `ConfigSourceController` selects the provider from `config_source`; a full Laravel-only cutover on a fresh installation must not be inferred from a sparse release/maintenance payload. Keep Phase65A **IN PROGRESS / NOT ACCEPTED**. The Backend Phase14A reconciliation maps the field contract and proposes a versioned DB snapshot managed by the existing MFA-protected ADMIN surface. No Firebase SDK, local data, production setting or live provider was removed or changed by this audit.

**Current owner decision gate:** approve the full app-configuration publication model and public/private classification before implementation. See Backend report `phases/reports/PHASE14A-CONFIGURATION-CONTRACT-RECONCILIATION-2026-12-29.md`.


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


**Phase65A status — client contract CI passed; full cutover remains IN PROGRESS / NOT ACCEPTED.** The Laravel bootstrap payload parser/cache contract now passes the fresh 200 → process-restart 304 → offline last-known-good regression, and the Android build plus Laravel HTTP E2E are green. The runtime `MigrationFlags.config` value remains `false`; do not enable it from this CI evidence alone. Physical-device installation/playback and a separate Android TV cold-start/offline check remain outstanding, as does the broader public-config coverage decision for legacy flat ad/provider settings.
