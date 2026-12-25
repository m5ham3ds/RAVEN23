# RAVEN23 social share preview links — 25 December 2026

Repository: m5ham3ds/RAVEN23
Branch: main only
Backend preview host: raven23-backend.onrender.com

## Scope

- Movie and series Share Sheet actions now create links on Laravel's server-rendered social preview routes.
- Added matching URL builders for episodes so all three media levels share the same preview route grammar.
- The link parser recognises the exact Render preview hostname and only accepts /share/m/{id} or /share/t/{id[.season[.episode]]}.
- Existing raven23w.github.io short links, TMDB links, IMDb links, channel links, coupon links and public-list links remain unchanged.
- The web preview uses an Android intent:// CTA for package com.m5ham3ds.raven23, with the canonical Pages media route as browser fallback; non-Android visitors receive the canonical HTTPS route.

## Verification

- [x] media_link_test.dart passes on app SHA 0778a64eb384f9928478439551a3dc1f5bb43b9f; the focused test suite was run by Android CI #51816390694.
- [x] Android CI #51816390694 SUCCESS on SHA 0778a64eb384f9928478439551a3dc1f5bb43b9f, including flutter analyze, the focused Flutter test suite, Android ABI/offline-download contract tests, and ARM64 APK build. APK artifact RAVEN23-apk (45,013,412 bytes; artifact ID 17861675123).
- [x] Laravel HTTP integration workflow #51816390695 SUCCESS on the same app SHA.
- [ ] Manual Share Sheet test verifies the generated URL and opening target on the owner's phone.


## Final automated verification — 25 December 2026

Latest app main SHA: 0778a64eb384f9928478439551a3dc1f5bb43b9f
Android build workflow: https://github.com/m5ham3ds/RAVEN23/actions/runs/51816390694
Laravel HTTP integration: https://github.com/m5ham3ds/RAVEN23/actions/runs/51816390695
APK artifact: RAVEN23-apk, 45,013,412 bytes, artifact ID 17861675123.
Owner-device Share Sheet, WhatsApp preview cache and tap-through acceptance remain unchecked.
