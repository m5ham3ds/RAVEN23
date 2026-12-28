# Phase 74 — Backend release bootstrap, client policy and maintenance gate

**Date:** 28 December 2026  
**Repository:** `m5ham3ds/RAVEN23` — `main`  
**Companion backend phase:** Backend Phase 20.  
**Status:** Source committed; CI / deployed API / physical-device acceptance pending.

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
