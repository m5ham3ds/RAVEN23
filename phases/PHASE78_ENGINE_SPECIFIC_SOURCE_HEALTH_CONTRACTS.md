# PHASE78 — Engine-specific health contracts and deterministic fixtures

Date: 2027-01-01  
Repository: m5ham3ds/RAVEN23  
Branch: main  
Plan stage: Phase 4 — align each health probe with the actual execution contract of its provider engine.  
Accepted baseline: PHASE77, main commit fe038884f384c6eed17345d3afb522fba4c9d703.

## 1. Objective

Stop treating a valid manifest or a responding seed endpoint as equivalent to a working content route. Each probe must exercise only the engine contract that can be tested without inventing a title, identifier, authentication value or user preference.

PHASE76's read-only catalogue invariant and PHASE77's evidence vocabulary remain mandatory.

## 2. Stremio — manifest, catalog and stream contract

The deep health probe now follows this bounded sequence:

1. Fetch and validate the add-on manifest. Validate the add-on ID, resource declarations, optional root types/ID prefixes, catalog declarations, and resource-list bounds. Honor behaviorHints.configurationRequired and the source's saved configuration flags.
2. Find a catalog resource and a catalog entry that has no required extra parameters. If the add-on exposes no usable default catalog, report only Reachable; do not fabricate a search query or media ID.
3. Fetch the default catalog and validate its metas response. An empty list is Reachable / emptySearchResults, not Healthy.
4. Select the first metadata item whose type and ID are compatible with a declared stream resource. Honor root/resource types and idPrefixes using the same distinctions as the repository manifest parser.
5. Request that exact stream/{type}/{id}.json resource. Count only direct HTTP(S) url entries with a valid host and no embedded user credentials.

A stream response is Healthy only when at least one direct URL was extracted. A valid catalog item whose stream resource fails or contains no direct URL is Partial; HTTP 401/403/429/5xx and Cloudflare retain their classified evidence and HTTP status per category. An empty catalog is Reachable.

Torrent/infoHash, magnet, YouTube and external-link entries are deliberately not counted as direct playable streams. The current RAVEN23 Stremio adapter has no torrent/debrid or external-link resolver, and its playback contract returns only direct HTTP(S) URL streams. No fake IMDb/TMDB ID or title is created during a diagnostic scan.

## 3. VidKing contracts

- VidKing Direct has no stable media-specific sample without a concrete TMDB ID, episode coordinates and seed. The health probe therefore checks only the fixed /seed API endpoint without inventing a media ID.
- An HTTP 400/422 response that indicates a missing media ID is Reachable / apiRequiresMedia, not Healthy or Failed.
- VidKing WebView remains a site-origin reachability check. It is not conflated with VidKing Direct stream extraction.

## 4. Web Embed and Anime Site contracts

- Web Embed validates the declared homepage/movie/TV URL and checks only the origin, not a fabricated title/player path.
- Anime Site checks the normalized homepage origin, not a guessed search/title route.
- Both use HEAD first. A bounded GET fallback occurs only when the origin explicitly rejects HEAD with 405 or 501; a genuine 404/403/429/5xx result is preserved and does not trigger a second request.
- These website checks remain Reachable evidence only. They do not claim that a playable media stream has been found.

Unsupported, native and legacy engines with no safe health contract remain Not tested, and are not counted as offline.

## 5. Security and read-only invariants

All HTTP checks continue to use the shared SourceHostPolicy and the probe's safe request path:
- public HTTP(S) destinations only; private/reserved addresses and embedded credentials are rejected;
- redirect targets are validated independently and HTTPS downgrade is rejected;
- response bodies are streamed and capped at 512 KiB;
- existing connect/send/receive and stream timeouts remain in force.

PHASE78 does not install/uninstall providers, alter disabled-default overrides, purge source identities, or read/write/reorder Movies/Series/Anime PRIMARY/BACKUP entries. Safe Hentai/Hanime filtering remains candidate-only, and Mihon remains excluded from Check Server Status.

## 6. Deterministic regression coverage

The existing focused test file test/screens/common/source_health_probe_service_test.dart now uses a fake Dio HttpClientAdapter and a DNS-disabled test-only SourceHostPolicy; no live external site is contacted.

Fifteen engine-contract tests cover:
- Stremio manifest → catalog → direct stream, plus empty catalog;
- required add-on setup, configuration-page redirects and Cloudflare challenge;
- resource type/ID-prefix mismatches, including root prefixes on string resources;
- torrent, magnet and external-link filtering;
- HTTP 429 evidence on the Stremio stream resource;
- VidKing Direct's expected 422-without-media-ID reachability state and VidKing WebView origin-only check;
- Web Embed HEAD→GET only on 405/501 and no fallback on a real 404;
- Anime Site homepage-origin-only behavior;
- unsupported engines making no network request.

The test file retains its existing QuickJS and worker-order regression cases. These fixtures verify request routes and classification; they do not validate live add-on availability.

## 7. Explicit remaining work

PHASE78 does not fetch or decode the extracted media URL. Bounded HTTP Range checks for progressive media, HLS playlist validation, DASH manifest/init-segment validation, shared global/per-host worker budgets, an overall per-source deadline and a single bounded transient retry with Retry-After handling remain later work. No physical-device playback claim is made.

## 8. Validation boundary

Formatting, Flutter Analyze, the focused Flutter suite, Android ABI/offline contracts, ARM64 APK build/audit, and Laravel HTTP Integration must pass for PHASE78's own commit before this phase is accepted. CI success still does not prove physical-device installation, production signing, URL fetching, decoding or playback.
