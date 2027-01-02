# PHASE85 — Bounded same-category Stremio catalogue fallback

Date: 2027-01-02  
Repository: `m5ham3ds/RAVEN23`  
Status: **ACCEPTED** on final CI-validated main head `8e9457eb1585e2c2c7dd4e1d0b441ba0d788f020`.

## Gap addressed

Phase84 guarantees that Movies, Series and Anime receive priority under the three-category cap. However, the checker still retained only one catalogue per category. A selected default catalogue can be empty or contain metadata IDs that do not match the add-on's declared stream resource; a second catalogue of the same type may contain usable metadata.

## Implementation

- Retain at most two optional-extra-free, resource-compatible catalogue declarations per normalized category.
- Preserve Phase84 category ordering: Movies, Series, Anime, then optional categories in manifest order, with no more than three categories queried.
- Try the first catalogue as the default.
- Try at most one same-category alternate only when the default returns an empty `metas` list, metadata but no ID/type compatible with the declared stream resource, or a catalogue-specific 404/410.
- Do not retry an alternate catalogue after authorization, mandatory configuration, rate-limit, or Cloudflare barriers.
- Do not retry alternates after real stream candidate transport failures; Phase81 continues to cap actual media transport candidates at two per category.
- Keep category evidence independent and report the result from the last catalogue actually checked for that category.

The maximum remains three selected content categories. Each selected category can request at most two catalogues, so no more than six catalogue endpoints can be checked per source batch, plus the existing bounded stream/transport requests for compatible metadata. Source installs, preferences, PRIMARY/BACKUP order, playback and backend APIs remain untouched.

## Regression coverage

- Default Movie catalogue is empty, alternate Movie catalogue returns a real compatible metadata item and valid MP4 Range sample; result becomes Healthy and the third catalogue of the same type is not requested.
- Default Movie catalogue returns HTTP 401 while an alternate exists; the checker preserves Needs configuration / Unauthorized and does not request the alternate.
- The three-category budget fixture includes three Movie catalogues plus Series, Anime and Documentary; at most two Movie catalogues are requested, followed by the two core categories, and the third Movie/secondary category are not probed.

All coverage uses fake HTTP responses; tests do not contact live Stremio services.

## CI acceptance gates

Pending verification on the final implementation-and-test head:

- Dart formatting and Flutter Analyze.
- Focused Flutter pre-build suite including both new fallback regressions.
- Gradle Wrapper generation.
- Android ABI/offline-download contract tests.
- ARM64 APK build and size/ABI audit.
- Laravel HTTP Integration.

CI acceptance establishes deterministic fallback behavior only, not live provider availability, decoding or playback.


## CI acceptance — 2027-01-02

**Accepted.** Android and Laravel workflows passed on the same final validated main head `8e9457eb1585e2c2c7dd4e1d0b441ba0d788f020`:

- Android APK CI [#730](https://github.com/m5ham3ds/RAVEN23/actions/runs/53235385892) — **SUCCESS, 35/35 steps**.
- Flutter Analyze and formatting — **SUCCESS**.
- Focused Flutter suite — **108 test files; 958 tests passed**. The log explicitly records both new Phase85 regressions as passed:
  - `Stremio tries one alternate catalogue when the default catalogue is empty`
  - `Stremio does not use a same-category fallback after an authorization barrier`
- Android ABI/offline-download contract tests — **62/62 methods passed**.
- Gradle Wrapper generation — **SUCCESS**.
- ARM64 release APK build and ABI/size audit — **SUCCESS**.
- APK payload — **47,791,081 bytes (45.58 MiB)**; native ABI `arm64-v8a` only.
- APK artifact [`RAVEN23-apk`, ID 18441135773](https://github.com/m5ham3ds/RAVEN23/actions/runs/53235385892) — archive size **45,281,388 bytes**.
- Laravel HTTP Integration [#326](https://github.com/m5ham3ds/RAVEN23/actions/runs/53235385938) — **SUCCESS, 17/17 steps**.

The accepted test flow includes the CI-only Robolectric runtime mirror adjustment introduced after Phase84's Maven Central HTTP 429. The final run executed all Android ABI/offline tests successfully, so that external download throttle no longer blocked the gate.

## Scope limitations

The tests use deterministic fake Stremio manifests and HTTP responses. They prove bounded fallback behavior, not live add-on availability, media decoding or physical-device playback. The APK uses CI development signing and is not a production release.

## Next source-health phase

**Phase86 — bounded direct Stremio stream URL alternatives.** The stream response parser currently selects the first direct HTTP(S) URL in a metadata response. If that URL is broken but a second direct URL in the same response is valid, the current probe may miss it. Phase86 will validate at most two distinct direct URLs per category across at most two real metadata entries, with terminal status short-circuiting and the same host policy and concurrency budgets.
