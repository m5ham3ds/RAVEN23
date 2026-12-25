# PHASE71 — Verify persisted source manifests without typed-model drift

- Date: 25 December 2026
- Repository: `m5ham3ds/RAVEN23`
- Branch: `main`
- Status: integrity fix committed; CI validation pending.

## Confirmed defect

The playback cache-first test exposed `Repository revision manifest integrity check failed` when a new artifact-store instance reopened a revision saved to disk. The revision's manifest hash was computed from the sanitized JSON snapshot written by `saveRevision()`, but `loadRevision()` parsed that snapshot into typed Dart model objects and then serialized those objects again to calculate the hash. Parser defaults and legacy engine-type normalization can make the reconstructed JSON differ from the original persisted snapshot even though the saved bytes and document hashes are intact.

## Changes

- Disk-backed revision loading now calculates the manifest hash from the persisted `manifest` JSON object itself, matching the snapshot that was originally hashed and stored.
- In-memory revisions retain their original typed-object hash path because no disk JSON exists in that mode.
- Existing document body SHA-256 checks, document-index hash, manifest hash comparison, path validation, and repository revision retention remain enabled.
- No trust check was weakened and no invalid manifest is accepted without matching its stored SHA-256 digest.

## Regression coverage

The PHASE68 playback test now explicitly:
1. writes a revision to a temporary persistent artifact directory;
2. creates a second artifact-store instance, simulating a process restart;
3. reads the stored revision and checks its source catalogue and installed-by-default flag;
4. starts cache-first playback while a repository refresh is deliberately blocked.

## Validation

| Gate | Status |
|---|---|
| Source repository manager regression | Pending CI |
| Flutter analyzer / focused test inventory | Pending CI |
| ARM64 APK build | Pending CI |
| Physical playback on Honor Android device | Not run |
| Slow/offline repository playback on device | Not run |

The phase is not accepted until the regression test, APK build, and physical playback smoke test pass.
