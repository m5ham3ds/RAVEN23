# PHASE67 — Official website launch route

Date: 25 December 2026  
Repository: `m5ham3ds/RAVEN23`  
Base: `main` @ `e02b81fff1b999a4cd6f2cb37d314019fdb939d9`

## Purpose

Make the official website's Open RAVEN23 CTA launch the installed Android application at its Home destination. Reuse the existing `HomeWidgetDeepLink.home` contract; do not create a second navigation stack or invent an unsupported route.

## Existing implementation verified

- `HomeWidgetDeepLink.home` is the URI `raven23://home`.
- `HomeWidgetDeepLink.parse` already maps that URI to `HomeWidgetHomeTarget`.
- `MediaLinkNavigationService` routes `raven23:` URIs into `HomeWidgetNavigationService`.
- `MediaLinkBridge` forwards Android `ACTION_VIEW` data to Flutter on cold and warm starts.
- The project application ID is `com.m5ham3ds.raven23`.

The missing piece was the Android MainActivity intent filter for external VIEW/BROWSABLE requests using the custom scheme and Home host.

## Changes

- Added an explicit Android VIEW/BROWSABLE intent filter for `raven23://home`.
- Added exact URI assertions to `test/home_widget_deep_link_test.dart`.
- Added that existing focused test file to the routine Android CI pre-build test inventory.
- No Dart runtime route, media playback, source order, player, download, subtitle, account, authentication or sync implementation was changed.

## Website contract

The website uses an Android Intent URL with `scheme=raven23`, `package=com.m5ham3ds.raven23`, and an HTTPS browser fallback. The intent resolves to `raven23://home`. The APK containing this filter must be installed before the website CTA can launch the app. An APK already installed from an older commit does not gain the new filter.

## Validation boundary

- Static manifest and Dart route contract review: passed.
- GitHub Actions Android CI must pass Flutter analysis, the focused route test, Android unit tests, ARM64 APK build, package audit and signer audit.
- Physical-device acceptance must tap the website CTA from Chrome with the new APK installed, confirm the existing app opens at Home (both cold and warm), and verify behavior when the app is absent.

## Acceptance checklist

- [x] Reuse the existing `raven23://home` URI.
- [x] Register the URI as a browsable Android VIEW intent.
- [x] Add exact URI assertions.
- [x] Include the route test in the routine CI pre-build inventory.
- [ ] Android CI passes and produces a valid ARM64 APK.
- [ ] Test launch from the public website on the physical Android phone.
