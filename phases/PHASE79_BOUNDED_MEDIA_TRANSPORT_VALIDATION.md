# PHASE79 — Bounded media transport validation

Date: 2027-01-01  
Repository: m5ham3ds/RAVEN23  
Branch: main  
Base: Phase78 accepted at \`7c97c57184ec4c7235551527c781367f7aa33ed2\`.

## Objective
A source is Healthy only when an actual sample URL returned by QuickJS or Stremio passes a bounded transport check. This does not claim decoding or playback.

## Protocol checks
- Progressive MP4/WebM: GET Range bytes=0-0; require HTTP 206, matching Content-Range and a non-empty byte sample. HTTP 200 that ignores Range is Partial.
- HLS: fetch one playlist (512 KiB cap), optionally follow one master variant, locate one media segment/part and validate only its first byte range.
- DASH: parse bounded MPD XML, select the first Period/AdaptationSet/Representation, resolve BaseURL and validate one initialization resource/range. Expand RepresentationID/Bandwidth only when the chosen representation provides them.
- At most two direct stream candidates are checked per category.

## Security and read-only invariants
All URLs and redirects use SourceHostPolicy. HLS variants/segments and DASH BaseURL/initialization references cannot downgrade an HTTPS parent to HTTP. Each response remains streamed and capped at 512 KiB; Range-ignored 200 responses are sampled only to 4 KiB. No provider headers are forwarded. No media is decoded, played, stored or promoted. Provider install state and PRIMARY/BACKUP order are unchanged.

## Persisted-session migration
Previous video Healthy results without mediaTransportValidated downgrade to Partial (or Reachable when no sample result existed); category evidence migrates similarly. Mihon manga-source health results are explicitly excluded from this video-only migration.

## Deterministic tests
Fake-Dio fixtures cover QuickJS HLS/Range, Stremio master→variant→segment, DASH→initialization resource, Range-ignored HTTP 200, HTTPS-child downgrade rejection and legacy-result migration. A QuickJS controller regression also proves an unvalidated media URL cannot be reported Healthy. No live providers are contacted.

## Deferred
Next phase: shared global/per-host worker budgets, per-source deadlines, cancellation propagation and one bounded transient retry honoring Retry-After. CI acceptance completed on 2027-01-01 at commit `7f81c320ea187fb29d0cb936a25fc2ef4eeb2681`: Android CI [#53156249545](https://github.com/m5ham3ds/RAVEN23/actions/runs/53156249545) passed 35/35 steps, including Flutter Analyze, 106 focused test files, Android ABI/offline contracts, ARM64 APK build and audit. The `RAVEN23-apk` artifact archive measured 45,247,978 bytes. Laravel HTTP Integration [#53156249561](https://github.com/m5ham3ds/RAVEN23/actions/runs/53156249561) passed 18/18 steps. CI APK signing is developmental; CI acceptance does not imply physical-device playback. The transport-outcome helper now has an explicit non-validated default constructor so strict analysis has no unused optional parameter.
