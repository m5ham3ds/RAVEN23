# PHASE70 report — Account preference rehydration

Date: 25 December 2026  
Repository: `m5ham3ds/RAVEN23`  
Branch: `main`

## Root cause

The account-state engine wrote portable preference values to each user's owner-scoped keys. However, `SettingsProvider` hydrated its in-memory fields during `appInitialize()`, before the saved login was restored. The owner change later switched `LibraryScope`, but no settings refresh occurred. The account values could therefore be on disk and still not be reflected by the current UI.

Three preference methods also bypassed the owner namespace despite those fields being part of the account-state allowlist: subtitle text style, predefined app color index and video resolution.

## Implemented

- Added guarded, read-only account preference rehydration.
- Hooked rehydration to owner changes, saved-session restore, startup cloud reconciliation and interactive-login reconciliation.
- Corrected the three preference key paths and added app color index / video resolution to the safe portable allowlist.
- Added owner isolation tests across two synthetic account IDs.

## Device-local boundary

Source priority/order and source installation remain local and were not modified. App mode, default home, player controls and runtime preferences remain local. No backend migration or route change was needed.

## Validation boundary

CI is pending for this commit. Real account switching and cross-device preference restoration still require a device test.
