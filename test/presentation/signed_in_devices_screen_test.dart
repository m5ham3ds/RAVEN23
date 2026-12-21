import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/data/models/auth_requests.dart';
import 'package:raven23/presentation/session/auth_runtime.dart';
import 'package:raven23/screens/user/signed_in_devices.dart';
import 'package:raven23/services/auth_session_controller.dart';
import 'package:raven23/translations/codegen_loader.g.dart';

import '../support/session_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SessionHarness harness;

  setUp(() async {
    // SessionHarness installs the SharedPreferences test channel first.
    // EasyLocalization.ensureInitialized reads SharedPreferences during init.
    harness = await SessionHarness.create();
    await EasyLocalization.ensureInitialized();
    AuthRuntime.configure(harness.session);
    AuthSessionController.instance.initialize();
    await harness.session.restore();
  });

  tearDown(() async {
    await harness.dispose();
  });

  testWidgets('shows sessions returned by the authenticated Laravel endpoint',
      (tester) async {
    harness.adapter.enqueueJson(authFixture(id: 7));
    await harness.session.signIn(
      const LoginRequest(email: 'owner@example.com', password: 'password'),
    );
    harness.adapter.enqueueJson({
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

    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en'), Locale('ar')],
        path: 'assets/translations',
        assetLoader: const CodegenLoader(),
        saveLocale: false,
        child: Builder(
          builder: (context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: const SignedInDevicesScreen(),
          ),
        ),
      ),
    );
    // The page uses an indeterminate progress indicator while its request is
    // pending. pumpAndSettle waits forever when a request does not complete,
    // hiding the actual contract failure behind the widget-test timeout.
    // Advance a bounded number of frames, then assert that the request finished
    // and the response was rendered.
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      harness.adapter.requests.map((request) => request.uri.path),
      contains('/api/v1/user/devices'),
    );
    expect(find.text('Signed-in devices'), findsOneWidget);
    expect(find.text('Honor X9c'), findsOneWidget);
    expect(find.text('Android TV'), findsOneWidget);
    expect(find.text('On this device'), findsOneWidget);
    expect(harness.adapter.requests.last.uri.path, '/api/v1/user/devices');
    expect(
      harness.adapter.requests.last.headers['Authorization'],
      'Bearer 7|sanitized-test-token',
    );
    expect(harness.adapter.requests.last.extra['sessionOwner'], 'user:7');
  });
}
