# RAVEN23 — Phase 42: Repository Versioning, Integrity & Security

**التاريخ:** 2026-11-07  
**الحالة:** COMPLETE — exact-head CI/Release accepted 2027-01-02  
**نقطة العمل:** أرشيف Phase 41 الحالي، بناءً على توجيه المستخدم بالبدء مباشرةً دون انتظار اعتماد Phase 41.  
**الاعتمادات وفق الخطة:** Phase 36 وPhase 37. كانت حالة الاعتماد في وقت إعداد الحزمة pending؛ وقد تجاوزتها لاحقًا نتائج CI المشتركة المسجلة في Tracker لكل من Phase 41–43. قبول Phase42 الحالي مثبت أدناه على الرأس e254c2e3.

## إضافات

- revision artifact store وhost policy.
- repository provenance and duplicate review.
- version pin، preview، apply، rollback، resume.
- App-private provider script hash storage.
- security boundaries لقنوات QuickJS وXHR.
- حدود payload/redirect/timeout/DNS وإلغاء التنزيل التدريجي.

## تعديلات

- مدير المستودعات والخدمة والعميل.
- QuickJS runtime / JS engine.
- Stremio provider.
- VidKing Direct provider وOpenStream Anime/Web Embed engines.
- Android WebView bridge: حظر local/private literals على التنقلات والموارد الفرعية.
- شاشة إدارة المستودعات.
- Android CI وDart format script.
- Manager / revision / host / Stremio / VidKing Direct security tests؛ أضيف اختبار رفض Anime host ذي DNS خاص ضمن host policy test.

## التراجع

1. أعد الملفات المذكورة في هذا السجل إلى نسخة Phase41 الأساسية إذا استدعى الأمر.
2. إزالة ملفات `source_repository_revision.dart` و`source_host_policy.dart` بعد إعادة جميع مراجعها إلى الحالة السابقة فقط.
3. مفاتيح SharedPreferences الجديدة: `unified_source_repository_pins_v1` و`unified_source_repository_rollback_v1`. لا تحذف سجل artifact store من جهاز المستخدم في rollback آلي؛ يمكن تجاهله وإزالته فقط ضمن إجراء ترحيل/تنظيف منفصل واضح.
4. مجلد `source_repository_artifacts` app-private؛ لا يتشارك مع ملفات المستخدم ولا يحذف تلقائيًا أثناء استعادة الكود.
5. أعد workflow وقائمة التنسيق إلى نسخة Phase41 فقط عند الرجوع الكامل.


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
