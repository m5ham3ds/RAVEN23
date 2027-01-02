# RAVEN23 — Phase 42: Repository Versioning, Integrity & Security

**التاريخ:** 2026-11-07  
**الحالة:** COMPLETE — exact-head CI/Release accepted 2027-01-02  
**نقطة العمل:** أرشيف Phase 41 الحالي، بناءً على توجيه المستخدم بالبدء مباشرةً دون انتظار اعتماد Phase 41.  
**الاعتمادات وفق الخطة:** Phase 36 وPhase 37. كانت حالة الاعتماد في وقت إعداد الحزمة pending؛ وقد تجاوزتها لاحقًا نتائج CI المشتركة المسجلة في Tracker لكل من Phase 41–43. قبول Phase42 الحالي مثبت أدناه على الرأس e254c2e3.

## الهدف

توفير تاريخ موثوق وقابل للتدقيق لتحديثات المستودعات، وإظهار التغييرات قبل اعتمادها، وإتاحة الرجوع، مع تقليل صلاحيات JavaScript وتحجيم مخاطر SSRF والتنزيلات غير المحدودة.

## حدود التنفيذ

- توسيع `SourceRepositoryManager` و`SourceRepositoryClient` الحاليين؛ لا إنشاء مسار مزامنة موازٍ.
- تخزين snapshot محلي خاص بالتطبيق مع SHA-256، وقت الجلب وآخر تحقق، HTTP status، ETag وLast-Modified، المرجع والـ commit عند توفرهما.
- حفظ المستندات التي تم جلبها ونسخ سكربتات المصادر حسب البصمة، مع حد احتفاظ 20 إصدارًا للمستودع و20 سكربتًا لكل مصدر.
- دعم GitHub Raw pin باستخدام commit SHA كامل من 40 خانة فقط.
- توفير معاينة تغييرات وتطبيق نفس الوثائق التي وافق عليها المستخدم، وتراجع إلى نسخة سابقة واستئناف التحديثات.
- إظهار provenance والتكرار للمراجعة دون حذف أو تعطيل تلقائي.
- حصر QuickJS في قنوات المضيف المطلوبة، وتعطيل `XMLHttpRequest` الأصلي.
- فرض سياسة URL/DNS/redirect/response size/timeouts على مستودعات المصادر وQuickJS وStremio.

## معايير القبول

1. يمكن قراءة SHA-256 ومعلومات التحقق وإصدارات المستودع.
2. يمكن مقارنة تحديث مرشح واعتماده بنفس البايتات التي تمت معاينتها.
3. يمكن الرجوع إلى آخر snapshot محفوظ ثم استئناف التحديث الطبيعي.
4. لا تُقبل روابط محلية أو شبكات خاصة أو تحويلات إلى وجهات محظورة.
5. لا تتجاوز الإضافات قنوات QuickJS الأربع المحددة ولا تستخدم XHR الأصلي.
6. لا تكشف بيانات الاعتماد في metadata أو السجلات أو snapshots.
7. يمر تحليل Flutter والاختبارات المحددة وبناء Release ARM64 في CI.

## خارج النطاق

- اعتبار SHA-256 توقيعًا أو إثباتًا لموثوقية ناشر الإضافة.
- حذف النسخ المتشابهة تلقائيًا.
- ضمان الحماية القطعية من DNS rebinding دون ربط DNS بالـ socket الفعلي.
- تشغيل المجموعة الكاملة من اختبارات Flutter في كل بناء APK.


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
