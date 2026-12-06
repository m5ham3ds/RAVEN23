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
| `android/app/google-services.json` | Used by CI to extract the Android OAuth signing fingerprint and Web OAuth client ID. Gradle Google Services is not applied by default. | Replace the CI input with Firebase-independent Google OAuth metadata, then remove this file. |
| Google Services / Crashlytics Gradle plugins | Crashlytics plugin ID, classpath and app application removed in 65D. Google Services plugin remains conditional because the Google OAuth certificate/config decoupling is 65E. | Remove the remaining Google Services plugin only after the OAuth CI check no longer depends on `google-services.json`. |
| Firebase-specific tests and docs | Firebase bridge/config controller tests, test fakes, Remote Config guide, and older migration decisions remain. | Preserve historical decisions; retire or replace executable tests and update current README/setup documentation when the corresponding code is removed. |

## 5. Google Sign-In must remain independent

The current sign-in path is not Firebase Authentication:

1. `PlatformGoogleIdentityClient` uses the `google_sign_in` package and obtains a Google ID token.
2. `AuthRepository.signInWithGoogle()` sends that ID token to Laravel's `POST auth/google`.
3. Backend `AuthController::google()` validates the token through `GoogleIdTokenVerifier` and issues a Laravel Sanctum session.

The Android OAuth client fingerprint and Web OAuth client ID are currently checked by a CI script that reads `google-services.json`. That is an avoidable configuration coupling, not a runtime Firebase requirement. A later subphase must move the public package/fingerprint/client-ID metadata into a Firebase-neutral file or explicit CI configuration and keep the verification meaningful.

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
| 65A — Laravel bootstrap as the sole config source | **BLOCKED by Backend contract.** First implement/accept the missing `GET /api/v1/config/bootstrap` contract and operator publication workflow; only then remove Firebase source selection and use the stable `LARAVEL_API_URL`. | Backend endpoint/storage/schema/operator workflow and ETag/304 tests pass first; then Flutter fresh install, cached offline boot, launch/resume, phone/TV parity and config tests pass with `ENABLE_FIREBASE=false`. |
| 65B — Notifications separation | Decouple Laravel announcements/in-app presentation from push transport. Remove direct FCM fallback; keep push disabled until provider selection is explicitly reopened. | Announcements work with Firebase disabled; no FCM initialization; no device token is sent to a provider that was not selected. |
| 65C — Legacy identity and local-data disposition | Reconcile this app phase with Backend Phase12A. Define the old-install cohort, supported sign-in path, local owner re-key policy and a non-destructive retirement rule. | Synthetic tests prove no cross-account claim, no source deletion before acceptance, and retry-safe preservation of every store/journal. |
| 65D — Telemetry cleanup | **IMPLEMENTATION REPAIRED — CI validation pending.** Removed `firebase_crashlytics` and unused `firebase_analytics` dependencies, Crashlytics startup/error wrapper/tests, Gradle wiring, and the last player background-save Crashlytics call. Save/restore behavior and injectable error-reporting tests remain; Mixpanel unchanged. | Re-run Flutter analyze/tests, Android JVM gates and ARM64 APK build on the corrected commit; verify no direct Firebase telemetry SDK references remain. |
| 65E — Google OAuth decoupling | Replace the Firebase JSON-based CI fingerprint/client-ID check with a Firebase-neutral public OAuth metadata contract; keep package/signing/client-ID checks. | Google Sign-In contract and CI certificate validation pass with no Google Services plugin or Firebase JSON. |
| 65F — SDK/native/docs removal | Remove unused Firebase packages, Gradle plugins/classpaths, JSON file, Firebase-only fakes/controllers/tests and stale current-state docs. Keep required Google Play Services, ML Kit, Google Sign-In and OneSignal packages. | Whole-tree search finds no direct Firebase SDK imports/configuration; Flutter analyze, focused/full agreed tests, Android JVM gates, ARM64 release APK audit and device upgrade smoke pass. |

Subphases may proceed independently where safe, but 65C is a hard deletion gate for `firebase_auth`; 65B must respect the Backend push-provider deferral; 65E must precede deleting the OAuth metadata currently embedded in `google-services.json`.

## 8. Protected areas and regression boundaries

Do not opportunistically modify:
- video source discovery, catalogues, priority ordering, PRIMARY/BACKUP semantics or scraper contracts;
- online/offline player surfaces, playback controls, download scheduling/export, subtitle selection/timing or DCIM paths;
- manga source/runtime/reader behavior;
- local account stores, SQLite rows, bookmarks, known/deleted journals, playlists, pending operations or migration snapshots;
- Backend production data, database schema or deployment resources.

The phase's required regressions are auth/Google/guest transitions, Laravel sync, bootstrap caching and offline behavior, announcements, device registration disabled-state, Android package/signature/OAuth checks, and upgrade-in-place data preservation.

## 9. Audit disposition

**Source audit complete; 65D telemetry cleanup implemented and awaiting CI.** Firebase is disabled by default, and Laravel is the active backend for the confirmed account/session and implemented sync contracts. The audit also found that some Flutter repositories are client-only: in particular, Backend does not yet provide the configuration bootstrap endpoint, hosted ads catalog/events or announcements endpoints listed in the client contract inventory. Billing is implemented only for the specific routes documented by Backend; client top-up/payment expectations are not proof of server support.

The first attempt of CI #356 failed on an external Maven Central HTTP 429 while resolving a Robolectric dependency. Its failed job was re-run; the exact-head retry had passed Flutter analysis and focused Flutter tests and was in the Android contract test step when this update was recorded. CI #355 succeeded on the same source tree as the pre-documentation app HEAD. The documentation-only app commit started CI #357; its final result is not yet known.

Phase65D changed only telemetry-related application/Gradle files, dependency declarations/lock entries, and its own phase status. The first 65D CI run exposed one missed direct Crashlytics import in `player_background_save.dart`; the save path remains asynchronous and its injectable error-reporter tests were preserved while removing that SDK call. Google OAuth metadata, `google-services.json`, Firebase Core/Auth/Remote Config/Messaging, local account data, Backend runtime, databases, secrets and external project configuration were left untouched. **65A is BLOCKED** until Backend implements and verifies the missing Laravel configuration-bootstrap API and an approved operator publication mechanism. The missing route is documented with evidence in Backend `API_CONTRACT_INVENTORY.md`; do not wire the Flutter client to a nonexistent endpoint or use Firebase data as an implicit fallback. Legacy data/owner migration and push-provider decisions remain separate hard gates.
