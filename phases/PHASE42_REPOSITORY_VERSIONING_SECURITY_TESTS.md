# RAVEN23 — Phase 42: Repository Versioning, Integrity & Security

**التاريخ:** 2026-11-07  
**الحالة:** COMPLETE — exact-head CI/Release accepted 2027-01-02  
**نقطة العمل:** أرشيف Phase 41 الحالي، بناءً على توجيه المستخدم بالبدء مباشرةً دون انتظار اعتماد Phase 41.  
**الاعتمادات وفق الخطة:** Phase 36 وPhase 37. كانت حالة الاعتماد في وقت إعداد الحزمة pending؛ وقد تجاوزتها لاحقًا نتائج CI المشتركة المسجلة في Tracker لكل من Phase 41–43. قبول Phase42 الحالي مثبت أدناه على الرأس e254c2e3.

## بوابة الاختبارات المحددة

يُشغّل workflow أحد عشر ملفًا فقط، مع `--timeout 30s` لكل test و`--concurrency=4` وحد 10 دقائق للخطوة. لا يجري تشغيل Flutter full suite أو دفعات UI غير مرتبطة بمسار المصادر.

1. `test/video_providers/source_contracts_test.dart`
2. `test/video_providers/source_engine_contract_test.dart`
3. `test/video_providers/source_repository_manager_test.dart`
4. `test/video_providers/unified/quickjs_source_engine_test.dart`
5. `test/video_providers/source_repository_parser_test.dart`
6. `test/video_providers/source_repository_client_test.dart`
7. `test/video_providers/stremio_addon_provider_test.dart`
8. `test/video_providers/source_repository_revision_test.dart`
9. `test/video_providers/source_host_policy_test.dart`
10. `test/video_providers/quickjs_bridge_security_test.dart`
11. `test/video_providers/vidking_direct_provider_test.dart`

## التغطية المضافة مباشرةً لـ Phase 42

- persist/reload revisions، SHA-256، previous hash، retention limits، عدم استهلاك التاريخ عند تحقق المحتوى نفسه.
- كشف تلف bytes قبل استخدام snapshot، منع body path traversal، وتنقية query credentials وconfig secrets.
- pin/unpin GitHub full commit وتصدير schema v3.
- preview/apply/rollback/resume، والتحقق من عدم إعادة طلب المستودع بعد preview approval.
- رفض loopback/private/local/IP-mapped/NAT64/6to4/special IPv6 ومضيف يحل إلى عنوان خاص.
- منع redirect إلى loopback في Stremio، والتحويل الآمن بالمستودعات ومحرك QuickJS وVidKing وAnime.
- OpenStream Anime: إثبات عدم خروج طلب AniList عندما يحلّ DNS إلى عنوان خاص.
- VidKing Direct: حماية API/seed من عناوين خاصة وتحويلات غير آمنة.
- WebView bridge: كود Android يفحص local/private literals لكل تنقل وطلب فرعي؛ اختباره الفعلي يتطلب بناء Android وCI.
- إبقاء قنوات QuickJS الأربع فقط وتعطيل XHR الأصلي.

## حالة التنفيذ

الاختبارات مكتوبة ومدرجة بالبوابة؛ **لم تُشغّل بعد في بيئة البناء هذه** لعدم توفر Flutter/Dart SDK. نجاح الاختبارات أو Analyze أو Release لم يُدّعَ. CI التالي يجب أن يجتاز Analyze والملفات الإحدى عشرة وبناء Release ARM64 وفحص ABI.


## Final CI acceptance — 2 January 2027

- **Accepted source head:** `e254c2e30c0e23162a96f167ebdb3514096f49f9`.
- **Android Release gate:** [RAVEN23 Android CI #742](https://github.com/m5ham3ds/RAVEN23/actions/runs/53247702790) — **SUCCESS, 36/36 steps**.
- **Laravel HTTP integration:** [#338](https://github.com/m5ham3ds/RAVEN23/actions/runs/53247702798) — **SUCCESS, 18/18 steps**.
- Flutter analyzer passed; the routine focused Flutter pre-build suite completed **962 tests, 0 failures**.
- The dedicated Phase42 group ran the exact **11 required files**, completed **115 tests, 0 failures**, and exited with code 0.
- Android Gradle ABI/offline-download contract tests passed; Gradle reported `BUILD SUCCESSFUL`. ARM64-only APK size/payload audit, package audit and artifact uploads passed.
- APK artifact: `18446106606` (`RAVEN23-apk`, archive **45,281,702 bytes**). The build report records the uncompressed APK as **47,791,565 bytes (45.58 MiB)**; these are different measurements, not a mismatch.
- Build report/diagnostics artifact: `18446116493` (206,929 bytes). Focused pre-build diagnostics: `18444769641` (77,240 bytes). Dart format patch: `18446565026` (110,674 bytes).
- A stale test expectation on the upstream `enabled=false` flag was corrected: a source explicitly selected by the user must still dispatch; the updated contract verifies engine dispatch rather than incorrectly expecting a preflight-disabled result. The final commit is the one accepted above.

**Disposition:** Phase42 implementation and exact-head CI/Release are accepted. This does not prove live provider availability, actual media playback, or physical-device WebView behavior.

### Accepted limitations — not silently waived

1. The Dart host policy validates DNS before requests and redirects, but Dio performs its own socket resolution; complete DNS-rebinding prevention requires pinning the verified resolution to the actual socket. Android WebView's internal socket resolution cannot be bound by its bridge, so local/private hosts and redirects are rejected but DNS rebinding inside WebView remains a documented limitation.
2. SHA-256 proves byte consistency/integrity of a stored snapshot; it does not authenticate the repository author or prove upstream trust. A separate publisher signature/trust-root system would be needed for that claim.
3. Device testing of WebView navigation/subresources and live source playback remains separate. Contract/transport CI is not a `Playback Verified` result.
