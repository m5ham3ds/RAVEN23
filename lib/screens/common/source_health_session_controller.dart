import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../video_providers/unified/source_catalog_safety_policy.dart';
import '../../video_providers/unified/source_manifest.dart';
import '../../video_providers/unified/unified_source_service.dart';
import 'source_health_probe_service.dart';

/// App-wide owner of the installed-source catalogue and health-check session.
/// Screens only subscribe to this controller; leaving a route never cancels
/// the probes, clears their progress, or starts another scan.
class SourceHealthSessionController extends ChangeNotifier {
  SourceHealthSessionController._()
    : _sourceService = UnifiedSourceService(),
      _probeService = SourceHealthProbeService();

  @visibleForTesting
  SourceHealthSessionController.forTesting({
    required UnifiedSourceService sourceService,
    required SourceHealthProbeService probeService,
  }) : _sourceService = sourceService,
       _probeService = probeService;

  static final SourceHealthSessionController instance =
      SourceHealthSessionController._();

  static const String _storageKey = 'raven23_source_health_session_v1';
  static const MethodChannel _native = MethodChannel(
    'raven23/source_health_service',
  );

  final UnifiedSourceService _sourceService;
  final SourceHealthProbeService _probeService;

  List<SourceHealthCheckResult> videoResults =
      const <SourceHealthCheckResult>[];
  List<SourceHealthCheckResult> mihonResults =
      const <SourceHealthCheckResult>[];

  bool isRunning = false;
  bool videoPhaseComplete = false;
  // Legacy persistence compatibility only; Mihon is excluded from health scans.
  bool mihonPhaseComplete = true;
  bool hasRun = false;
  bool isLoadingCatalogue = false;
  bool isLoadingMihonSources = false;
  String? videoError;
  String? mihonError;
  String? repositoryWarning;
  int videoProgress = 0;
  int videoProgressTotal = 0;
  int mihonProgress = 0;
  int mihonProgressTotal = 0;
  int excludedHentaiSourceCount = 0;
  int safeCatalogSourceCount = 0;
  DateTime? startedAt;
  DateTime? completedAt;

  bool _initialized = false;
  bool _resumeRequired = false;
  Future<void>? _initializing;
  Future<void>? _activeTask;
  Future<void> _persistTail = Future<void>.value();
  SourceHealthCancellationToken? _activeVideoScanCancellation;

  bool get hasResults => videoResults.isNotEmpty;
  bool get isComplete => hasRun && !isRunning && videoPhaseComplete;
  bool get canReviewFailures =>
      !isRunning && videoResults.any((result) => result.needsAttention);

  List<SourceHealthCheckResult> get problemResults =>
      videoResults.where((result) => result.needsAttention).toList(growable: false);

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
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_storageKey);
    var clearLegacyMihonState = false;
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final data = Map<String, dynamic>.from(decoded);
          final legacyMihonResults = data['mihonResults'];
          clearLegacyMihonState =
              (legacyMihonResults is List && legacyMihonResults.isNotEmpty) ||
              data['mihonPhaseComplete'] != true ||
              (data['mihonProgress'] as num?)?.toInt() != 0 ||
              (data['mihonProgressTotal'] as num?)?.toInt() != 0 ||
              (data['mihonError'] is String &&
                  (data['mihonError'] as String).isNotEmpty);

          videoResults = _decodeResults(data['videoResults']);
          // Legacy Mihon scan rows are discarded. Manga source browsing and
          // extension management elsewhere in the app are not affected.
          mihonResults = const <SourceHealthCheckResult>[];
          videoPhaseComplete = data['videoPhaseComplete'] == true;
          mihonPhaseComplete = true;
          hasRun = data['hasRun'] == true;
          isRunning = data['isRunning'] == true;
          startedAt = DateTime.tryParse('${data['startedAt'] ?? ''}');
          completedAt = DateTime.tryParse('${data['completedAt'] ?? ''}');
          videoProgress = (data['videoProgress'] as num?)?.toInt() ?? 0;
          videoProgressTotal =
              (data['videoProgressTotal'] as num?)?.toInt() ?? 0;
          mihonProgress = 0;
          mihonProgressTotal = 0;
          isLoadingMihonSources = false;
          videoError = data['videoError'] as String?;
          mihonError = null;
          repositoryWarning = data['repositoryWarning'] as String?;
          excludedHentaiSourceCount =
              (data['excludedHentaiSourceCount'] as num?)?.toInt() ?? 0;
          safeCatalogSourceCount =
              (data['safeCatalogSourceCount'] as num?)?.toInt() ??
              (data['activatedCatalogSourceCount'] as num?)?.toInt() ??
              0;
          _resumeRequired = isRunning;
        }
      } catch (error) {
        debugPrint(
          '[SourceHealth] saved session could not be restored: $error',
        );
      }
    }
    _initialized = true;
    notifyListeners();
    if (clearLegacyMihonState) {
      await _persist();
    }
  }

  /// Starts the first run, resumes a previously interrupted run, or does
  /// nothing when a completed snapshot already exists.
  Future<void> ensureStarted() async {
    await initialize();
    if (_resumeRequired && _activeTask == null) {
      unawaited(start(resume: true));
      return;
    }
    if (!hasRun && _activeTask == null) {
      unawaited(start());
    }
  }

  /// Manual refresh is the only path that discards a completed result set.
  Future<void> start({bool force = false, bool resume = false}) async {
    await initialize();
    if (_activeTask != null) return _activeTask!;
    if (isRunning && !resume) return;
    if (hasRun && isComplete && !force && !resume) return;

    if (!resume) {
      videoResults = const <SourceHealthCheckResult>[];
      mihonResults = const <SourceHealthCheckResult>[];
      videoPhaseComplete = false;
      mihonPhaseComplete = true;
      videoError = null;
      mihonError = null;
      repositoryWarning = null;
      excludedHentaiSourceCount = 0;
      safeCatalogSourceCount = 0;
      videoProgress = 0;
      videoProgressTotal = 0;
      mihonProgress = 0;
      mihonProgressTotal = 0;
      isLoadingMihonSources = false;
      startedAt = DateTime.now();
      completedAt = null;
      hasRun = true;
    }

    isRunning = true;
    _resumeRequired = false;
    _activeVideoScanCancellation = SourceHealthCancellationToken();
    notifyListeners();
    await _persist();
    await _nativeCall('start');

    final task = _run(resume: resume);
    _activeTask = task;
    try {
      await task;
    } finally {
      _activeTask = null;
      _activeVideoScanCancellation = null;
    }
  }

  /// Cancels the active video-source scan without changing provider settings.
  /// Completed evidence stays visible; queued sources become Not tested.
  void cancelActiveScan() {
    final cancellation = _activeVideoScanCancellation;
    if (!isRunning || cancellation == null || cancellation.isCancelled) {
      return;
    }
    cancellation.cancel();
    videoError = 'Source health scan cancelled.';
    _notifyAndPersist();
  }

  Future<void> _run({required bool resume}) async {
    // The administrator deep scan covers the video SOURCE CATALOG only.
    // Mihon remains outside health scanning until a separate test design is approved.
    await _runVideoPhaseSafely(resume: resume);
    mihonResults = const <SourceHealthCheckResult>[];
    mihonPhaseComplete = true;
    mihonProgress = 0;
    mihonProgressTotal = 0;
    isLoadingMihonSources = false;
    mihonError = null;

    isRunning = false;
    _resumeRequired = false;
    completedAt = DateTime.now();
    notifyListeners();
    await _persist();
    await _nativeCall('stop');
  }

  Future<void> _runVideoPhaseSafely({required bool resume}) async {
    try {
      await _runVideoPhase(resume: resume);
    } catch (error, stack) {
      debugPrint('[SourceHealth] video phase failed: $error\n$stack');
      videoError = _friendlyError(error);
      videoResults = videoResults
          .map(_finishInterruptedResult)
          .toList(growable: false);
      videoPhaseComplete = true;
      _notifyAndPersist();
    }
  }

  Future<void> _runVideoPhase({required bool resume}) async {
    if (videoPhaseComplete) return;
    List<SourceManifest> pendingSources;
    if (resume && videoResults.isNotEmpty) {
      pendingSources = videoResults
          .where((result) => result.isChecking && result.videoSource != null)
          .map((result) => result.videoSource!)
          .toList(growable: false);
      if (pendingSources.isEmpty) {
        videoPhaseComplete = true;
        _notifyAndPersist();
        return;
      }
    } else {
      isLoadingCatalogue = true;
      notifyListeners();
      // Refresh the complete repository catalogue, not only the currently
      // installed/enabled subset. SOURCE CATALOG is the authoritative test
      // scope for this audit.
      final snapshot = await _sourceService.refreshRepositories(
        forceRefresh: true,
      );
      final catalog = snapshot.catalog.isNotEmpty
          ? snapshot.catalog
          : snapshot.sources;
      final safeCatalog = <SourceManifest>[];
      excludedHentaiSourceCount = 0;

      // Safety filtering changes only this audit's candidate set. It must not
      // install/uninstall providers or rewrite app-global PRIMARY/BACKUP lanes.
      for (final source in catalog) {
        if (SourceCatalogSafetyPolicy.isExcludedHentai(source)) {
          excludedHentaiSourceCount++;
          continue;
        }
        safeCatalog.add(source);
      }

      // QuickJS loads a provider from its SourceManifest at probe time. The
      // catalogue audit therefore does not need to alter install preferences
      // or upstream enabled/default flags to test non-installed providers.
      safeCatalogSourceCount = safeCatalog.length;
      pendingSources = List<SourceManifest>.unmodifiable(safeCatalog);
      repositoryWarning = snapshot.errors.isEmpty
          ? null
          : '${snapshot.errors.length} repositories could not be refreshed; the cached catalogue was used where available. Results are limited to repositories that returned data.';
      videoResults = safeCatalog
          .map(_checkingVideoResult)
          .toList(growable: false);
      videoProgress = 0;
      videoProgressTotal = safeCatalog.length;
      isLoadingCatalogue = false;
      _notifyAndPersist();
    }

    final completedBeforeRun = videoResults
        .where((result) => !result.isChecking)
        .length;
    videoProgress = completedBeforeRun;
    videoProgressTotal = videoResults.length;
    await _probeService.checkVideoSources(
      pendingSources,
      cancellationToken: _activeVideoScanCancellation,
      onProgress: (completed, total) {
        videoProgress = completedBeforeRun + completed;
        videoProgressTotal = completedBeforeRun + total;
        notifyListeners();
      },
      onResult: (source, result) {
        _replaceVideoResult(source, result);
        videoProgress = videoResults.where((item) => !item.isChecking).length;
        videoProgressTotal = videoResults.length;
        _notifyAndPersist();
      },
    );
    final cancelled = _activeVideoScanCancellation?.isCancelled ?? false;
    videoPhaseComplete = !cancelled;
    if (cancelled) {
      videoError ??= 'Source health scan cancelled.';
    }
    videoProgress = videoResults.length;
    videoProgressTotal = videoResults.length;
    _notifyAndPersist();
  }

  SourceHealthCheckResult _checkingVideoResult(SourceManifest source) =>
      SourceHealthCheckResult(
        id: source.stableKey,
        name: source.name,
        engineLabel: source.engine.rawType,
        status: SourceHealthStatus.checking,
        reason: SourceHealthReason.unknown,
        elapsed: Duration.zero,
        videoSource: source,
      );

  void _replaceVideoResult(
    SourceManifest source,
    SourceHealthCheckResult result,
  ) {
    final index = videoResults.indexWhere(
      (item) => item.videoSource?.stableKey == source.stableKey,
    );
    if (index < 0) {
      videoResults = <SourceHealthCheckResult>[...videoResults, result];
    } else {
      final updated = List<SourceHealthCheckResult>.of(videoResults);
      updated[index] = result;
      videoResults = updated;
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
      extractedStreamCount: result.extractedStreamCount,
      qualityLabels: result.qualityLabels,
      containerLabels: result.containerLabels,
      audioKinds: result.audioKinds,
      subtitleTrackCount: result.subtitleTrackCount,
      categoryEvidence: result.categoryEvidence,
      videoSource: result.videoSource,
      mihonSource: result.mihonSource,
    );
  }

  void dropResultsFor(Iterable<SourceHealthCheckResult> removed) {
    final keys = removed.map((result) => result.selectionKey).toSet();
    videoResults = videoResults
        .where((result) => !keys.contains(result.selectionKey))
        .toList(growable: false);
    mihonResults = const <SourceHealthCheckResult>[];
    _notifyAndPersist();
  }

  Future<void> _nativeCall(
    String method, [
    Map<String, Object?> arguments = const <String, Object?>{},
  ]) async {
    try {
      await _native.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Unit tests and non-Android hosts have no native foreground service.
    } on PlatformException catch (error) {
      debugPrint('[SourceHealth] native notification service failed: $error');
    }
  }

  String _friendlyError(Object error) {
    final raw = error.toString().toLowerCase();
    if (raw.contains('unknownhost') || raw.contains('host lookup')) {
      return 'Network/DNS lookup failed while preparing the source list.';
    }
    if (raw.contains('timeout') || raw.contains('timed out')) {
      return 'The source preparation operation timed out.';
    }
    if (raw.contains('missingplugin') || raw.contains('notimplemented')) {
      return 'A required native source runtime is unavailable on this device.';
    }
    return 'The source health session could not complete one phase: $error';
  }

  List<SourceHealthCheckResult> _decodeResults(dynamic raw) {
    if (raw is! List) return const <SourceHealthCheckResult>[];
    return raw
        .whereType<Map>()
        .map(
          (value) => SourceHealthCheckResult.fromJson(
            Map<String, dynamic>.from(value),
          ),
        )
        .toList(growable: false);
  }

  void _notifyAndPersist() {
    notifyListeners();
    unawaited(_persist());
    unawaited(_updateNativeNotification());
  }

  Future<void> _updateNativeNotification() =>
      _nativeCall('update', <String, Object?>{
        'videoDone': videoProgress,
        'videoTotal': videoProgressTotal,
        'mihonDone': 0,
        'mihonTotal': 0,
        'isRunning': isRunning,
      });

  Future<void> _persist() {
    final snapshot = jsonEncode(<String, Object?>{
      'version': 3,
      'isRunning': isRunning,
      'hasRun': hasRun,
      'videoPhaseComplete': videoPhaseComplete,
      'mihonPhaseComplete': true,
      'startedAt': startedAt?.toIso8601String(),
      'completedAt': completedAt?.toIso8601String(),
      'videoProgress': videoProgress,
      'videoProgressTotal': videoProgressTotal,
      'mihonProgress': 0,
      'mihonProgressTotal': 0,
      'videoError': videoError,
      'mihonError': null,
      'repositoryWarning': repositoryWarning,
      'excludedHentaiSourceCount': excludedHentaiSourceCount,
      'safeCatalogSourceCount': safeCatalogSourceCount,
      'videoResults': videoResults
          .map((result) => result.toJson())
          .toList(growable: false),
      'mihonResults': const <Object?>[],
    });
    _persistTail = _persistTail
        .then((_) async {
          final preferences = await SharedPreferences.getInstance();
          await preferences.setString(_storageKey, snapshot);
        })
        .catchError((Object error) {
          debugPrint(
            '[SourceHealth] session state could not be persisted: $error',
          );
        });
    return _persistTail;
  }
}
