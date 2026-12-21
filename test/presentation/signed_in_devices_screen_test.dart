import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/core/cache/cache_policy.dart';
import 'package:raven23/data/repositories/device_repository.dart';
import 'package:raven23/screens/user/signed_in_devices.dart';
import 'package:raven23/translations/codegen_loader.g.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_dio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // EasyLocalization persists locale preferences; install the test channel
    // before its initializer reads SharedPreferences.
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('renders the device sessions returned by the Laravel contract',
      (tester) async {
    final adapter = FakeDioAdapter()
      ..enqueueJson({
        'success': true,
        'devices': [
          {
            'id': 21,
            'device_id': 'phone-installation-id',
            'device_name': 'Honor X9c',
            'platform': 'android',
            'created_at': '2026-12-20T10:00:00Z',
            'last_used_at': '2026-12-21T01:30:00Z',
            'expires_at': null,
            'current': true,
          },
          {
            'id': 22,
            'device_id': 'tv-installation-id',
            'device_name': 'Android TV',
            'platform': 'tv',
            'created_at': '2026-12-19T10:00:00Z',
            'last_used_at': '2026-12-20T20:00:00Z',
            'expires_at': null,
            'current': false,
          }
        ],
      });
    final dio = Dio(BaseOptions(
      baseUrl: 'http://backend.test/api/v1/',
    ))..httpClientAdapter = adapter;
    addTearDown(dio.close);

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en'), Locale('ar')],
        startLocale: const Locale('en'),
        path: 'assets/translations',
        assetLoader: const CodegenLoader(),
        saveLocale: false,
        child: Builder(
          builder: (context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: SignedInDevicesScreen(
              repository: DeviceRepository(dio),
              owner: 'user:7',
            ),
          ),
        ),
      ),
    );

    // The HTTP adapter resolves deterministically. Bounded frames avoid
    // waiting on any indeterminate animations in page scaffolding.
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.uri.path, '/api/v1/user/devices');
    expect(adapter.requests.single.extra['sessionOwner'], 'user:7');
    expect(adapter.requests.single.extra['cachePolicy'], CachePolicy.noStore);
    expect(find.text('Signed-in devices'), findsOneWidget);
    expect(find.text('Honor X9c'), findsOneWidget);
    expect(find.text('Android TV'), findsOneWidget);
    expect(find.textContaining('On this device'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
