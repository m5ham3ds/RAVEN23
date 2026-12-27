import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/video_providers/source_catalog_bootstrap_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('catalogue bootstrap stays dormant until browsing is enabled', () async {
    final runtime = SourceCatalogBootstrapRuntime(
      retryDelay: const Duration(days: 1),
      successVisibleDuration: const Duration(days: 1),
    );
    var attempts = 0;
    runtime.configure(() async {
      attempts++;
    });

    expect(runtime.phase, SourceCatalogSyncPhase.idle);
    expect(runtime.isVisible, isFalse);
    expect(runtime.isBrowsingEnabled, isFalse);

    await runtime.start();
    await runtime.onNetworkAvailable();
    await runtime.onResume();
    expect(attempts, 0);
    expect(runtime.isReady, isFalse);

    await runtime.setBrowsingEnabled(true);
    expect(attempts, 1);
    expect(runtime.isReady, isTrue);
    expect(runtime.phase, SourceCatalogSyncPhase.success);
    expect(runtime.isVisible, isTrue);

    runtime.dispose();
  });

  test('verified local catalogue initializes silently without a banner', () async {
    final runtime = SourceCatalogBootstrapRuntime(
      retryDelay: const Duration(days: 1),
      successVisibleDuration: const Duration(days: 1),
    );
    var localChecks = 0;
    var attempts = 0;
    runtime.configure(
      () async {
        attempts++;
      },
      hasVerifiedLocalCatalog: () async {
        localChecks++;
        return true;
      },
    );

    await runtime.setBrowsingEnabled(true);

    expect(localChecks, 1);
    expect(attempts, 1);
    expect(runtime.isReady, isTrue);
    expect(runtime.phase, SourceCatalogSyncPhase.idle);
    expect(runtime.isVisible, isFalse);

    runtime.dispose();
  });

  test('failed catalogue setup retries after connectivity returns', () async {
    final runtime = SourceCatalogBootstrapRuntime(
      retryDelay: const Duration(days: 1),
      successVisibleDuration: const Duration(days: 1),
    );
    var attempts = 0;
    runtime.configure(() async {
      attempts++;
      if (attempts == 1) throw StateError('offline');
    });

    await runtime.setBrowsingEnabled(true);
    expect(attempts, 1);
    expect(runtime.isReady, isFalse);
    expect(runtime.phase, SourceCatalogSyncPhase.syncing);
    expect(runtime.lastError, contains('offline'));

    var waitCompleted = false;
    final waiting = runtime.waitUntilReady().then((_) {
      waitCompleted = true;
    });
    await Future<void>.delayed(Duration.zero);
    expect(waitCompleted, isFalse);

    await runtime.onNetworkAvailable();
    await waiting;

    expect(attempts, 2);
    expect(runtime.isReady, isTrue);
    expect(runtime.phase, SourceCatalogSyncPhase.success);
    expect(runtime.isVisible, isTrue);
    expect(waitCompleted, isTrue);

    runtime.dispose();
  });

  test('concurrent startup requests share one catalogue handshake', () async {
    final runtime = SourceCatalogBootstrapRuntime(
      successVisibleDuration: const Duration(days: 1),
    );
    final gate = Completer<void>();
    var attempts = 0;
    runtime.configure(() async {
      attempts++;
      await gate.future;
    });

    final enabling = runtime.setBrowsingEnabled(true);
    final second = runtime.onNetworkAvailable();
    await Future<void>.delayed(Duration.zero);
    expect(attempts, 1);

    gate.complete();
    await Future.wait<void>(<Future<void>>[enabling, second]);
    expect(runtime.isReady, isTrue);
    expect(attempts, 1);
    runtime.dispose();
  });

  test('leaving browsing hides the notice and cancels automatic retries',
      () async {
    final runtime = SourceCatalogBootstrapRuntime(
      retryDelay: const Duration(days: 1),
    );
    var attempts = 0;
    runtime.configure(() async {
      attempts++;
      throw StateError('offline');
    });

    await runtime.setBrowsingEnabled(true);
    expect(attempts, 1);
    expect(runtime.isVisible, isTrue);

    await runtime.setBrowsingEnabled(false);
    expect(runtime.isBrowsingEnabled, isFalse);
    expect(runtime.phase, SourceCatalogSyncPhase.idle);
    expect(runtime.isVisible, isFalse);

    await runtime.onNetworkAvailable();
    await runtime.onResume();
    await runtime.start();
    expect(attempts, 1);

    await runtime.setBrowsingEnabled(true);
    expect(attempts, 2);
    runtime.dispose();
  });

  test('stale completion from a previous session cannot publish success',
      () async {
    final runtime = SourceCatalogBootstrapRuntime(
      successVisibleDuration: const Duration(days: 1),
    );
    final firstAttempt = Completer<void>();
    var attempts = 0;
    runtime.configure(() async {
      attempts++;
      if (attempts == 1) await firstAttempt.future;
    });

    final enabling = runtime.setBrowsingEnabled(true);
    await Future<void>.delayed(Duration.zero);
    expect(attempts, 1);

    await runtime.setBrowsingEnabled(false);
    expect(runtime.isVisible, isFalse);
    firstAttempt.complete();
    await enabling;
    await Future<void>.delayed(Duration.zero);
    expect(runtime.isReady, isFalse);
    expect(runtime.isVisible, isFalse);

    await runtime.setBrowsingEnabled(true);
    expect(attempts, 2);
    expect(runtime.isReady, isTrue);
    runtime.dispose();
  });

  testWidgets('catalogue notice reserves layout and is hidden at login gate',
      (tester) async {
    final runtime = SourceCatalogBootstrapRuntime.instance;
    final identity = ValueNotifier<String?>('guest');
    final gate = Completer<void>();
    runtime.configure(() => gate.future);

    await tester.pumpWidget(
      MaterialApp(
        home: SourceCatalogSyncNotice(
          identity: identity,
          child: const Scaffold(
            body: Center(child: Text('page content')),
          ),
        ),
      ),
    );

    expect(find.text('page content'), findsOneWidget);
    expect(find.byType(MaterialBanner), findsNothing);

    final enabling = runtime.setBrowsingEnabled(true);
    await tester.pump();
    await tester.pump();

    expect(find.byType(MaterialBanner), findsOneWidget);
    expect(find.text('جارٍ تحديث مصادر التشغيل'), findsOneWidget);
    expect(find.text('page content'), findsOneWidget);

    // SessionGate clears all private banners on account change. The public
    // source setup notice should be re-presented afterward while still active.
    identity.value = 'user:7';
    ScaffoldMessenger.of(
      tester.element(find.byType(Scaffold)),
    ).clearMaterialBanners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    expect(find.byType(MaterialBanner), findsOneWidget);
    expect(find.text('جارٍ تحديث مصادر التشغيل'), findsOneWidget);

    identity.value = null;
    await runtime.setBrowsingEnabled(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byType(MaterialBanner), findsNothing);
    expect(find.text('page content'), findsOneWidget);

    gate.complete();
    await enabling;
    await tester.pumpWidget(const SizedBox.shrink());
    identity.dispose();
  });
}
