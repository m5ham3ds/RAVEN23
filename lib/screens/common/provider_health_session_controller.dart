import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../video_providers/unified/source_manifest.dart';
import '../../video_providers/unified/unified_source_service.dart';
import '../../services/playback_diagnostics_contract.dart';
import '../../services/playback_diagnostics_runtime.dart';
import 'source_health_probe_service.dart';

/// Lightweight, app-user health session.
///
/// It only reads the locally cached installed-provider list and performs
/// endpoint reachability checks. It never refreshes SOURCE CATALOG, enables or
/// installs repository entries, executes QuickJS scrapers, extracts streams,
/// or queries Mihon.
class ProviderHealthSessionController extends ChangeNotifier {
  ProviderHealthSessionController({
    UnifiedSourceService? sourceService,
    SourceHealthProbeService? probeService,
    Future<SharedPreferences> Function()? preferencesLoader,
  }) : _sourceService = sourceService ?? UnifiedSourceService(),
       _probeService = probeService ?? SourceHealthProbeService(),
       _ownsProbeService = probeService == null,
       _preferencesLoader =
           preferencesLoader ?? SharedPreferences.getInstance;

  static final ProviderHealthSessionController instance =
      ProviderHealthSessionController();

  static const String _storageKey = 'raven23_provider_health_session_v1';

  final UnifiedSourceService _sourceService;
  final SourceHealthProbeService _probeService;
  final bool _ownsProbeService;
  final Future<SharedPreferences> Function() _preferencesLoader;

  List<SourceHealthCheckResult> results =
      const <SourceHealthCheckResult>[];
  bool isRunning = false;
  bool hasRun = false;
  bool isLoadingProviders = false;
  bool isComplete = false;
  String? error;
  int progress = 0;
  int progressTotal = 0;

  bool _initialized = false;
  bool _resumeRequired = false;
  Future<void>? _initializing;
  Future<void>? _activeTask;
  Future<void> _persistTail = Future<void>.value();

  bool get hasResults => results.isNotEmpty;
  bool get canReviewFailures =>
      !isRunning && results.any((result) => result.needsAttention);
  List<SourceHealthCheckResult> get problemResults => results
      .where((result) => result.needsAttention)
      .toList(growable: false);

  Future<void> initialize() async {
    if (_initialized) return;
    final pending = _initializing;
    if (pending != null) return pending;
    final task = _restore();
    _initializing = task;
    try {
      await task;
    } finally {
      _initializing = null;
    }
  }

  Future<void> _restore() async {
    try {
      final preferences = await _preferencesLoader();
      final raw = preferences.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final data = Map<String, dynamic>.from(decoded);
          results = _decodeResults(data['results']);
          hasRun = data['hasRun'] == true;
          isComplete = data['isComplete'] == true;
          error = data['error'] as String?;
          progress = (data['progress'] as num?)?.toInt() ?? 0;
          progressTotal = (data['progressTotal'] as num?)?.toInt() ?? 0;
          _resumeRequired = data['isRunning'] == true;
        }
      }
    } catch (restoreError) {
      debugPrint(
        '[ProviderHealth] saved provider health could not be restored: '
        '$restoreError',
      );
    }
    isRunning = false;
    isLoadingProviders = false;
    _initialized = true;
    notifyListeners();
  }

  /// Starts the first installed-provider check, resumes an interrupted one,
  /// or leaves a completed result set untouched.
  Future<void> ensureStarted() async {
    await initialize();
    if (_resumeRequired) {
      _resumeRequired = false;
      await start(force: true);
      return;
    }
    if (!hasRun && _activeTask == null) {
      await start();
    }
  }

  /// The ordinary refresh path remains deliberately limited to installed
  /// providers and never calls the administrative full-catalogue session.
  Future<void> start({bool force = false}) async {
    await initialize();
    if (_activeTask != null) return _activeTask!;
    if (isRunning) return;
    if (hasRun && isComplete && !force) return;

    final task = _run();
    _activeTask = task;
    try {
      await task;
    } finally {
      _activeTask = null;
    }
  }

  Future<void> _run() async {
    isRunning = true;
    hasRun = true;
    isComplete = false;
    isLoadingProviders = true;
    error = null;
    progress = 0;
    progressTotal = 0;
    results = const <SourceHealthCheckResult>[];
    notifyListeners();
    await _persist();

    try {
      // Cache-only by design: standard users do not trigger a repository
      // refresh or an all-catalogue scan when opening this page.
      final sources = await _sourceService.installedPlayableSources(
        cacheFirst: true,
      );
      results = sources.map(_checkingResult).toList(growable: false);
      isLoadingProviders = false;
      progressTotal = sources.length;
      notifyListeners();
      await _persist();

      final completedResults = await _probeService.checkProviderEndpoints(
        sources,
        onProgress: (completed, total) {
          progress = completed;
          progressTotal = total;
          notifyListeners();
          unawaited(_persist());
        },
        onResult: (source, result) {
          _replaceResult(source, result);
          if (result.needsAttention) {
            final event = PlaybackDiagnosticsEvent.fromProviderHealthResult(
              engineLabel: result.engineLabel,
              status: result.status.name,
              reason: result.reason.name,
            );
            unawaited(PlaybackDiagnosticsRuntime.instance?.submit(event));
          }
          progress = results.where((item) => !item.isChecking).length;
          progressTotal = results.length;
          notifyListeners();
          unawaited(_persist());
        },
      );
      results = completedResults;
      progress = results.length;
      progressTotal = results.length;
      isComplete = true;
    } catch (runError, stack) {
      debugPrint(
        '[ProviderHealth] installed-provider check failed: '
        '$runError\n$stack',
      );
      error = _friendlyError(runError);
      results = results
          .map(_finishInterruptedResult)
          .toList(growable: false);
      isComplete = true;
    } finally {
      isLoadingProviders = false;
      isRunning = false;
      notifyListeners();
      await _persist();
    }
  }

  SourceHealthCheckResult _checkingResult(SourceManifest source) =>
      SourceHealthCheckResult(
        id: source.stableKey,
        name: source.name,
        engineLabel: source.engine.rawType,
        status: SourceHealthStatus.checking,
        reason: SourceHealthReason.unknown,
        elapsed: Duration.zero,
        videoSource: source,
      );

  void _replaceResult(
    SourceManifest source,
    SourceHealthCheckResult result,
  ) {
    final index = results.indexWhere(
      (item) => item.videoSource?.stableKey == source.stableKey,
    );
    if (index < 0) {
      results = <SourceHealthCheckResult>[...results, result];
    } else {
      final updated = List<SourceHealthCheckResult>.of(results);
      updated[index] = result;
      results = updated;
    }
  }

  SourceHealthCheckResult _finishInterruptedResult(
    SourceHealthCheckResult result,
  ) {
    if (!result.isChecking) return result;
    return SourceHealthCheckResult(
      id: result.id,
      name: result.name,
      engineLabel: result.engineLabel,
      status: SourceHealthStatus.attention,
      reason: SourceHealthReason.unknown,
      elapsed: result.elapsed,
      resultCount: result.resultCount,
      httpStatusCode: result.httpStatusCode,
      videoSource: result.videoSource,
    );
  }

  String _friendlyError(Object runError) {
    final raw = runError.toString().toLowerCase();
    if (raw.contains('unknownhost') || raw.contains('host lookup')) {
      return 'Could not load the locally cached installed-provider list.';
    }
    if (raw.contains('timeout') || raw.contains('timed out')) {
      return 'The installed-provider health check timed out.';
    }
    return 'The installed-provider health check could not complete: $runError';
  }

  List<SourceHealthCheckResult> _decodeResults(dynamic raw) {
    if (raw is! List) return const <SourceHealthCheckResult>[];
    return raw
        .whereType<Map>()
        .map(
          (item) => SourceHealthCheckResult.fromJson(
            Map<String, dynamic>.from(item),
          ),
        )
        .toList(growable: false);
  }

  Future<void> _persist() {
    final snapshot = jsonEncode(<String, Object?>{
      'version': 1,
      'hasRun': hasRun,
      'isRunning': isRunning,
      'isComplete': isComplete,
      'error': error,
      'progress': progress,
      'progressTotal': progressTotal,
      'results': results
          .map((result) => result.toJson())
          .toList(growable: false),
    });
    _persistTail = _persistTail
        .then((_) async {
          final preferences = await _preferencesLoader();
          await preferences.setString(_storageKey, snapshot);
        })
        .catchError((Object persistError) {
          debugPrint(
            '[ProviderHealth] provider health state could not be persisted: '
            '$persistError',
          );
        });
    return _persistTail;
  }

  @override
  void dispose() {
    if (_ownsProbeService) _probeService.dispose();
    super.dispose();
  }
}
