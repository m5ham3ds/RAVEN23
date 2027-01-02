import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:raven23/screens/common/provider_health_session_controller.dart';
import 'package:raven23/screens/common/source_health_session_controller.dart';
import 'package:raven23/screens/common/source_health_probe_service.dart';
import 'package:raven23/video_providers/unified/source_manifest.dart';
import 'package:raven23/video_providers/unified/quickjs/quickjs_provider_runtime.dart';
import 'package:raven23/video_providers/unified/source_priority_manager.dart';
import 'package:raven23/video_providers/unified/source_repository_manager.dart';
import 'package:raven23/video_providers/unified/unified_source_service.dart';


class _BlockingCancellableProbeService extends SourceHealthProbeService {
  final Completer<void> entered = Completer<void>();
  SourceHealthCancellationToken? observedCancellation;

  @override
  Future<List<SourceHealthCheckResult>> checkVideoSources(
    List<SourceManifest> sources, {
    void Function(int completed, int total)? onProgress,
    void Function(SourceManifest source, SourceHealthCheckResult result)? onResult,
    SourceHealthCancellationToken? cancellationToken,
  }) async {
    observedCancellation = cancellationToken;
    if (!entered.isCompleted) entered.complete();
    final cancelled = Completer<void>();
    cancellationToken!.addListener(() {
      if (!cancelled.isCompleted) cancelled.complete();
    });
    await cancelled.future;
    final source = sources.single;
    final result = SourceHealthCheckResult(
      id: source.stableKey,
      name: source.name,
      engineLabel: source.engine.rawType,
      status: SourceHealthStatus.notTested,
      reason: SourceHealthReason.cancelled,
      elapsed: Duration.zero,
      videoSource: source,
    );
    onResult?.call(source, result);
    onProgress?.call(1, 1);
    return <SourceHealthCheckResult>[result];
  }
}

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

class _FakeQuickJsRuntime extends QuickJsProviderRuntime {
  _FakeQuickJsRuntime(this.onCall);

  final Object? Function(
    SourceManifest source,
    String method,
    List<Object?> arguments,
  ) onCall;

  @override
  Future<dynamic> call(
    SourceManifest source,
    String method,
    List<Object?> arguments, {
    Duration timeout = const Duration(seconds: 65),
    CancelToken? cancelToken,
  }) async => onCall(source, method, arguments);

  @override
  void dispose() {
    super.dispose();
  }
}

SourceManifest _source(
  String id, {
  bool installedByDefault = false,
  String? name,
  List<String> tags = const <String>[],
}) => SourceManifest(
  id: id,
  name: name ?? id,
  tags: tags,
  installedByDefault: installedByDefault,
  repositoryUrl: 'https://example.test/providers.json',
  engine: SourceEngineDescriptor(
    rawType: 'javascript',
    kind: SourceEngineKind.javascript,
    endpoint: 'https://example.test/$id.js',
  ),
);


class _ReadOnlyCatalogService extends UnifiedSourceService {
  _ReadOnlyCatalogService(this.catalog);

  final List<SourceManifest> catalog;
  final List<String> mutationCalls = <String>[];
  int refreshCount = 0;

  @override
  Future<SourceRepositorySyncResult> refreshRepositories({
    bool forceRefresh = true,
  }) async {
    refreshCount++;
    return SourceRepositorySyncResult(
      repositories: const [],
      sources: const [],
      catalog: catalog,
      errors: const {},
    );
  }

  @override
  Future<void> installSources(Iterable<SourceManifest> sources) async {
    mutationCalls.add('installSources');
  }

  @override
  Future<void> uninstallSources(Iterable<SourceManifest> sources) async {
    mutationCalls.add('uninstallSources');
  }

  @override
  Future<void> uninstallSourceKeys(Iterable<String> stableKeys) async {
    mutationCalls.add('uninstallSourceKeys');
  }

  @override
  Future<Set<String>> installedSourceKeys() async {
    mutationCalls.add('installedSourceKeys');
    return <String>{};
  }

  @override
  Future<void> removePrioritySource(
    SourcePriorityCategory category,
    SourceManifest source, {
    SourcePriorityLane lane = SourcePriorityLane.primary,
  }) async {
    mutationCalls.add('removePrioritySource');
  }
}

class _CatalogAuditProbe extends SourceHealthProbeService {
  final checked = <SourceManifest>[];

  @override
  Future<List<SourceHealthCheckResult>> checkVideoSources(
    List<SourceManifest> sources, {
    void Function(int completed, int total)? onProgress,
    void Function(SourceManifest source, SourceHealthCheckResult result)?
    onResult,
    SourceHealthCancellationToken? cancellationToken,
  }) async {
    checked.addAll(sources);
    final results = <SourceHealthCheckResult>[];
    for (final source in sources) {
      final result = SourceHealthCheckResult(
        id: source.stableKey,
        name: source.name,
        engineLabel: source.engine.rawType,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        elapsed: const Duration(milliseconds: 1),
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

  test('legacy Mihon health state is cleared and scan completes video-only', () async {
    final legacySession = <String, Object?>{
      'version': 1,
      'isRunning': false,
      'hasRun': true,
      'videoPhaseComplete': true,
      'mihonPhaseComplete': false,
      'videoProgress': 0,
      'videoProgressTotal': 0,
      'mihonProgress': 1,
      'mihonProgressTotal': 1,
      'mihonError': 'legacy Mihon scan error',
      'videoResults': <Object?>[],
      'mihonResults': <Object?>[
        <String, Object?>{'id': 'legacy-mihon-source'},
      ],
    };
    SharedPreferences.setMockInitialValues(<String, Object>{
      'raven23_source_health_session_v1': jsonEncode(legacySession),
    });

    final controller = SourceHealthSessionController.instance;
    addTearDown(controller.dispose);
    await controller.initialize();

    expect(controller.mihonResults, isEmpty);
    expect(controller.mihonPhaseComplete, isTrue);
    expect(controller.mihonProgress, 0);
    expect(controller.mihonProgressTotal, 0);
    expect(controller.mihonError, isNull);
    expect(controller.isComplete, isTrue);

    final preferences = await SharedPreferences.getInstance();
    final persisted = jsonDecode(
      preferences.getString('raven23_source_health_session_v1')!,
    ) as Map<String, dynamic>;
    expect(persisted['mihonResults'], isEmpty);
    expect(persisted['mihonPhaseComplete'], isTrue);
    expect(persisted['mihonProgress'], 0);
    expect(persisted['mihonProgressTotal'], 0);
    expect(persisted['mihonError'], isNull);
  });

  test('deep catalogue health scan is read-only and tests uninstalled safe sources', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final preferences = await SharedPreferences.getInstance();

    const installedKey = 'unified_installed_source_keys_v1';
    const disabledKey = 'unified_disabled_default_source_keys_v1';
    final installedBefore = <String>[
      'https://example.test/providers.json::existing-install',
      'https://example.test/providers.json::hentaimama',
    ];
    final disabledBefore = <String>[
      'https://example.test/providers.json::disabled-default',
      'https://example.test/providers.json::catalog-default-disabled',
    ];
    await preferences.setStringList(installedKey, installedBefore);
    await preferences.setStringList(disabledKey, disabledBefore);

    final priorityManager = SourcePriorityManager(
      preferences: preferences,
      allowMutations: true,
    );
    final priorityBefore = <String, List<String>>{};
    for (final category in SourcePriorityCategory.values) {
      final primary = <String>[
        'https://example.test/providers.json::primary-${category.name}',
        'https://example.test/providers.json::hentaimama',
      ];
      final backup = <String>[
        'https://example.test/providers.json::backup-${category.name}',
        'https://example.test/providers.json::hanime',
      ];
      await priorityManager.setPriorityKeys(category, primary);
      await priorityManager.setBackupKeys(category, backup);
      priorityBefore['raven23.source_priorities.v1.${category.name}'] =
          preferences.getStringList(
            'raven23.source_priorities.v1.${category.name}',
          )!;
      priorityBefore['raven23.source_backups.v1.${category.name}'] =
          preferences.getStringList(
            'raven23.source_backups.v1.${category.name}',
          )!;
    }

    final safeNotInstalled = _source('catalog-only-safe');
    final safeDefaultDisabled = _source(
      'catalog-default-disabled',
      installedByDefault: true,
    );
    final excludedHentai = _source(
      'hentaimama',
      name: 'HentaiMama',
      installedByDefault: true,
    );
    final repositories = _ReadOnlyCatalogService(<SourceManifest>[
      safeNotInstalled,
      safeDefaultDisabled,
      excludedHentai,
    ]);
    final probe = _CatalogAuditProbe();
    final controller = SourceHealthSessionController.forTesting(
      sourceService: repositories,
      probeService: probe,
    );
    addTearDown(controller.dispose);
    addTearDown(probe.dispose);

    await controller.start(force: true);

    expect(repositories.refreshCount, 1);
    expect(repositories.mutationCalls, isEmpty);
    expect(
      probe.checked.map((source) => source.stableKey),
      <String>[safeNotInstalled.stableKey, safeDefaultDisabled.stableKey],
    );
    expect(
      probe.checked.map((source) => source.id),
      isNot(contains(excludedHentai.id)),
    );
    expect(controller.safeCatalogSourceCount, 2);
    expect(controller.excludedHentaiSourceCount, 1);
    expect(controller.videoResults.length, 2);
    expect(controller.isComplete, isTrue);

    expect(preferences.getStringList(installedKey), installedBefore);
    expect(preferences.getStringList(disabledKey), disabledBefore);
    for (final entry in priorityBefore.entries) {
      expect(
        preferences.getStringList(entry.key),
        entry.value,
        reason: entry.key,
      );
    }
  });


  test('zero-result QuickJS searches are reachable, never healthy', () async {
    final runtime = _FakeQuickJsRuntime((source, method, arguments) {
      if (method == 'getInfo') return <String, Object?>{'name': 'Fake'};
      if (method == 'search') return <dynamic>[];
      throw StateError('Unexpected QuickJS method: $method');
    });
    final probe = SourceHealthProbeService(quickJsRuntime: runtime);
    addTearDown(probe.dispose);

    final result = await probe.checkVideoSource(
      _source('empty-catalogue', tags: <String>['movie', 'series']),
    );

    expect(result.status, SourceHealthStatus.reachable);
    expect(result.reason, SourceHealthReason.emptySearchResults);
    expect(result.extractedStreamCount, 0);
    expect(result.categoryEvidence.keys, containsAll(<String>['movies', 'series']));
    expect(
      result.categoryEvidence.values,
      everyElement(
        isA<SourceHealthCategoryEvidence>()
            .having((item) => item.status, 'status', SourceHealthStatus.reachable)
            .having((item) => item.reason, 'reason', SourceHealthReason.emptySearchResults),
      ),
    );
  });

  test('QuickJS remains Partial when the sample media URL fails transport validation', () async {
    final runtime = _FakeQuickJsRuntime((source, method, arguments) {
      if (method == 'getInfo') return <String, Object?>{'name': 'Fake'};
      if (method == 'search') {
        return <dynamic>[
          <String, Object?>{'id': 'https://example.test/movie/42'},
        ];
      }
      if (method == 'getVideoSources') {
        return <dynamic>[
          <String, Object?>{
            'url': 'https://cdn.example.test/video.mp4',
            'quality': '1080p',
          },
        ];
      }
      throw StateError('Unexpected QuickJS method: $method');
    });
    final probe = SourceHealthProbeService(quickJsRuntime: runtime);
    addTearDown(probe.dispose);

    final result = await probe.checkVideoSource(
      _source('stream-validated', tags: <String>['movie']),
    );

    expect(result.status, SourceHealthStatus.partial);
    expect(result.reason, SourceHealthReason.streamExtractionFailed);
    expect(result.extractedStreamCount, 0);
    expect(result.categoryEvidence['movies']?.status, SourceHealthStatus.failed);
    expect(result.qualityLabels, isEmpty);
  });


  test('cancelActiveScan cancels the active probe batch and preserves its snapshot', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final source = _source('cancel-controller', tags: <String>['movies']);
    final sourceService = _ReadOnlyCatalogService(<SourceManifest>[source]);
    final probeService = _BlockingCancellableProbeService();
    final session = SourceHealthSessionController.forTesting(
      sourceService: sourceService,
      probeService: probeService,
    );
    try {
      final pending = session.start();
      await probeService.entered.future.timeout(const Duration(seconds: 1));
      session.cancelActiveScan();
      await pending;

      expect(probeService.observedCancellation?.isCancelled, isTrue);
      expect(session.isRunning, isFalse);
      expect(session.videoPhaseComplete, isFalse);
      expect(session.videoResults, hasLength(1));
      expect(session.videoResults.single.status, SourceHealthStatus.notTested);
      expect(session.videoResults.single.reason, SourceHealthReason.cancelled);
    } finally {
      session.dispose();
    }
  });

  test('QuickJS source is partial when category evidence is mixed', () async {
    final runtime = _FakeQuickJsRuntime((source, method, arguments) {
      if (method == 'getInfo') return <String, Object?>{'name': 'Fake'};
      if (method == 'search') {
        final category = (arguments[2] as Map)['category'];
        if (category == 'sub') throw Exception('HTTP error 503');
        return <dynamic>[
          <String, Object?>{'id': 'https://example.test/movie/42'},
        ];
      }
      if (method == 'getVideoSources') return <dynamic>[];
      throw StateError('Unexpected QuickJS method: $method');
    });
    final probe = SourceHealthProbeService(quickJsRuntime: runtime);
    addTearDown(probe.dispose);

    final result = await probe.checkVideoSource(
      _source('mixed-categories', tags: <String>['movie', 'series']),
    );

    expect(result.status, SourceHealthStatus.partial);
    expect(result.reason, SourceHealthReason.partialCategoryFailure);
    expect(result.categoryEvidence['movies']?.status, SourceHealthStatus.partial);
    expect(
      result.categoryEvidence['movies']?.reason,
      SourceHealthReason.streamExtractionFailed,
    );
    expect(result.categoryEvidence['series']?.status, SourceHealthStatus.failed);
    expect(result.categoryEvidence['series']?.reason, SourceHealthReason.serverError);
  });

  test('QuickJS rate limits are reported as temporarily blocked', () async {
    final runtime = _FakeQuickJsRuntime((source, method, arguments) {
      if (method == 'getInfo') return <String, Object?>{'name': 'Fake'};
      if (method == 'search') throw Exception('HTTP error 429: rate limited');
      throw StateError('Unexpected QuickJS method: $method');
    });
    final probe = SourceHealthProbeService(quickJsRuntime: runtime);
    addTearDown(probe.dispose);

    final result = await probe.checkVideoSource(
      _source('rate-limited', tags: <String>['movie', 'series']),
    );

    expect(result.status, SourceHealthStatus.temporarilyBlocked);
    expect(result.reason, SourceHealthReason.rateLimited);
    expect(result.httpStatusCode, 429);
    // A rate limit is provider-wide: retain the blocked category only and
    // do not issue further category searches after the terminal response.
    expect(result.categoryEvidence.keys, <String>['movies']);
    expect(result.categoryEvidence.values, hasLength(1));
    expect(
      result.categoryEvidence['movies']?.status,
      SourceHealthStatus.temporarilyBlocked,
    );
    expect(
      result.categoryEvidence['movies']?.reason,
      SourceHealthReason.rateLimited,
    );
  });

  test('legacy search-only healthy snapshots are migrated without false success', () {
    final empty = SourceHealthCheckResult.fromJson(<String, dynamic>{
      'id': 'old-empty',
      'name': 'Old empty source',
      'engineLabel': 'javascript',
      'status': 'healthy',
      'reason': 'searchResponded',
      'elapsedMs': 1,
      'resultCount': 0,
      'extractedStreamCount': 0,
    });
    final noStream = SourceHealthCheckResult.fromJson(<String, dynamic>{
      'id': 'old-no-stream',
      'name': 'Old search-only source',
      'engineLabel': 'javascript',
      'status': 'healthy',
      'reason': 'searchResponded',
      'elapsedMs': 1,
      'resultCount': 2,
      'extractedStreamCount': 0,
    });
    final legacyCategory = SourceHealthCategoryEvidence.fromJson(
      <String, dynamic>{
        'category': 'movies',
        'resultCount': 0,
        'streamCount': 0,
        'elapsedMs': 1,
      },
    );

    expect(empty.status, SourceHealthStatus.reachable);
    expect(empty.reason, SourceHealthReason.emptySearchResults);
    expect(noStream.status, SourceHealthStatus.partial);
    expect(noStream.reason, SourceHealthReason.streamExtractionFailed);
    expect(legacyCategory.status, SourceHealthStatus.reachable);
    expect(legacyCategory.reason, SourceHealthReason.emptySearchResults);
  });

}
