# PHASE76 — Read-only catalogue health audit and source-preference invariance

**Date:** 2027-01-01  
**Repository:** `m5ham3ds/RAVEN23`  
**Branch:** `main`  
**Starting commit:** `d0c895394c4ac896ebffa37dac996750fd8df7e9`  
**Plan stage:** Phase 1 — remove diagnostic scan side effects.

## 1. Objective and result

Make the administrator's full video SOURCE CATALOG health audit observational with respect to provider installation and app-global search priorities.

**Implemented:** the scan no longer installs providers, uninstalls providers, purges installed keys, or reads/writes/removes/reorders PRIMARY/BACKUP lanes. The scan continues to refresh/read the repository catalogue, filters source-level Hentai/Hanime entries from its candidate set, and tests all remaining catalogue entries whether installed or not.

The separately-confirmed manual “Remove selected” administrator action remains explicit and separate from running the scan.

## 2. Before/after behavior

| Concern | Before Phase76 | After Phase76 |
|---|---|---|
| Safe catalogue entries | Explicitly installed/activated before probing | Probed directly from the catalogue manifest; install state is untouched |
| Excluded Hentai/Hanime entries | Uninstalled as part of the health scan | Excluded only from the scan candidate list |
| Stale blocked install keys | Read and purged during a scan | Not read or modified by the scan |
| PRIMARY/BACKUP lanes | Attempted to remove blocked keys during a scan | Not accessed by the scan controller |
| Disabled-default overrides | Could be removed indirectly when safe sources were installed or changed for excluded sources | Remain exactly as saved |
| Non-installed safe catalogue entries | Installed before scanning | Included in the audit without installation |

The source safety classifier remains source-level. A repository URL mentioning Hentai is not enough to exclude every source in that repository.

## 3. Why uninstalled QuickJS sources can be tested

The health probe passes each candidate's `SourceManifest` directly to `QuickJsProviderRuntime.call()`. The runtime loads the provider script from the manifest's engine endpoint, validates the request URL and response size, and evaluates the provider in its isolated runtime. This path does not check the provider's installed preference key or call an installation API.

The runtime may refresh its provider-script artifact/cache as part of loading a script; that is runtime/catalogue cache material, not an installation or PRIMARY/BACKUP preference mutation. Repository index refresh and revision caching also remain available so the audit can use a current verified catalogue.

## 4. Implementation

- `SourceHealthSessionController` no longer depends on `SourcePriorityManager`.
- Removed every call from the diagnostic scan path to `installSources`, `uninstallSources`, `uninstallSourceKeys`, `installedSourceKeys` and priority-removal helpers.
- `SourceCatalogSafetyPolicy.isExcludedHentai(source)` is retained as the sole candidate filter for source-level Hentai/Hanime exclusions.
- Renamed the UI/session counter from `activatedCatalogSourceCount` to `safeCatalogSourceCount`; legacy snapshots still read the old field as a fallback, while new snapshots persist the accurate count.
- Corrected the confirmation dialog: it says that the catalogue is refreshed and safe sources are tested without installing/uninstalling or changing PRIMARY/BACKUP.
- Added an injectable test constructor for the controller so the side-effect boundary can be exercised with fake catalogue/probe services.

## 5. Regression coverage

The added `deep catalogue health scan is read-only and tests uninstalled safe sources` test:

1. Seeds installed-source keys and disabled-default overrides.
2. Seeds all three PRIMARY and BACKUP lanes, including Hentai/Hanime stable keys, to verify that the scan does not perform any cleanup or reordering.
3. Supplies two safe catalogue providers that are not installed and one source-level excluded Hentai provider.
4. Runs a full administrator video scan against a fake catalogue and probe.
5. Verifies that both safe non-installed providers are probed, the Hentai provider is excluded, no installation/uninstallation/priority mutation method is called, and the saved installation/disabled/PRIMARY/BACKUP preference values are byte-for-byte unchanged.

The test is added to `test/provider_health_session_controller_test.dart`, which is already part of the scoped formatter and focused Flutter CI inventories. No additional CI inventory entry is required.

## 6. Guardrails

- Preserve the current exact source-catalogue order when creating the candidate list; callback completion order must not reorder results.
- Keep the existing maximum of three source probe workers.
- Keep source-level Hentai/Hanime exclusions, without deleting their persisted identities.
- Never use a health response to mutate PRIMARY or promote a source into BACKUP.
- Keep manual administrator removal an explicit, separately-confirmed action.
- Mihon remains excluded from Check server status under PHASE75.

## 7. Files changed

- `lib/screens/common/source_health_session_controller.dart`
- `lib/screens/common/server_status_screen.dart`
- `test/provider_health_session_controller_test.dart`
- `phases/PHASE75_SOURCE_HEALTH_AUDIT_AND_MIHON_SCAN_EXCLUSION.md`
- `phases/IMPLEMENTATION_TRACKER_PHASE36_58.md`
- `phases/README_MASTER_IMPLEMENTATION.md`
- `phases/README_CHANGED_FILES.txt`
- `phases/MASTER_SOURCE_CATALOG_AND_VALIDATION_MATRIX.md`
- `phases/RAVEN23_SOURCE_PRIORITY_AND_SCAN_ORDER_GUARDRAILS.md`
- `phases/PHASE76_READ_ONLY_SOURCE_CATALOG_HEALTH_AUDIT.md` (this report)

## 8. Validation boundary

The previous Phase75 baseline CI completed successfully (Android APK build and Laravel HTTP Integration both passed). Those runs do not validate Phase76. The new Phase76 commit requires a fresh formatting, Analyze, focused Flutter test, Android contract and ARM64 APK run. No live source playback is inferred from a fake-probe regression test.

Phase76 is complete only when the new regression test and full configured CI gate pass. The follow-up work on accurate empty-result/partial-category classifications, bounded retries, shared/per-host concurrency and engine-specific content validation remains in later phases; it is intentionally not folded into this first read-only correction.


## 9. CI acceptance — PHASE76 (2027-01-01)

The Phase76 commit afdbc105b9294f1cd134257bd440b0d90d05f626 completed its own push-triggered CI successfully:

- Android run [#53088737730](https://github.com/m5ham3ds/RAVEN23/actions/runs/53088737730): formatting, Flutter Analyze, focused Flutter tests, Gradle Wrapper generation, Android ABI/offline contract tests, ARM64 Release APK build, APK ABI/size audit and artifact uploads all passed.
- Laravel HTTP Integration [#53088737761](https://github.com/m5ham3ds/RAVEN23/actions/runs/53088737761): passed.
- APK artifact RAVEN23-apk, artifact ID 18382310625, uploaded archive size 45,222,458 bytes.
- The APK was built and audited in CI's development-signing configuration. Physical-device installation/playback acceptance and production-signing compatibility are not implied.
