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

The current app contains working Laravel client layers for the new account/backend architecture:

| Capability | Current client implementation |
|---|---|
| HTTP API and bearer sessions | `lib/data/sources/laravel_api.dart`, `lib/core/network/interceptors/auth_interceptor.dart` |
| Email/password, Google-token and guest auth | `lib/data/repositories/auth_repository.dart`, `lib/presentation/session/session_view_model.dart` |
| User profile/account operations | `AuthRepository` and `Raven23AuthService` |
| Bookmarks, recents, playlists and wellness sync | `lib/data/sync/laravel_sync_coordinator.dart` and the corresponding repositories |
| Hosted ads and events | `lib/data/repositories/ads_repository.dart` |
| Plus, entitlements and wallet | `lib/data/repositories/billing_repository.dart` |
| Bootstrap settings DTO/repository | `lib/data/repositories/config_repository.dart`, `lib/presentation/config/bootstrap_view_model.dart` |
| Scraping and stream extraction | `lib/video_providers/scraper_api.dart` |
| Analytics currently wired in app code | Mixpanel through `lib/services/analytics_service.dart` |

The application does not declare `cloud_firestore` in `pubspec.yaml`; the README's description of Cloud Firestore as the current bookmark-sync implementation is stale. Current bookmark and playback synchronization uses Laravel repositories and local stores.

### Firebase runtime is opt-in, not the default

`lib/core/config/app_runtime.dart` sets `ENABLE_FIREBASE` to false by default. Android startup only calls `Firebase.initializeApp()` and installs Crashlytics handlers when `AppRuntime.firebaseEnabled` is true. CI also builds with `ENABLE_FIREBASE=false`.

This means Firebase SDK declarations and Firebase-specific source files remain in the repository, but the normal runtime preset does not initialize them. Their presence must not be confused with the active account or sync backend.

## 4. Firebase dependency inventory

| Dependency / path | Current role and finding | Required disposition |
|---|---|---|
| `firebase_core` | Gates `Firebase.initializeApp()`, background FCM initialization and Crashlytics setup in `lib/main.dart`. | Remove after all retained Firebase SDK paths are gone. |
| `firebase_auth` | Used by `LegacyFirebaseSession` and `FirebaseSessionBridge` to read a persisted 4.2-era Firebase user and ID token. It is not the current Laravel login implementation. | Do not delete until legacy identity/data migration has an explicit safe disposition. The Backend exchange endpoint is currently absent; see §6. |
| `firebase_remote_config` | Used by `FirebaseConfigSource`, `FirebaseConfigController`, and `FirebaseBackendConfigController`; it supplies a second config source and the optional backend-URL override. | Replace with Laravel bootstrap and a stable, deployment-configured API entry point; then remove the Firebase config source/controllers. |
| `firebase_crashlytics` | Used by `GoogleErrorReporting`, installed only inside the Firebase-enabled startup branch. | Remove under this owner directive. Do not silently redirect crash payloads to Laravel telemetry or another provider. |
| `firebase_messaging` | Used by `SdkPushMessagingClient` as the FCM implementation. | Remove direct FCM use. Push delivery remains disabled unless/until a provider is explicitly selected under the Backend decision policy. |
| `firebase_analytics` | Still declared in `pubspec.yaml`; no Firebase Analytics initialization was found in the reviewed application bootstrap. The visible app analytics wrapper is Mixpanel. | Run a final whole-tree import/reference check; remove if no direct runtime or plugin use remains. |
| `android/app/google-services.json` | Used by CI to extract the Android OAuth signing fingerprint and Web OAuth client ID. Gradle Google Services is not applied by default. | Replace the CI input with Firebase-independent Google OAuth metadata, then remove this file. |
| Google Services / Crashlytics Gradle plugins | Declared in `android/settings.gradle` and `android/build.gradle`; applied conditionally in `android/app/build.gradle`. | Remove declarations and classpaths after Firebase package removal and the OAuth CI check is decoupled. |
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
| 65A — Laravel bootstrap as the sole config source | Start `ConfigRepository`/`BootstrapViewModel` without requiring Firebase; remove Firebase-vs-Laravel runtime selection and Firebase backend URL override. Keep the stable `LARAVEL_API_URL` deployment input and cached/offline bootstrap behavior. | Fresh install, cached offline boot, launch/resume refresh, phone/TV parity and config tests pass with `ENABLE_FIREBASE=false`. |
| 65B — Notifications separation | Decouple Laravel announcements/in-app presentation from push transport. Remove direct FCM fallback; keep push disabled until provider selection is explicitly reopened. | Announcements work with Firebase disabled; no FCM initialization; no device token is sent to a provider that was not selected. |
| 65C — Legacy identity and local-data disposition | Reconcile this app phase with Backend Phase12A. Define the old-install cohort, supported sign-in path, local owner re-key policy and a non-destructive retirement rule. | Synthetic tests prove no cross-account claim, no source deletion before acceptance, and retry-safe preservation of every store/journal. |
| 65D — Telemetry cleanup | Remove Crashlytics/Google Analytics Firebase SDK use; retain the existing Mixpanel integration and its current consent/configuration behavior. Do not add Laravel crash telemetry without a separate design/approval. | No Firebase telemetry SDK initializes; Mixpanel tests and settings behavior remain unchanged. |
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

**Audit complete; implementation remains IN PROGRESS.** The evidence supports Laravel as the active account/sync/billing/ads API and confirms that Firebase is disabled by default. It does not justify deleting Firebase compatibility code before the Phase12A legacy-data decision, nor does it justify enabling OneSignal before the Backend provider decision.

No application source, Android Gradle file, Firebase JSON, Backend source, database, secrets or external project configuration was changed during this audit. The next implementation slice is **65A — Laravel bootstrap as the sole configuration source**.
