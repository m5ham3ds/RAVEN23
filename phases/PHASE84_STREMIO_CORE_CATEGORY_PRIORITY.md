# PHASE84 — Stable Stremio core-category priority within the three-catalogue budget

Date: 2027-01-02  
Repository: `m5ham3ds/RAVEN23`  
Status: implementation and regression test committed; CI acceptance pending.

## Gap addressed

Phase82 limited Stremio health checks to three distinct categories, but selected those categories in upstream manifest order. An add-on that declared Documentary and Sports before Movie, Series and Anime could consume the entire diagnostic budget before the app's three core VOD lanes were considered.

## Implementation

- Collect the first usable optional-extra-free catalogue for every distinct normalized category from the bounded manifest response.
- Select core categories in stable RAVEN23 order: Movies, Series, Anime.
- Fill any remaining slots from other distinct catalogue types in their original manifest order.
- Keep the actual category-probe budget at no more than three; this phase adds no extra catalogue HTTP requests.
- Preserve the first usable catalogue per normalized category, required-extra exclusion, stream-resource type/ID-prefix checks, Phase81 sample limits, terminal-barrier short-circuiting and Phase80 transport/security/concurrency/deadline/cancellation rules.
- Add a deterministic regression fixture where Documentary and Sports occur before Movie, Series and Anime; assert that the three core lanes are checked in the expected order and secondary categories are not requested.

No source install state, provider preferences, PRIMARY/BACKUP ordering, playback selection, backend APIs or Mihon manga flow are changed.

## CI acceptance gates

Pending verification on the final commit containing both implementation and the regression test:

- Dart formatting and Flutter Analyze.
- Focused Flutter pre-build suite, including the new Stremio category-priority regression.
- Gradle Wrapper generation.
- Android ABI/offline-download contract tests.
- ARM64 APK build and ABI/size audit.
- Laravel HTTP Integration.

CI success proves the bounded selection contract against deterministic fixtures; it does not prove live add-on availability, media decoding or physical-device playback.
