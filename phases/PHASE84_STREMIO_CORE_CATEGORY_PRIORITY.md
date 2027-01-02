# PHASE84 — Stable Stremio core-category priority within the three-catalogue budget

Date: 2027-01-02  
Repository: `m5ham3ds/RAVEN23`  
Status: **ACCEPTED** on final CI-validated main head `4b2ed1cd31156775bfab853fa6826ede39dbad02`.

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


## CI acceptance — 2027-01-02

**Accepted.** Final Android and Laravel workflows both passed on the same main head `4b2ed1cd31156775bfab853fa6826ede39dbad02`:

- Android APK CI [#728](https://github.com/m5ham3ds/RAVEN23/actions/runs/53233231162) — **SUCCESS, 35/35 steps**.
- Flutter Analyze and Dart formatting — **SUCCESS**.
- Focused Flutter suite — **108 files; 956 tests passed**. The log explicitly records `Stremio prioritizes Movies, Series and Anime over earlier secondary catalogues` as passed.
- Android ABI/offline-download contract tests — **62/62 methods passed**, including Robolectric-backed download tests.
- Gradle wrapper generation — **SUCCESS**.
- ARM64 release APK build and APK ABI/size audit — **SUCCESS**.
- APK payload — **47,790,893 bytes (45.58 MiB)**; native ABI `arm64-v8a` only.
- APK artifact [`RAVEN23-apk`, ID 18438958921](https://github.com/m5ham3ds/RAVEN23/actions/runs/53233231162) — archive size **45,280,987 bytes**.
- Laravel HTTP Integration [#324](https://github.com/m5ham3ds/RAVEN23/actions/runs/53233231051) — **SUCCESS, 17/17 steps**.

## CI recovery — Robolectric runtime download throttling

The first Phase84 Android run [#727](https://github.com/m5ham3ds/RAVEN23/actions/runs/53232027667) failed in the Android ABI/offline contract step before Robolectric-backed assertions could execute: Maven Central `repo1.maven.org` returned HTTP 429 while Robolectric was downloading `android-all-instrumented`.

The CI-only Android unit-test configuration now sets Robolectric's supported `robolectric.dependency.repo.url` and `robolectric.dependency.repo.id` to Google's Maven Central mirror. The final Android run #728 passed all 62 Android methods, proving the download issue no longer blocks the gate. Application dependencies and production runtime behavior were not changed by this CI fix; see the Android test configuration in `android/app/build.gradle`.

Earlier run #726 was cancelled by `cancel-in-progress` when the final code/test commit landed. The final #728 run on the fully validated main head is the acceptance authority.

## Scope limitations

The category ordering is validated against deterministic fake Stremio manifests and HTTP responses. This does not prove live add-on availability, successful media decoding or actual device playback. CI signing is developmental, not production signing or deployment.

## Next source-health phase

**Phase85 — bounded same-category Stremio catalogue fallback.** The current checker selects one default catalogue per category. If that catalogue is empty or has no stream-compatible metadata, an alternate catalogue of the same type may contain a usable item. Phase85 will try at most one alternate catalogue per selected category, only for empty/no-compatible metadata or a catalogue-specific 404, while keeping the three-category cap, the two-real-media-item ceiling, and terminal-barrier rules.
