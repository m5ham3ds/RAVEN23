import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/video_providers/source_catalog_bootstrap_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('startup sync stays pending after a failure and resumes on reconnect',
      () async {
    final runtime = SourceCatalogBootstrapRuntime(
      retryDelay: const Duration(days: 1),
      successVisibleDuration: const Duration(days: 1),
    );
    var attempts = 0;
    runtime.configure(() async {
      attempts++;
      if (attempts == 1) throw StateError('offline');
    });

    expect(runtime.phase, SourceCatalogSyncPhase.syncing);
    expect(runtime.isVisible, isTrue);
    await runtime.start();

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

    final first = runtime.start();
    final second = runtime.onNetworkAvailable();
    await Future<void>.delayed(Duration.zero);
    expect(attempts, 1);

    gate.complete();
    await Future.wait<void>(<Future<void>>[first, second]);
    expect(runtime.isReady, isTrue);
    expect(attempts, 1);
    runtime.dispose();
  });
}
