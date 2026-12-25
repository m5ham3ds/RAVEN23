# PHASE70 — Rehydrate account preferences after owner changes

- Date: 25 December 2026
- Repository: `m5ham3ds/RAVEN23`
- Branch: `main`
- Status: implementation authored; focused CI validation pending.

## Confirmed defect

Account preference documents were correctly applied into owner-scoped SharedPreferences, but `SettingsProvider` loaded those settings only once during app bootstrap, before `SessionViewModel.restore()` activated the authenticated owner. Runtime login, logout, account switching and a completed cloud pull could therefore leave the in-memory settings bound to the previous owner.

Some preferences were also included in `account_preferences` but were read or written through the unscoped legacy key. The affected fields were subtitle text style, predefined app color index and default video quality.

## Changes

- Added `SettingsProvider.reloadAccountScopedValues()`. It reads the active owner’s portable values and assigns the in-memory fields directly, without invoking setters or generating another sync write.
- Added an owner guard so a late read cannot apply values after a rapid account switch.
- Rehydrate after the session owner changes, saved-session restore, startup cloud sync and interactive-login sync.
- Made subtitle text style, predefined app color index and default video quality use the same owner-scoped keys that account-state export/import use.
- Added app color index and video resolution to the portable account preference allowlist.
- Added regression coverage for owner A → owner B → owner A, including one-notification hydration and account isolation.

## Device-local settings retained

App mode, default home screen, player time display, buffer duration, proxy detection, source provider order, auto-load-source toggle and other device/runtime preferences remain local. This change does not synchronize provider priority or source settings.

## Validation

| Gate | Status |
|---|---|
| Settings hydration regression test | Pending CI |
| Existing auth/session tests | Pending CI |
| Flutter analyze / focused tests | Pending CI |
| ARM64 APK | Pending CI |
| Interactive owner switching on physical device | Not run |
| Cross-device preferences restore | Not run |

No local preferences are deleted. No backend schema or endpoint changes are required.
