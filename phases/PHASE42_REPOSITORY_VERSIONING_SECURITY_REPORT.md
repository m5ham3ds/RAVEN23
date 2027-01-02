# RAVEN23 — Phase 42: Repository Versioning, Integrity & Security

**التاريخ:** 2026-11-07  
**الحالة:** COMPLETE — exact-head CI/Release accepted 2027-01-02  
**نقطة العمل:** أرشيف Phase 41 الحالي، بناءً على توجيه المستخدم بالبدء مباشرةً دون انتظار اعتماد Phase 41.  
**الاعتمادات وفق الخطة:** Phase 36 وPhase 37. كانت حالة الاعتماد في وقت إعداد الحزمة pending؛ وقد تجاوزتها لاحقًا نتائج CI المشتركة المسجلة في Tracker لكل من Phase 41–43. قبول Phase42 الحالي مثبت أدناه على الرأس e254c2e3.

## ملخص

تم تجهيز تنفيذ Phase 42 وفق نطاق الـBlueprint: تاريخ إصدارات المستودعات وSHA-256، provenance، pin لمرجع GitHub ثابت، معاينة/تطبيق snapshot نفسه، rollback/resume، duplicate review، QuickJS bridge محدود، وسياسة وجهات/تحويلات/حجم/مهلة على مسارات المستودعات وQuickJS وStremio وVidKing Direct وOpenStream Anime؛ كما أضيف فحص private/local داخل Android WebView ورفض التنزيلات/التنقلات غير HTTP(S).

## نطاق التحقق المنجز في بيئة إعداد الحزمة

- مراجعة الخطة وtracker وحدود الاعتماد.
- مراجعة الملفات الحالية وتوسيع الأنظمة الموجودة بدل إنشاء منظومة ثانية.
- فحص اتساق ملفات CI وتحديد قائمة الاختبارات الإحدى عشرة ومساراتها.
- إصلاح عداد طلبات اختبار preview حتى يتحقق الاختبار فعليًا من عدم وجود fetch ثانٍ بعد الموافقة.
- تضمين توثيق المخاطر المتبقية وقيود DNS rebinding وSHA-256.

تغطي سياسة الشبكة: repository، QuickJS، Stremio، VidKing Direct وOpenStream Anime/Web Embed. اختبار `vidking_direct_provider_test.dart` موجود ضمن البوابة لتغطية حارس API، ولا يُعد بديلاً عن اعتماد Phase41 كاملًا.

## ما لم يتم التحقق منه

لم تتوفر أوامر `flutter` أو `dart` في بيئة تجهيز الحزمة؛ لذلك لم يتم تشغيل `dart format` أو `flutter analyze` أو `flutter test` أو Gradle. لا يوجد Release APK Phase42 في هذه الحزمة، ولا تُعتبر المرحلة Passed/Accepted.

## المطلوب لإغلاق المرحلة

- CI Analyze دون errors/warnings مانعة.
- اجتياز مجموعة الاختبارات المحددة ذات الملفات الإحدى عشرة.
- نجاح Release ARM64 APK وABI audit.
- مراجعة ملاحظات الأمان المتبقية، خصوصًا أن منع DNS rebinding القطعي يتطلب ربط DNS بالاتصال الفعلي؛ Android WebView لا يتيح هذا الربط للـbridge، لذلك يرفض العناوين المحلية وIP literals لكنه لا يدّعي ضمانًا ضد DNS rebinding على شبكة WebView الداخلية.
- Phase41 لا تزال Implementation prepared / CI pending؛ بدأ Phase42 بتوجيه مباشر من المستخدم، ولا يعني ذلك اعتماد Phase41.

**الحالة النهائية:** Implementation prepared — CI pending.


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
