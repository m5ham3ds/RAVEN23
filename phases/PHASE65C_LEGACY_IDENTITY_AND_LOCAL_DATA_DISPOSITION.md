# PHASE65C — Legacy Identity & Local-Data Disposition

**Status:** IN PROGRESS — non-destructive source audit complete; identity exchange and full acceptance BLOCKED.  
**Audit date:** 2026-12-06  
**App repository baseline:** `m5ham3ds/RAVEN23@acf8a05bfe3f9132b6fbc16226ceab6bb75e410e`  
**Backend repository baseline:** `m5ham3ds/RAVEN23-BACKEND@3511b279a1f39a3adc4901e018fae5c819f8172d`  
**Branch policy:** `main` only.

## 1. Purpose and hard safety boundary

Determine whether historic RAVEN23 installs still hold a Firebase-authenticated user and local rows under `user:<firebase uid>`, how that identity may be safely mapped to a Laravel owner, and what must pass before retiring `firebase_auth`.

This phase does **not** authorize:
- changing the Android application ID away from the original `com.m5ham3ds.raven23`;
- deleting, clearing, rewriting or reassigning any real user SQLite database, journal, owner namespace or sync queue;
- signing out a real legacy Firebase session before both a verified server identity exchange and complete local owner-rekey acceptance;
- treating an email match, display name, Firebase UID or Google subject as a substitute for an approved identity-link record;
- adding a Firebase exchange route, migration or verifier without the decisions recorded in Backend Phase12A;
- removing `firebase_auth`, `firebase_core` or `LegacyFirebaseOptions` while the supported legacy-install cohort is unresolved.

## 2. Verified current app flow

- `AppRuntime.firebaseEnabled` defaults to false and is suppressed by `LOCAL_DEV_MODE`. Normal builds do not initialize the legacy Firebase stack.
- When a build explicitly opts into Firebase, `main.dart` creates `FirebaseSessionBridge` and reads a persisted `LegacyFirebaseSession`.
- The bridge refreshes an old Firebase ID token and calls `AuthRepository.exchangeFirebaseSession()`, which posts to `auth/firebase/exchange`.
- After a successful synthetic/API session response, the bridge persists `migration.firebase_session.owner_move_pending` before calling `LaravelSyncCoordinator.rekeyLocalOwner(from,to)`.
- A failed owner callback keeps the pending marker and old Firebase session for retry. A successful callback removes the marker and then signs out the legacy Firebase session.
- The bridge is not proof of a working exchange: its tests use FakeDioAdapter responses, not an implemented Laravel endpoint.

## 3. Local owner-rekey source inventory

The current callback is broader than the historic Backend design note stated:

| Local component | Current reviewed behavior | Acceptance still required |
|---|---|---|
| Movie and TV bookmark databases | Four-table LocalLibrary copy includes bookmark tables and recent movie/episode tables | Reconcile stable IDs/counts and ACK across all stores |
| Recently-watched stores | Copy preserves rows; cleanup removes only rows unchanged since snapshot | Test process-death/write-after-snapshot and stale-cursor reset |
| PlaylistStore | Copies confirmed lists/items, pending operations and `source_provider`, `source_id`, `share_code`, `share_url`; conflict records stop unsafe merging | Successful remote ACK path, partial ACK, rejected operation and restart coverage |
| Bookmark known/deleted journals | Source and destination journals are merged and source cleanup compares against the captured snapshot | Full journal matrix and operation/tombstone reconciliation |
| Wellness database | Owner IDs are reassigned, rows marked unsynced, daily summaries rebuilt for old and new owners | Cross-store barrier, counts/IDs and owner-isolation checks |
| Bridge pending marker | Persists source/destination owners before the move; retry is possible while matching Laravel session exists | End-to-end restart at each write boundary and verified server target owner |

The current transfer sequence copies first, stores a transfer marker, attempts remote sync, checks owner/scope, waits for PlaylistStore transfer operations to be acknowledged, validates source fingerprints/snapshots, and only then clears unchanged source rows/journals.

## 4. What routine synthetic tests currently prove

- `test/data/laravel_sync_coordinator_test.dart` verifies local owner-rekey copy for bookmark/recent rows, PlaylistStore rows/items/share metadata and pending operations, Wellness owner movement, and bookmark journal retention.
- The current Firebase-owner test intentionally injects a coordinator without `PlaylistRepository`. It expects `rekeyLocalOwner` to return false because playlist transfer cannot receive a server ACK; it then verifies the original source remains intact. This is a **copy-and-refuse-cleanup** test, not a completed end-to-end migration.
- `test/presentation/firebase_session_bridge_test.dart` verifies pending marker retry logic and terminal/retryable exchange outcomes against a fake adapter. It does not validate a real Firebase token or Backend identity mapping.
- `test/presentation/local_account_data_test.dart` verifies synthetic local deletion isolation: deleting owner `user:7` does not delete another owner, guest or legacy Firebase Wellness rows. It is being added to routine CI.
- CI #370 passed 67 focused Flutter test files (528 tests), Flutter analysis, Android ABI/offline-download contracts, and an ARM64 APK build. It does not mean all app test files or physical devices have passed.

## 5. Cross-repository identity-exchange blocker

The current Backend has no `POST /api/v1/auth/firebase/exchange` route in `routes/api.php`. Backend Phase12A's `PHASE-12A-FIREBASE-SESSION-EXCHANGE-CONTRACT.md` is explicitly DESIGN SPECIFICATION ONLY.

Still missing:
1. Dedicated Firebase Secure Token signature/issuer/audience/project/expiry verifier and safe key rotation/revocation policy.
2. Durable unique mapping from configured Firebase project + UID to one Laravel user; do not reuse `google_id`.
3. Approved rules for unknown Firebase UID, missing/unverified email, email collisions, disabled/revoked users, and multi-project/tenant cases.
4. Server tests for unique mapping/concurrency/account isolation, SQLite and PostgreSQL behavior, redacted logs and rate limiting.
5. End-to-end client tests against a real test Backend implementation. Existing bridge tests are synthetic only.

Google OAuth login is a different identity. Do not use Laravel Google ID-token verification as a Firebase Secure Token verifier.

## 6. Original Android application identity and upgrade acceptance

**Owner clarification — 2026-12-07:** the application's original and required Android identity is `com.m5ham3ds.raven23`. There is no approved package-ID migration. The `com.m5ham3d.raven23` value found in `android/app/build.gradle` and `android/google-oauth-clients.json` at baseline `a48b057` was an unintended configuration regression: the Android namespace and `MainActivity` remained under `com.m5ham3ds.raven23`.

The previous CI #371 workflow completed successfully, but the AAPT package check on its APK artifact shows that the embedded package was `com.m5ham3d.raven23`. That artifact must not be treated as the canonical RAVEN23 update APK. The correction restores `applicationId` and the OAuth metadata to `com.m5ham3ds.raven23`, pins that exact identity in the validator, and checks the final APK manifest during CI.

This correction removes the false premise that RAVEN23 intentionally migrated to a second package ID. It does **not** replace the separate physical-device acceptance test: after the corrected APK is built, verify installation/update with the intended historical signing certificate and confirm existing app data remains available. Until that smoke test passes, do not claim device-side upgrade acceptance or alter any local owner data.

## 7. Missing device-wide consistency evidence

The current local copy routines use per-store SQLite transactions/snapshots. They do not demonstrate one atomic snapshot across:
- four LocalLibrary tables/databases;
- PlaylistStore database and operation queue;
- Wellness sessions and daily summaries;
- SharedPreferences/KeyValueStore bookmark journals and pending marker.

Before claiming a device-wide owner transfer, implement and test:
1. a coordinated write barrier across all local stores/journals;
2. a single snapshot epoch with schema/revision/high-water metadata for each store;
3. aggregate-only manifest validation that rejects raw row IDs/tokens/private payloads;
4. durable post-snapshot delta journal with stable operation IDs/tombstones, or repeat a complete snapshot under the barrier;
5. crash/restart tests after each copied store, journal write, ACK, source-clear and completion marker;
6. explicit stale cursor/checkpoint invalidation and replay;
7. account switching, sign-out, revoked token, same-install different-account and cross-owner leak tests.

## 8. Required acceptance matrix before any destructive retirement

| Gate | Required evidence |
|---|---|
| Cohort identity | Supported historical APK versions and signing-certificate compatibility under the fixed `com.m5ham3ds.raven23` application ID; measured/synthetic legacy Firebase cohort evidence |
| Server exchange | Owner-approved policy + implemented Firebase Secure Token verification + unique mapping + SQLite/PostgreSQL regression |
| Stable owner | Verified Laravel user ID returned only from signed/verified server exchange |
| Local transfer | Full successful copy/replay/ACK over all stores and journals; deterministic conflicts stop cleanup |
| Recovery | Process-death/network-failure recovery at every phase, pending marker durable and idempotent |
| Snapshot | Coordinated write barrier, schema/epoch/aggregate manifest and delta/high-water replay |
| Isolation | User A cannot see/claim/delete User B, guest or unresolved legacy owner rows |
| Upgrade | Previous supported APK/package/signing identity upgrades without losing local data, or documented safe recovery path accepted |
| Retirement | Only after all gates pass: remove legacy bridge/SDK and retire source namespaces with an audited, owner-approved retention rule |

## 9. Current disposition

**65C remains IN PROGRESS / BLOCKED at identity exchange and full snapshot acceptance.** The app's local transfer has meaningful preservation mechanisms and synthetic coverage, but neither the backend exchange nor the global consistency proof is complete. Keep `firebase_auth`, `firebase_core`, temporary explicit legacy options, pending markers, owner namespaces, source stores and journals intact. Do not implement a speculative exchange route or run any live migration.

Backend Phase12A and this app phase remain linked. Phase12B/12C production migration and cutover remain gated by separate backup/restore, row comparison and owner approval.


## 11. Canonical Android package build confirmation (2026-12-08)

GitHub Actions [Android CI #374](https://github.com/m5ham3ds/RAVEN23/actions/runs/47865621850) completed successfully on `main` at `aa145b081f32f9d0bb92f37282e99c2462a0aedc`. All 27 job steps passed. The final APK audit read `com.m5ham3ds.raven23` from the APK manifest via AAPT; the artifact contains `arm64-v8a` only and is 44.99 MiB. This validates the package-ID correction and canonical APK build only; it does not validate the owner-transfer barrier introduced in the subsequent 65C commit. The 65C slice must pass its own formatter, analysis, focused tests and Android CI before acceptance. Physical-device update/signing and data-preservation acceptance remain open.
