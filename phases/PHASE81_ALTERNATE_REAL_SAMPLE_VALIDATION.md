# PHASE81 — Alternate real-sample validation for QuickJS and Stremio

Date: 2027-01-02  
Repository: `m5ham3ds/RAVEN23`  
Implementation: `61766302892c448e2a1d22dc6da5d39aaedc0a3a`  
Regression tests: `c57b53e4be9db82f6eba8285dbc0091ef8d04777`

## Objective

Reduce false source-health results caused by an arbitrary first search/catalogue item. Keep checks read-only and bounded while allowing a second real candidate to supply evidence when the first is empty, unextractable, or has a broken media URL.

## QuickJS changes

- The normal content-independent sample query remains `M`.
- If that query yields no usable listing candidate, try one fallback query, `A`; do not run the fallback when a real candidate is already available.
- Deduplicate candidate identity using the provider's actual `url`, `link`, or `id`; do not manufacture title IDs or routes.
- Extract from at most two real listing results. When two listing results are available, take one playable stream option from each; when only one listing result exists, retain up to two stream alternatives from it.
- Existing validation still limits actual transport candidates to two per category and requires the bounded HLS/DASH/Range proof from Phase79.

## Stremio changes

- Select up to two real catalogue metadata entries compatible with the declared `stream` resource type and `idPrefixes`.
- Validate a direct HTTP(S) stream sample from each selected metadata item, one item at a time. A broken or unavailable first item no longer prevents checking the second real item.
- Stop on terminal authorization, configuration, rate-limit, or Cloudflare outcomes; preserve the relevant HTTP/status evidence.
- No synthetic media IDs, external handoffs, torrent/magnet entries, media downloads, playback, installation changes, or PRIMARY/BACKUP edits are introduced.

## Deterministic regression coverage

Three tests were added to `test/screens/common/source_health_probe_service_test.dart`:

1. QuickJS uses the bounded fallback query only after the generic query returns no usable candidate.
2. QuickJS checks a second real listing result when the first sample media URL is broken.
3. Stremio checks a second real catalogue item when the first direct media URL is broken.

The full focused source-health suite uses fake QuickJS runtimes and fake Dio responses; no live provider endpoints are contacted by these tests.

## CI acceptance

**Accepted.** Implementation and tests passed on commit `c57b53e4be9db82f6eba8285dbc0091ef8d04777`:

- Android APK CI [#710](https://github.com/m5ham3ds/RAVEN23/actions/runs/53211600174) — SUCCESS.
- Laravel HTTP Integration [#306](https://github.com/m5ham3ds/RAVEN23/actions/runs/53211600117) — SUCCESS.

The implementation was subsequently revalidated on current `main` at `80c3d92acd00285188c67e1cf91f1860dc3f6025`; the intervening commits changed the unrelated Phase39 support-ticket UI only:

- Android APK CI [#713](https://github.com/m5ham3ds/RAVEN23/actions/runs/53215618285) — SUCCESS. Flutter Analyze passed; 108 focused Flutter test files completed with `All tests passed` (950 tests); all six focused Android unit-test classes passed (62 test methods); ARM64-only APK build and APK audit passed.
- Laravel HTTP Integration [#309](https://github.com/m5ham3ds/RAVEN23/actions/runs/53215618325) — SUCCESS.
- APK artifact [`RAVEN23-apk`](https://github.com/m5ham3ds/RAVEN23/actions/runs/53215618285) — artifact ID `18432132956`, archive size 45,278,084 bytes. The audited APK payload was 47,788,665 bytes (45.57 MiB), with `arm64-v8a` only.

An intermediate, unrelated Android Analyze failure occurred on Phase39 support-ticket work in run [#712](https://github.com/m5ham3ds/RAVEN23/actions/runs/53215151015): `support_tickets_screen.dart` imported a nonexistent `../data/sources/laravel_api.dart`, leaving `LaravelApi` undefined. The follow-up Phase39 fix `80c3d92` corrected the import; current-main CI #713 and Laravel #309 both pass. No source-health code was involved in that failure.

## Scope and limitations

- Healthy still means a bounded sample media transport check succeeded; it does **not** mean the media was decoded or played.
- These CI tests validate deterministic contracts, not current availability of every live third-party host.
- The APK uses the CI development-signing configuration. CI does not constitute production signing, a production deployment, or physical-device playback acceptance.
- Read-only source preferences and the Phase80 per-batch/per-host concurrency, per-source deadline, cancellation, retry and host-policy guardrails remain in force.

## Follow-up

The next source-health gap is multi-catalog Stremio coverage: the current probe stops after the first usable catalogue even when the manifest declares separate movie, series, or anime catalogues. Phase82 will address that gap with a bounded per-category catalogue selection and independent evidence, without inventing media IDs or unbounded catalogue crawling.
