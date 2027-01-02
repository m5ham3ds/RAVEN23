# Phase65A — Laravel bootstrap client contract acceptance

**Date:** 30 December 2026  
**Repository:** `m5ham3ds/RAVEN23`  
**Source commit:** `e6c6e7dba1c5fd26e43dbe324d52c9370cfa3d93`

## CI evidence

- Android Release: [run 52623098351](https://github.com/m5ham3ds/RAVEN23/actions/runs/52623098351) — success.
- Laravel HTTP E2E: [run 52623098636](https://github.com/m5ham3ds/RAVEN23/actions/runs/52623098636) — success.
- Flutter tests: 792 passed from 96 selected files.
- Flutter analyze: 0 errors / 0 warnings, 76 info-level notices and 2 deprecation notices.
- Android focused unit tests: 60 passed, zero failures/errors/skips across six classes.

## Client contract verified

The public bootstrap DTO accepts the allowlisted features, branding, update, public network, ad display, banners, seasonal-theme v2 and maintenance settings. The new repository regression verifies:
1. Cold fetch returns a complete validated config over HTTP 200.
2. The exact public snapshot and ETag persist without `tmdb_api_key` or `laravel_api_url`.
3. A newly created repository instance sends `If-None-Match` and correctly reuses the entire validated snapshot when the server returns 304.
4. A subsequent offline refresh preserves the last-known-good Laravel config.

The app's existing `TMDB_API_KEY` local/.env behavior is preserved when the public bootstrap omits this credential. The backend does not expose a private TMDB credential.

## APK evidence

- APK artifact: `18187513496` — `RAVEN23-apk.apk`.
- Size: 47,692,653 bytes / 45.48 MiB.
- Package: `com.m5ham3ds.raven23`.
- Version: `4.4.0`, versionCode `12`.
- ABI: `arm64-v8a` only; single APK.
- SHA-256: `74990ada5bba0324115bce415d2e1c6290900cc183cb5d02ac5675888c780d00`.
- CI signer SHA-1: `5f5910d24c0328b2ae71ab4ec4c24340fd961610`. The APK uses the persistent CI development signing identity, not the production distribution key.
- Report artifact: `18187902867`; focused test diagnostics: `18186719871`.

## Warnings and acceptance boundary

The build completed despite non-fatal diagnostics: 145 additional unique missing-localization-key warnings; a Gradle file-watcher `Already watching path` notice; and a Kotlin metadata warning (2.3.0 metadata while the inspection library supports 2.2.0). None caused a failed analysis/test/build/audit/signature step.

`MigrationFlags.config` remains false for the explicit debug-feature selection. This does **not** disable the production Laravel bootstrap path: `AppRuntime.shouldLoadBackendConfig` returns true for non-Debug builds unless `LOCAL_DEV_MODE` is enabled, and `ConfigSourceController` is constructed with Firebase fallback disabled when `ENABLE_FIREBASE` is false. Thus release builds use the authenticated/public Laravel bootstrap client path; debug builds keep the explicit config migration gate. This matches the intended Laravel-owned runtime configuration direction.

The source/CI client contract is accepted, but real-device cold-start, cached offline launch, resume/ETag revalidation and Android TV behavior remain field checks. No live public snapshot was published as part of this report; no production config values, database migration, or Render setting were changed by Phase65A.
