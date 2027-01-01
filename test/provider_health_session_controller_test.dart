import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:raven23/screens/common/provider_health_session_controller.dart';
import 'package:raven23/screens/common/source_health_probe_service.dart';
import 'package:raven23/video_providers/unified/source_manifest.dart';
import 'package:raven23/video_providers/unified/unified_source_service.dart';

class _InstalledProviderService extends UnifiedSourceService {
  final sources = <SourceManifest>[];
  final cacheModes = <bool>[];

  @override
  Future<List<SourceManifest>> installedPlayableSources({
    bool cacheFirst = false,
  }) async {
    cacheModes.add(cacheFirst);
    return sources;
  }
}

class _EndpointOnlyProbe extends SourceHealthProbeService {
  final checkedSourceIds = <String>[];

  @override
  Future<List<SourceHealthCheckResult>> checkProviderEndpoints(
    List<SourceManifest> sources, {
    void Function(int completed, int total)? onProgress,
    void Function(SourceManifest source, SourceHealthCheckResult result)?
    onResult,
  }) async {
    final results = <SourceHealthCheckResult>[];
    for (final source in sources) {
      checkedSourceIds.add(source.id);
      final result = SourceHealthCheckResult(
        id: source.stableKey,
        name: source.name,
        engineLabel: source.engine.rawType,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        elapsed: const Duration(milliseconds: 8),
        httpStatusCode: 200,
        videoSource: source,
      );
      results.add(result);
      onResult?.call(source, result);
      onProgress?.call(results.length, sources.length);
    }
    return results;
  }

  @override
  void dispose() {}
}

SourceManifest _source(String id) => SourceManifest(
  id: id,
  name: id,
  repositoryUrl: 'https://example.test/providers.json',
  engine: SourceEngineDescriptor(
    rawType: 'javascript',
    kind: SourceEngineKind.javascript,
    endpoint: 'https://example.test/$id.js',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('standard provider health checks only cached installed providers', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final installed = _InstalledProviderService()
      ..sources.addAll(<SourceManifest>[_source('installed-a'), _source('installed-b')]);
    final probe = _EndpointOnlyProbe();
    final controller = ProviderHealthSessionController(
      sourceService: installed,
      probeService: probe,
    );
    addTearDown(controller.dispose);

    await controller.ensureStarted();

    expect(installed.cacheModes, <bool>[true]);
    expect(probe.checkedSourceIds, <String>['installed-a', 'installed-b']);
    expect(controller.results.map((result) => result.status), <SourceHealthStatus>[
      SourceHealthStatus.reachable,
      SourceHealthStatus.reachable,
    ]);
    expect(controller.progress, 2);
    expect(controller.progressTotal, 2);
    expect(controller.isComplete, isTrue);
    expect(controller.isRunning, isFalse);
  });

  test('completed provider health results are reused until a manual refresh', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final installed = _InstalledProviderService()..sources.add(_source('installed-a'));
    final probe = _EndpointOnlyProbe();
    final controller = ProviderHealthSessionController(
      sourceService: installed,
      probeService: probe,
    );
    addTearDown(controller.dispose);

    await controller.ensureStarted();
    await controller.ensureStarted();
    expect(probe.checkedSourceIds, <String>['installed-a']);

    await controller.start(force: true);
    expect(probe.checkedSourceIds, <String>['installed-a', 'installed-a']);
  });

  test('restores the lightweight session without creating an admin scan', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final installed = _InstalledProviderService()..sources.add(_source('installed-a'));
    final probe = _EndpointOnlyProbe();
    final first = ProviderHealthSessionController(
      sourceService: installed,
      probeService: probe,
    );
    await first.ensureStarted();
    first.dispose();

    final secondProbe = _EndpointOnlyProbe();
    final second = ProviderHealthSessionController(
      sourceService: installed,
      probeService: secondProbe,
    );
    addTearDown(second.dispose);
    await second.ensureStarted();

    expect(second.results.single.id, _source('installed-a').stableKey);
    expect(secondProbe.checkedSourceIds, isEmpty);
    expect(second.isComplete, isTrue);
  });
}
