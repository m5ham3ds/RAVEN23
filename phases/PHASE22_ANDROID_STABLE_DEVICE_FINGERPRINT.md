# Phase 22 — Android stable device fingerprint client

**Date:** 28 December 2026  
**Repository:** `m5ham3ds/RAVEN23` — `main`  
**Backend contract:** optional `device_fingerprint` (64 lowercase hexadecimal characters), implemented in Backend Phase22.

## Implemented

- The existing persisted installation UUID remains the primary `device_id`; it is not regenerated or migrated.
- A new Android MethodChannel `raven23/device_identity` reads `Settings.Secure.ANDROID_ID` only in native code.
- Native code computes a namespaced SHA-256 value and returns only that digest to Dart. The raw Android ID never reaches Flutter preferences, Laravel, logs or analytics.
- Dart includes the optional digest as `device_fingerprint` only on Android and only when it is exactly 64 lowercase hexadecimal characters.
- If Android ID is unavailable or native hashing fails, existing UUID-only registration continues to work.
- The MethodChannel is registered on every Activity attachment, including the retained FlutterEngine path, and cleaned up with the Activity channels.

## Tests and acceptance

Flutter tests cover stable digest payload inclusion and omission of invalid digest values while preserving the UUID path. Android CI must pass format, analyze, tests, ABI/offline contract suite, ARM64 APK build and package audit before accepting this phase. Physical reinstall behavior still requires device-level verification; CI proves only the synthetic alias behavior.
