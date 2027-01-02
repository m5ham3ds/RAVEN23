# PHASE85 — Bounded same-category Stremio catalogue fallback

Date: 2027-01-02  
Repository: `m5ham3ds/RAVEN23`  
Status: implementation and regression tests committed; CI acceptance pending.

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
