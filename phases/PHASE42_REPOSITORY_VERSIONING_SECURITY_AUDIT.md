# RAVEN23 — Phase 42: Repository Versioning, Integrity & Security

**التاريخ:** 2026-11-07  
**الحالة:** COMPLETE — exact-head CI/Release accepted 2027-01-02  
**نقطة العمل:** أرشيف Phase 41 الحالي، بناءً على توجيه المستخدم بالبدء مباشرةً دون انتظار اعتماد Phase 41.  
**الاعتمادات وفق الخطة:** Phase 36 وPhase 37. كانت حالة الاعتماد في وقت إعداد الحزمة pending؛ وقد تجاوزتها لاحقًا نتائج CI المشتركة المسجلة في Tracker لكل من Phase 41–43. قبول Phase42 الحالي مثبت أدناه على الرأس e254c2e3.

## الملفات الحالية التي تم توسيعها

- `lib/video_providers/unified/source_repository_manager.dart`: إدارة المستودعات والمزامنة والمخزن المؤقت وإعدادات التثبيت.
- `lib/video_providers/unified/source_repository_client.dart`: تنزيل الفهارس ووثائق extensions والتحويلات.
- `lib/video_providers/unified/quickjs/quickjs_provider_runtime.dart` و`js_engine.dart`: runtime وشبكة QuickJS.
- `lib/video_providers/unified/stremio_addon_provider.dart`: تنزيل manifest/resources الخاصة بإضافات Stremio.
- `lib/video_providers/unified/vidking_direct_provider.dart`: direct API وseed requests الخاصة بـ VidKing.
- `lib/video_providers/unified/openstream_anime_engine.dart`: AniList/AniZip وAnimePahe وبقية المواقع التي تستخدم Dio مباشرة.
- `lib/video_providers/unified/openstream_web_embed_engine.dart` و`android/.../OpenStreamWebEmbedBridge.kt`: direct HTTP extraction وWebView navigation/subresources.
- `lib/video_providers/unified/unified_source_service.dart`: واجهة الخدمات التي تستخدمها الشاشات.
- `lib/screens/common/source_repositories_screen.dart`: شاشة إدارة المستودعات الحالية.

## الفجوات التي عولجت

- غياب سجل snapshot وبصمة ثابتة لمحتوى المستودع والوثائق التابعة له.
- غياب pin لمراجع GitHub غير المتحركة.
- عدم وجود معاينة فرق قبل التفعيل أو rollback/resume.
- عدم وجود provenance موحد ظاهر للمستخدم.
- توسيع قنوات JavaScript بما يسمح بمسار XHR لا يمر بسياسة المضيف.
- قصور تحقق الشبكة من الوجهات الخاصة والتحويلات وحدود الاستجابة؛ كانت بعض Native engines لا تزال تستخدم Dio/WebView مباشرة خارج السياسة العامة.
- احتمال تسريب query credentials داخل metadata.
- تجاوز زمني منطقي (TOCTOU) حيث يمكن أن يعاد جلب المستودع بعد المعاينة ويُفعّل محتوى مختلف.

## مخاطر متبقية

1. سياسة DNS في Dart تتحقق من العناوين قبل الطلب والتحويل، لكن Dio ينفذ resolution للاتصال بصورة مستقلة؛ DNS rebinding لا يُغلق قطعياً دون adapter يربط العناوين التي جرى التحقق منها باتصال socket. Android WebView لا يتيح للـbridge ربط نتيجة DNS بالـsocket الداخلي؛ لذلك يرفض الـbridge local hostnames وprivate IP literals والنطاقات الخاصة لكل redirect/subresource، لكن تبقى DNS rebinding داخل WebView قيدًا معلنًا.
2. SHA-256 يكشف اختلاف البايتات أو تلف snapshot، لكنه لا يثبت هوية المؤلف أو سلامة المستودع؛ يلزم توقيع ناشر موثوق/سلسلة ثقة مستقلة لادعاء authenticity.
3. تطبيق معاينة غير مثبتة على GitHub commit يظل ذا مرجع متغير عند إعادة تشغيل التطبيق ما لم يثبت المستخدم commit كاملًا؛ snapshot الذي تمت الموافقة عليه محفوظ ويمكن الرجوع إليه.
4. لم تُنفذ Flutter/Dart/Gradle محليًا في بيئة إعداد الحزمة؛ اعتماد التنفيذ مرهون بتشغيل CI.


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
