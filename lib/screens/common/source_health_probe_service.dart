import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart';

import '../../manga/mihon/mihon_runtime.dart';
import '../../video_providers/unified/quickjs/quickjs_provider_runtime.dart';
import '../../video_providers/unified/quickjs/quickjs_stream_mapper.dart';
import '../../video_providers/unified/source_host_policy.dart';
import '../../video_providers/unified/source_manifest.dart';
import '../../video_providers/unified/stream_option.dart';

/// The result describes what the probe actually proved. `reachable` is used
/// when an engine exposes no content-independent search operation; it must not
/// be presented as a successful stream extraction.
enum SourceHealthStatus {
  checking,
  healthy,
  reachable,
  partial,
  needsConfiguration,
  temporarilyBlocked,
  // Legacy persisted value; new probes use the more precise states above.
  attention,
  failed,
  notTested,
  // Legacy persisted value; new probes use notTested.
  unsupported,
}

enum SourceHealthReason {
  searchResponded,
  emptySearchResults,
  streamsExtracted,
  streamExtractionFailed,
  partialCategoryFailure,
  endpointResponded,
  apiRequiresMedia,
  cloudflare,
  configurationRequired,
  networkUnavailable,
  dnsFailure,
  timeout,
  tlsFailure,
  unauthorized,
  forbidden,
  rateLimited,
  pathNotFound,
  serverError,
  invalidResponse,
  invalidEndpoint,
  sourceMissing,
  extensionFailure,
  unsupportedEngine,
  cancelled,
  unknown,
}

class SourceHealthCategoryEvidence {
  const SourceHealthCategoryEvidence({
    required this.category,
    required this.resultCount,
    required this.streamCount,
    required this.elapsedMs,
    this.status = SourceHealthStatus.reachable,
    this.reason = SourceHealthReason.searchResponded,
    this.httpStatusCode,
    this.mediaTransportValidated = false,
    this.qualityLabels = const <String>[],
    this.containerLabels = const <String>[],
    this.audioKinds = const <String>[],
    this.subtitleTrackCount = 0,
  });

  final String category;
  final int resultCount;
  final int streamCount;
  final int elapsedMs;
  final SourceHealthStatus status;
  final SourceHealthReason reason;
  final int? httpStatusCode;
  final bool mediaTransportValidated;
  final List<String> qualityLabels;
  final List<String> containerLabels;
  final List<String> audioKinds;
  final int subtitleTrackCount;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'category': category,
    'resultCount': resultCount,
    'streamCount': streamCount,
    'elapsedMs': elapsedMs,
    'status': status.name,
    'reason': reason.name,
    'httpStatusCode': httpStatusCode,
    'mediaTransportValidated': mediaTransportValidated,
    'qualityLabels': qualityLabels,
    'containerLabels': containerLabels,
    'audioKinds': audioKinds,
    'subtitleTrackCount': subtitleTrackCount,
  };

  factory SourceHealthCategoryEvidence.fromJson(Map<String, dynamic> json) {
    final resultCount = (json['resultCount'] as num?)?.toInt() ?? 0;
    final streamCount = (json['streamCount'] as num?)?.toInt() ?? 0;
    var status = SourceHealthStatus.values.firstWhere(
      (value) => value.name == json['status'],
      orElse: () => streamCount > 0
          ? SourceHealthStatus.healthy
          : resultCount > 0
          ? SourceHealthStatus.partial
          : SourceHealthStatus.reachable,
    );
    var reason = SourceHealthReason.values.firstWhere(
      (value) => value.name == json['reason'],
      orElse: () => streamCount > 0
          ? SourceHealthReason.streamsExtracted
          : resultCount > 0
          ? SourceHealthReason.streamExtractionFailed
          : SourceHealthReason.emptySearchResults,
    );
    final mediaTransportValidated = json['mediaTransportValidated'] == true;
    if (status == SourceHealthStatus.healthy && !mediaTransportValidated) {
      status = streamCount > 0 ? SourceHealthStatus.partial : SourceHealthStatus.reachable;
      reason = streamCount > 0 ? SourceHealthReason.streamExtractionFailed : SourceHealthReason.emptySearchResults;
    }
    return SourceHealthCategoryEvidence(
      category: '${json['category'] ?? ''}',
      resultCount: resultCount,
      streamCount: streamCount,
      elapsedMs: (json['elapsedMs'] as num?)?.toInt() ?? 0,
      status: status,
      reason: reason,
      httpStatusCode: (json['httpStatusCode'] as num?)?.toInt(),
      mediaTransportValidated: mediaTransportValidated,
      qualityLabels: _stringList(json['qualityLabels']),
      containerLabels: _stringList(json['containerLabels']),
      audioKinds: _stringList(json['audioKinds']),
      subtitleTrackCount: (json['subtitleTrackCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class SourceHealthCheckResult {
  const SourceHealthCheckResult({
    required this.id,
    required this.name,
    required this.engineLabel,
    required this.status,
    required this.reason,
    required this.elapsed,
    this.resultCount,
    this.httpStatusCode,
    this.mediaTransportValidated = false,
    this.extractedStreamCount = 0,
    this.qualityLabels = const <String>[],
    this.containerLabels = const <String>[],
    this.audioKinds = const <String>[],
    this.subtitleTrackCount = 0,
    this.categoryEvidence = const <String, SourceHealthCategoryEvidence>{},
    this.videoSource,
    this.mihonSource,
  });

  final String id;
  final String name;
  final String engineLabel;
  final SourceHealthStatus status;
  final SourceHealthReason reason;
  final Duration elapsed;
  final int? resultCount;
  final int? httpStatusCode;
  final bool mediaTransportValidated;
  final int extractedStreamCount;
  final List<String> qualityLabels;
  final List<String> containerLabels;
  final List<String> audioKinds;
  final int subtitleTrackCount;
  final Map<String, SourceHealthCategoryEvidence> categoryEvidence;
  final SourceManifest? videoSource;
  final MihonSourceInfo? mihonSource;

  bool get isChecking => status == SourceHealthStatus.checking;

  bool get isOnline =>
      status == SourceHealthStatus.healthy ||
      status == SourceHealthStatus.reachable;

  bool get needsAttention =>
      status == SourceHealthStatus.partial ||
      status == SourceHealthStatus.needsConfiguration ||
      status == SourceHealthStatus.temporarilyBlocked ||
      status == SourceHealthStatus.failed ||
      status == SourceHealthStatus.attention;

  bool get isNotTested =>
      status == SourceHealthStatus.notTested ||
      status == SourceHealthStatus.unsupported;

  String get selectionKey => videoSource != null
      ? 'video:${videoSource!.stableKey}'
      : 'mihon:${mihonSource?.packageName ?? ''}:${mihonSource?.id ?? id}';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'engineLabel': engineLabel,
    'status': status.name,
    'reason': reason.name,
    'elapsedMs': elapsed.inMilliseconds,
    'resultCount': resultCount,
    'httpStatusCode': httpStatusCode,
    'mediaTransportValidated': mediaTransportValidated,
    'extractedStreamCount': extractedStreamCount,
    'qualityLabels': qualityLabels,
    'containerLabels': containerLabels,
    'audioKinds': audioKinds,
    'subtitleTrackCount': subtitleTrackCount,
    'categoryEvidence': categoryEvidence.map(
      (key, value) => MapEntry(key, value.toJson()),
    ),
    'videoSource': videoSource == null
        ? null
        : _sourceManifestToJson(videoSource!),
    'mihonSource': mihonSource == null
        ? null
        : <String, dynamic>{
            'id': mihonSource!.id,
            'name': mihonSource!.name,
            'lang': mihonSource!.lang,
            'pkg': mihonSource!.packageName,
            'baseUrl': mihonSource!.baseUrl,
            'version': mihonSource!.version,
            'nsfw': mihonSource!.isNsfw,
            'headers': mihonSource!.headers,
          },
  };

  factory SourceHealthCheckResult.fromJson(Map<String, dynamic> json) {
    T enumValue<T extends Enum>(List<T> values, Object? raw, T fallback) {
      return values.firstWhere(
        (value) => value.name == raw,
        orElse: () => fallback,
      );
    }

    final restoredResultCount = (json['resultCount'] as num?)?.toInt();
    final restoredStreamCount =
        (json['extractedStreamCount'] as num?)?.toInt() ?? 0;
    var restoredStatus = enumValue(
      SourceHealthStatus.values,
      json['status'],
      SourceHealthStatus.checking,
    );
    var restoredReason = enumValue(
      SourceHealthReason.values,
      json['reason'],
      SourceHealthReason.unknown,
    );

    // Previous phases proved extraction only. New Healthy requires bounded
    // HTTP transport evidence for a real sample media resource.
    final restoredMediaTransportValidated = json['mediaTransportValidated'] == true;
    final isMihonResult = json['mihonSource'] is Map;
    if (!isMihonResult && restoredStatus == SourceHealthStatus.healthy && !restoredMediaTransportValidated) {
      restoredStatus = restoredStreamCount > 0 || (restoredResultCount ?? 0) > 0
          ? SourceHealthStatus.partial : SourceHealthStatus.reachable;
      restoredReason = restoredStreamCount > 0 || (restoredResultCount ?? 0) > 0
          ? SourceHealthReason.streamExtractionFailed : SourceHealthReason.emptySearchResults;
    }

    final rawMihon = json['mihonSource'];
    final mihon = rawMihon is Map
        ? MihonSourceInfo.fromJson(Map<String, dynamic>.from(rawMihon))
        : null;
    final rawVideo = json['videoSource'];
    final rawEvidence = json['categoryEvidence'];
    final evidence = <String, SourceHealthCategoryEvidence>{};
    if (rawEvidence is Map) {
      for (final entry in rawEvidence.entries) {
        if (entry.value is Map) {
          evidence[entry.key
              .toString()] = SourceHealthCategoryEvidence.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
      }
    }
    return SourceHealthCheckResult(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      engineLabel: '${json['engineLabel'] ?? ''}',
      status: restoredStatus,
      reason: restoredReason,
      elapsed: Duration(
        milliseconds: (json['elapsedMs'] as num?)?.toInt() ?? 0,
      ),
      resultCount: restoredResultCount,
      httpStatusCode: (json['httpStatusCode'] as num?)?.toInt(),
      mediaTransportValidated: restoredMediaTransportValidated,
      extractedStreamCount: restoredStreamCount,
      qualityLabels: _stringList(json['qualityLabels']),
      containerLabels: _stringList(json['containerLabels']),
      audioKinds: _stringList(json['audioKinds']),
      subtitleTrackCount: (json['subtitleTrackCount'] as num?)?.toInt() ?? 0,
      categoryEvidence: Map<String, SourceHealthCategoryEvidence>.unmodifiable(
        evidence,
      ),
      videoSource: rawVideo is Map
          ? _sourceManifestFromJson(Map<String, dynamic>.from(rawVideo))
          : null,
      mihonSource: mihon,
    );
  }
}


/// One batch-level cancellation signal. Each source receives its own Dio token,
/// so a per-source deadline cannot cancel unrelated sources in the same batch.
class SourceHealthCancellationToken {
  bool _isCancelled = false;
  String? _reason;
  final Set<void Function()> _listeners = <void Function()>{};

  bool get isCancelled => _isCancelled;
  String? get reason => _reason;

  void addListener(void Function() listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void cancel([String reason = 'Source health scan cancelled.']) {
    if (_isCancelled) return;
    _isCancelled = true;
    _reason = reason;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      try {
        listener();
      } catch (_) {
        // One broken listener must not stop the remaining probes from cancelling.
      }
    }
  }
}

/// Resource limits for diagnostic-only source health checks.
class SourceHealthProbeLimits {
  const SourceHealthProbeLimits({
    this.maxConcurrentSources = 3,
    this.maxConcurrentRequests = 4,
    this.maxConcurrentRequestsPerHost = 2,
    this.perSourceDeadline = const Duration(seconds: 75),
    this.maxTransientRetries = 1,
    this.maxRetryAfterDelay = const Duration(seconds: 2),
    this.fallbackRetryDelay = const Duration(milliseconds: 250),
  });

  final int maxConcurrentSources;
  final int maxConcurrentRequests;
  final int maxConcurrentRequestsPerHost;
  final Duration perSourceDeadline;
  final int maxTransientRetries;
  final Duration maxRetryAfterDelay;
  final Duration fallbackRetryDelay;
}

String _readString(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = map[key]?.toString().trim();
    if (value != null && value.isNotEmpty && value != 'null') return value;
  }
  return '';
}

String? _nonEmptyString(Object? raw) {
  if (raw == null) return null;
  final value = raw.toString().trim();
  return value.isEmpty || value == 'null' ? null : value;
}

List<String> _stringList(Object? raw) => raw is List
    ? raw.whereType<String>().toList(growable: false)
    : const <String>[];

Map<String, dynamic> _sourceManifestToJson(SourceManifest source) =>
    <String, dynamic>{
      'id': source.id,
      'name': source.name,
      'description': source.description,
      'version': source.version,
      'versionCode': source.versionCode,
      'apiVersion': source.apiVersion,
      'language': source.language,
      'authors': source.authors,
      'tags': source.tags,
      'homepage': source.homepage,
      'iconUrl': source.iconUrl,
      'repositoryUrl': source.repositoryUrl,
      'enabled': source.enabled,
      'installedByDefault': source.installedByDefault,
      'isFallback': source.isFallback,
      'isNsfw': source.isNsfw,
      'declaredNsfw': source.declaredNsfw,
      'status': source.status,
      'updatedAt': source.updatedAt?.toIso8601String(),
      'engine': <String, dynamic>{
        'rawType': source.engine.rawType,
        'endpoint': source.engine.endpoint,
        'priority': source.engine.priority,
        'language': source.engine.language,
        'audioLanguage': source.engine.audioLanguage,
        'qualityFilter': source.engine.qualityFilter,
        'movieUrl': source.engine.movieUrl,
        'tvUrl': source.engine.tvUrl,
        'config': source.engine.config,
      },
    };

SourceManifest _sourceManifestFromJson(Map<String, dynamic> json) {
  final rawEngine = json['engine'];
  final engine = rawEngine is Map
      ? Map<String, dynamic>.from(rawEngine)
      : <String, dynamic>{};
  final rawConfig = engine['config'];
  return SourceManifest(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    description: '${json['description'] ?? ''}',
    version: '${json['version'] ?? '1.0.0'}',
    versionCode: (json['versionCode'] as num?)?.toInt() ?? 1,
    apiVersion: (json['apiVersion'] as num?)?.toInt() ?? 1,
    language: '${json['language'] ?? 'Multi'}',
    authors: (json['authors'] as List? ?? const <dynamic>[])
        .whereType<String>()
        .toList(growable: false),
    tags: (json['tags'] as List? ?? const <dynamic>[])
        .whereType<String>()
        .toList(growable: false),
    homepage: json['homepage'] as String?,
    iconUrl: json['iconUrl'] as String?,
    repositoryUrl: json['repositoryUrl'] as String?,
    enabled: json['enabled'] != false,
    installedByDefault: json['installedByDefault'] == true,
    isFallback: json['isFallback'] == true,
    isNsfw: json['isNsfw'] == true,
    declaredNsfw: json['declaredNsfw'] as bool?,
    status: (json['status'] as num?)?.toInt() ?? 1,
    updatedAt: DateTime.tryParse('${json['updatedAt'] ?? ''}'),
    engine: SourceEngineDescriptor(
      rawType: '${engine['rawType'] ?? ''}',
      kind: sourceEngineKindFrom('${engine['rawType'] ?? ''}'),
      endpoint: '${engine['endpoint'] ?? ''}',
      priority: (engine['priority'] as num?)?.toInt() ?? 50,
      language: engine['language'] as String?,
      audioLanguage: engine['audioLanguage'] as String?,
      qualityFilter: engine['qualityFilter'] as String?,
      movieUrl: engine['movieUrl'] as String?,
      tvUrl: engine['tvUrl'] as String?,
      config: rawConfig is Map
          ? Map<String, dynamic>.from(rawConfig)
          : const <String, dynamic>{},
    ),
  );
}

/// Performs local checks against the providers installed in RAVEN23.
/// No external scraper-health service is required.
class SourceHealthProbeService {
  static const int _maxProbeResponseBytes = 512 * 1024;
  static const Object _probeCancelTokenZoneKey = #raven23SourceHealthCancelToken;

  SourceHealthProbeService({
    Dio? dio,
    QuickJsProviderRuntime? quickJsRuntime,
    MihonRuntimeService? mihonRuntime,
    SourceHostPolicy? hostPolicy,
    SourceHealthProbeLimits limits = const SourceHealthProbeLimits(),
  }) : _dio = dio ?? _createDio(),
       _quickJsRuntime = quickJsRuntime ?? QuickJsProviderRuntime(),
       _mihonRuntime = mihonRuntime ?? MihonRuntimeService.instance,
       _hostPolicy = hostPolicy ?? const SourceHostPolicy(),
       _limits = limits,
       _requestBudget = _SourceHealthRequestBudget(
         globalLimit: limits.maxConcurrentRequests,
         perHostLimit: limits.maxConcurrentRequestsPerHost,
       );

  final Dio _dio;
  final QuickJsProviderRuntime _quickJsRuntime;
  final MihonRuntimeService _mihonRuntime;
  final SourceHostPolicy _hostPolicy;
  final SourceHealthProbeLimits _limits;
  final _SourceHealthRequestBudget _requestBudget;
  final Set<CancelToken> _activeProbeTokens = <CancelToken>{};

  CancelToken? get _activeCancelToken =>
      Zone.current[_probeCancelTokenZoneKey] as CancelToken?;

  void _throwIfProbeCancelled() {
    if (_activeCancelToken?.isCancelled ?? false) {
      throw const _SourceHealthProbeCancelled();
    }
  }

  /// Releases the dedicated QuickJS engine and HTTP client owned by this probe.
  void dispose() {
    for (final token in List<CancelToken>.of(_activeProbeTokens)) {
      if (!token.isCancelled) {
        token.cancel('Source health probe service disposed.');
      }
    }
    _quickJsRuntime.dispose();
    _dio.close(force: true);
  }

  static Dio _createDio() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      sendTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 12),
      responseType: ResponseType.plain,
      headers: const <String, String>{
        'Accept': 'application/json, text/html, */*',
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
      },
    ),
  );

  Future<List<SourceHealthCheckResult>> checkVideoSources(
    List<SourceManifest> sources, {
    void Function(int completed, int total)? onProgress,
    void Function(SourceManifest source, SourceHealthCheckResult result)?
    onResult,
    SourceHealthCancellationToken? cancellationToken,
  }) async {
    if (sources.isEmpty) return const <SourceHealthCheckResult>[];
    final results = List<SourceHealthCheckResult?>.filled(sources.length, null);
    var next = 0;
    var completed = 0;
    final workerCount = math.min(
      _limits.maxConcurrentSources < 1 ? 1 : _limits.maxConcurrentSources,
      sources.length,
    ).toInt();

    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= sources.length) return;
        final source = sources[index];
        final result = await checkVideoSource(source, cancellationToken: cancellationToken);
        results[index] = result;
        onResult?.call(source, result);
        completed++;
        onProgress?.call(completed, sources.length);
      }
    }

    await Future.wait(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );
    return results.whereType<SourceHealthCheckResult>().toList(growable: false);
  }


  Future<SourceHealthCheckResult> checkVideoSource(
    SourceManifest source, {
    SourceHealthCancellationToken? cancellationToken,
  }) async {
    final watch = Stopwatch()..start();
    final requestToken = CancelToken();
    void relayCancellation() {
      if (!requestToken.isCancelled) {
        requestToken.cancel(
          cancellationToken?.reason ?? 'Source health scan cancelled.',
        );
      }
    }

    cancellationToken?.addListener(relayCancellation);
    _activeProbeTokens.add(requestToken);

    Future<SourceHealthCheckResult> probe() async {
      try {
        _throwIfProbeCancelled();
        if (source.requiresLiveTvAdapter ||
            source.engine.kind == SourceEngineKind.unsupported ||
            source.engine.kind == SourceEngineKind.httpJson ||
            source.engine.kind == SourceEngineKind.legacyScraperApi ||
            source.engine.kind == SourceEngineKind.native) {
          return _result(
            source,
            status: SourceHealthStatus.notTested,
            reason: SourceHealthReason.unsupportedEngine,
            watch: watch,
          );
        }

        switch (source.engine.kind) {
          case SourceEngineKind.javascript:
            return await _checkQuickJs(source, watch);
          case SourceEngineKind.stremio:
            return await _checkStremio(source, watch);
          case SourceEngineKind.vidkingDirect:
            return await _checkVidkingDirect(source, watch);
          case SourceEngineKind.vidkingWebView:
            return await _checkWebsite(
              source,
              'https://www.vidking.net/',
              watch,
            );
          case SourceEngineKind.webEmbed:
            return await _checkWebEmbed(source, watch);
          case SourceEngineKind.animeSite:
            return await _checkWebsite(
              source,
              _originUrl(source.homepage ?? source.engine.endpoint),
              watch,
            );
          case SourceEngineKind.httpJson:
          case SourceEngineKind.legacyScraperApi:
          case SourceEngineKind.native:
          case SourceEngineKind.unsupported:
            return _result(
              source,
              status: SourceHealthStatus.notTested,
              reason: SourceHealthReason.unsupportedEngine,
              watch: watch,
            );
        }
      } catch (error) {
        if (requestToken.isCancelled || error is _SourceHealthProbeCancelled) {
          return _result(
            source,
            status: SourceHealthStatus.notTested,
            reason: SourceHealthReason.cancelled,
            watch: watch,
          );
        }
        final failure = _classifyError(error);
        return _result(
          source,
          status: failure.status,
          reason: failure.reason,
          httpStatusCode: failure.httpStatusCode,
          watch: watch,
        );
      }
    }

    try {
      if (requestToken.isCancelled) {
        return _result(
          source,
          status: SourceHealthStatus.notTested,
          reason: SourceHealthReason.cancelled,
          watch: watch,
        );
      }
      return await runZoned<Future<SourceHealthCheckResult>>(
        probe,
        zoneValues: <Object, Object?>{
          _probeCancelTokenZoneKey: requestToken,
        },
      ).timeout(
        _limits.perSourceDeadline,
        onTimeout: () {
          if (!requestToken.isCancelled) {
            requestToken.cancel('Source health probe deadline exceeded.');
          }
          return _result(
            source,
            status: SourceHealthStatus.failed,
            reason: SourceHealthReason.timeout,
            watch: watch,
          );
        },
      );
    } finally {
      cancellationToken?.removeListener(relayCancellation);
      _activeProbeTokens.remove(requestToken);
    }
  }

  /// A lightweight, content-independent availability probe for the
  /// providers already installed on this device. It checks the endpoint only:
  /// it never runs scraper code, performs title searches, extracts streams,
  /// refreshes repositories, or inspects Mihon add-ons.
  Future<SourceHealthCheckResult> checkProviderEndpoint(
    SourceManifest source,
  ) async {
    final watch = Stopwatch()..start();
    try {
      if (source.requiresLiveTvAdapter) {
        return _result(
          source,
          status: SourceHealthStatus.notTested,
          reason: SourceHealthReason.unsupportedEngine,
          watch: watch,
        );
      }

      switch (source.engine.kind) {
        case SourceEngineKind.javascript:
          final endpoint = source.engine.endpoint.trim().isNotEmpty
              ? source.engine.endpoint.trim()
              : (source.homepage ?? '');
          return await _checkWebsite(source, endpoint, watch);
        case SourceEngineKind.stremio:
          return await _checkWebsite(
            source,
            _stremioManifestUri(source.engine.endpoint).toString(),
            watch,
          );
        case SourceEngineKind.vidkingDirect:
          return await _checkVidkingDirect(source, watch);
        case SourceEngineKind.vidkingWebView:
          return await _checkWebsite(
            source,
            'https://www.vidking.net/',
            watch,
          );
        case SourceEngineKind.webEmbed:
          return await _checkWebEmbed(source, watch);
        case SourceEngineKind.animeSite:
          return await _checkWebsite(
            source,
            _originUrl(source.homepage ?? source.engine.endpoint),
            watch,
          );
        case SourceEngineKind.httpJson:
        case SourceEngineKind.legacyScraperApi:
        case SourceEngineKind.native:
        case SourceEngineKind.unsupported:
          return _result(
            source,
            status: SourceHealthStatus.notTested,
            reason: SourceHealthReason.unsupportedEngine,
            watch: watch,
          );
      }
    } catch (error) {
      final failure = _classifyError(error);
      return _result(
        source,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: failure.httpStatusCode,
        watch: watch,
      );
    }
  }

  Future<List<SourceHealthCheckResult>> checkProviderEndpoints(
    List<SourceManifest> sources, {
    void Function(int completed, int total)? onProgress,
    void Function(SourceManifest source, SourceHealthCheckResult result)?
    onResult,
  }) async {
    if (sources.isEmpty) return const <SourceHealthCheckResult>[];
    final results = List<SourceHealthCheckResult?>.filled(sources.length, null);
    var next = 0;
    var completed = 0;
    final workerCount = math.min(3, sources.length).toInt();

    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= sources.length) return;
        final source = sources[index];
        final result = await checkProviderEndpoint(source);
        results[index] = result;
        onResult?.call(source, result);
        completed++;
        onProgress?.call(completed, sources.length);
      }
    }

    await Future.wait(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );
    return results.whereType<SourceHealthCheckResult>().toList(growable: false);
  }

  Future<SourceHealthCheckResult> _checkQuickJs(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    final info = await _quickJsRuntime.call(
      source,
      'getInfo',
      const <Object?>[],
      timeout: const Duration(seconds: 15),
      cancelToken: _activeCancelToken,
    );
    if (info is! Map) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidResponse,
        watch: watch,
      );
    }

    var hasSearchResponse = false;
    var totalResults = 0;
    var totalStreams = 0;
    var totalSubtitles = 0;
    final allQualities = <String>{};
    final allContainers = <String>{};
    final allAudioKinds = <String>{};
    final evidence = <String, SourceHealthCategoryEvidence>{};
    final categoryOutcomes = <SourceHealthCategoryEvidence>[];

    void recordCategory({
      required String providerCategory,
      required SourceHealthStatus status,
      required SourceHealthReason reason,
      required int resultCount,
      required int streamCount,
      required int elapsedMs,
      int? httpStatusCode,
      List<String> qualities = const <String>[],
      List<String> containers = const <String>[],
      List<String> audioKinds = const <String>[],
      int subtitleCount = 0,
    }) {
      for (final categoryName in _priorityCategoryNames(
        source,
        providerCategory,
      )) {
        evidence[categoryName] = SourceHealthCategoryEvidence(
          category: categoryName,
          resultCount: resultCount,
          streamCount: streamCount,
          elapsedMs: elapsedMs,
          status: status,
          reason: reason,
          httpStatusCode: httpStatusCode,
          mediaTransportValidated: status == SourceHealthStatus.healthy && streamCount > 0,
          qualityLabels: qualities,
          containerLabels: containers,
          audioKinds: audioKinds,
          subtitleTrackCount: subtitleCount,
        );
      }
      categoryOutcomes.add(
        SourceHealthCategoryEvidence(
          category: providerCategory,
          resultCount: resultCount,
          streamCount: streamCount,
          elapsedMs: elapsedMs,
          status: status,
          reason: reason,
          httpStatusCode: httpStatusCode,
          qualityLabels: qualities,
          containerLabels: containers,
          audioKinds: audioKinds,
          subtitleTrackCount: subtitleCount,
        ),
      );
    }

    for (final providerCategory in _quickJsSearchCategories(source)) {
      final categoryWatch = Stopwatch()..start();
      try {
        final sampleCandidates = <String, Map<String, dynamic>>{};
        var categoryResultCount = 0;
        _HealthFailure? searchFailure;
        var receivedSearchResponse = false;

        // Search only once on the normal path. If it returns no usable sample,
        // try one bounded fallback query instead of treating the arbitrary "M"
        // query as a representative catalogue census.
        for (final query in const <String>['M', 'A']) {
          final response = await _quickJsRuntime.call(
            source,
            'search',
            <Object?>[
              query,
              1,
              <String, dynamic>{'category': providerCategory},
            ],
            timeout: const Duration(seconds: 20),
            cancelToken: _activeCancelToken,
          );
          if (response is! List) {
            searchFailure = _classifyError(
              const FormatException(
                'Provider search() did not return a list.',
              ),
            );
            break;
          }

          receivedSearchResponse = true;
          categoryResultCount += response.length;
          for (final raw in response.whereType<Map>()) {
            final item = Map<String, dynamic>.from(raw);
            final identity = _readString(item, const <String>[
              'url',
              'link',
              'id',
            ]);
            if (identity.isEmpty) continue;
            sampleCandidates.putIfAbsent(identity, () => item);
            if (sampleCandidates.length >= 2) break;
          }
          if (sampleCandidates.isNotEmpty) break;
        }

        if (searchFailure != null) {
          final failure = searchFailure;
          recordCategory(
            providerCategory: providerCategory,
            status: failure.status,
            reason: failure.reason,
            resultCount: categoryResultCount,
            streamCount: 0,
            elapsedMs: categoryWatch.elapsed.inMilliseconds,
            httpStatusCode: failure.httpStatusCode,
          );
          if (_isTerminalQuickJsFailure(failure.status, failure.reason)) {
            break;
          }
          continue;
        }
        if (!receivedSearchResponse) {
          const error = FormatException(
            'Provider search() did not return a list.',
          );
          final failure = _classifyError(error);
          recordCategory(
            providerCategory: providerCategory,
            status: failure.status,
            reason: failure.reason,
            resultCount: categoryResultCount,
            streamCount: 0,
            elapsedMs: categoryWatch.elapsed.inMilliseconds,
            httpStatusCode: failure.httpStatusCode,
          );
          continue;
        }

        hasSearchResponse = true;
        totalResults += categoryResultCount;
        final extractedStreams = sampleCandidates.isEmpty
            ? const <UnifiedStreamOption>[]
            : await _extractQuickJsSample(
                source,
                sampleCandidates.values.toList(growable: false),
                providerCategory: providerCategory,
              );
        final mediaValidation = await _validateMediaStreams(extractedStreams);
        final streams = mediaValidation.validatedStreams;
        final qualities = streams
            .map((stream) => stream.quality?.trim() ?? '')
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
        final containers = streams
            .map((stream) => stream.container.name)
            .toSet()
            .toList()
          ..sort();
        final audioKinds = streams
            .map((stream) => stream.audioKind.name)
            .toSet()
            .toList()
          ..sort();
        final subtitleCount = streams.fold<int>(
          0,
          (total, stream) => total + stream.subtitles.length,
        );

        totalStreams += streams.length;
        totalSubtitles += subtitleCount;
        allQualities.addAll(qualities);
        allContainers.addAll(containers);
        allAudioKinds.addAll(audioKinds);

        final categoryStatus = categoryResultCount == 0
            ? SourceHealthStatus.reachable
            : streams.isNotEmpty
            ? SourceHealthStatus.healthy
            : mediaValidation.failure?.status ?? SourceHealthStatus.partial;
        final categoryReason = categoryResultCount == 0
            ? SourceHealthReason.emptySearchResults
            : streams.isNotEmpty
            ? SourceHealthReason.streamsExtracted
            : mediaValidation.failure?.reason ?? SourceHealthReason.streamExtractionFailed;
        recordCategory(
          providerCategory: providerCategory,
          status: categoryStatus,
          reason: categoryReason,
          resultCount: categoryResultCount,
          streamCount: streams.length,
          elapsedMs: categoryWatch.elapsed.inMilliseconds,
          httpStatusCode: mediaValidation.failure?.httpStatusCode,
          qualities: qualities,
          containers: containers,
          audioKinds: audioKinds,
          subtitleCount: subtitleCount,
        );
        if (_isTerminalQuickJsFailure(categoryStatus, categoryReason)) {
          break;
        }
      } catch (error) {
        _throwIfProbeCancelled();
        final failure = _classifyError(error);
        recordCategory(
          providerCategory: providerCategory,
          status: failure.status,
          reason: failure.reason,
          resultCount: 0,
          streamCount: 0,
          elapsedMs: categoryWatch.elapsed.inMilliseconds,
          httpStatusCode: failure.httpStatusCode,
        );
        if (_isTerminalQuickJsFailure(failure.status, failure.reason)) {
          break;
        }
      }
    }

    if (!hasSearchResponse) {
      if (categoryOutcomes.isEmpty) {
        return _result(
          source,
          status: SourceHealthStatus.failed,
          reason: SourceHealthReason.invalidResponse,
          watch: watch,
        );
      }
      final rankedFailures = List<SourceHealthCategoryEvidence>.of(
        categoryOutcomes,
      )..sort(
          (left, right) => _categoryFailurePriority(
            right.status,
          ).compareTo(_categoryFailurePriority(left.status)),
        );
      final primaryFailure = rankedFailures.first;
      return _result(
        source,
        status: primaryFailure.status,
        reason: primaryFailure.reason,
        httpStatusCode: primaryFailure.httpStatusCode,
        categoryEvidence: evidence,
        watch: watch,
      );
    }

    final allCategoriesEmpty = categoryOutcomes.isNotEmpty &&
        categoryOutcomes.every(
          (item) => item.reason == SourceHealthReason.emptySearchResults,
        );
    final allCategoriesValidated = totalStreams > 0 &&
        categoryOutcomes.isNotEmpty &&
        categoryOutcomes.every(
          (item) => item.status == SourceHealthStatus.healthy,
        );
    SourceHealthCategoryEvidence? terminalOutcome;
    for (final outcome in categoryOutcomes) {
      if (_isTerminalQuickJsFailure(outcome.status, outcome.reason)) {
        terminalOutcome = outcome;
        break;
      }
    }
    final isSingleTerminalCategory =
        terminalOutcome != null && categoryOutcomes.length == 1;
    final resultStatus = isSingleTerminalCategory
        ? terminalOutcome.status
        : allCategoriesValidated
        ? SourceHealthStatus.healthy
        : allCategoriesEmpty
        ? SourceHealthStatus.reachable
        : SourceHealthStatus.partial;
    final hasMixedCategoryEvidence =
        categoryOutcomes.map((item) => item.status).toSet().length > 1;
    final reason = isSingleTerminalCategory
        ? terminalOutcome.reason
        : switch (resultStatus) {
            SourceHealthStatus.healthy => SourceHealthReason.streamsExtracted,
            SourceHealthStatus.reachable => SourceHealthReason.emptySearchResults,
            _ => hasMixedCategoryEvidence
                ? SourceHealthReason.partialCategoryFailure
                : SourceHealthReason.streamExtractionFailed,
          };

    return _result(
      source,
      status: resultStatus,
      reason: reason,
      httpStatusCode: terminalOutcome?.httpStatusCode,
      resultCount: totalResults,
      extractedStreamCount: totalStreams,
      qualityLabels: allQualities.toList()..sort(),
      containerLabels: allContainers.toList()..sort(),
      audioKinds: allAudioKinds.toList()..sort(),
      subtitleTrackCount: totalSubtitles,
      categoryEvidence: evidence,
      mediaTransportValidated: totalStreams > 0,
      watch: watch,
    );
  }

  bool _isTerminalQuickJsFailure(
    SourceHealthStatus status,
    SourceHealthReason reason,
  ) =>
      status == SourceHealthStatus.needsConfiguration ||
      status == SourceHealthStatus.temporarilyBlocked ||
      reason == SourceHealthReason.unauthorized ||
      reason == SourceHealthReason.forbidden ||
      reason == SourceHealthReason.rateLimited ||
      reason == SourceHealthReason.cloudflare ||
      reason == SourceHealthReason.configurationRequired;

  int _categoryFailurePriority(SourceHealthStatus status) => switch (status) {
    SourceHealthStatus.needsConfiguration => 4,
    SourceHealthStatus.temporarilyBlocked => 3,
    SourceHealthStatus.failed => 2,
    SourceHealthStatus.partial || SourceHealthStatus.attention => 1,
    _ => 0,
  };

  Future<List<UnifiedStreamOption>> _extractQuickJsSample(
    SourceManifest source,
    List<dynamic> response, {
    required String providerCategory,
  }) async {
    final candidates = response
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where(
          (item) =>
              _readString(item, const <String>['url', 'link', 'id']).isNotEmpty,
        )
        .take(2)
        .toList(growable: false);
    final extracted = <UnifiedStreamOption>[];

    for (final candidate in candidates) {
      final listingUrl = _readString(candidate, const <String>[
        'url',
        'link',
        'id',
      ]);
      var targetUrl = listingUrl;
      if (providerCategory == 'sub') {
        targetUrl =
            await _firstQuickJsEpisodeUrl(source, listingUrl) ?? listingUrl;
      }

      try {
        final rawStreams = await _quickJsRuntime.call(
          source,
          'getVideoSources',
          <Object?>[targetUrl, false],
          timeout: const Duration(seconds: 25),
          cancelToken: _activeCancelToken,
        );
        final streams = mapQuickJsVideoSources(source, rawStreams)
            .where((stream) => stream.isPlayable)
            .toList(growable: false);

        // With one listing result, retain two server/quality alternatives.
        // With multiple listing results, sample one stream from each so a bad
        // first title cannot monopolize the bounded transport-validation slots.
        extracted.addAll(streams.take(candidates.length > 1 ? 1 : 2));
        if (extracted.length >= 2) break;
      } catch (_) {
        _throwIfProbeCancelled();
        // Continue to the next real catalogue result. No title or ID is made up.
      }
    }
    return List<UnifiedStreamOption>.unmodifiable(extracted);
  }

  Future<String?> _firstQuickJsEpisodeUrl(
    SourceManifest source,
    String seriesUrl,
  ) async {
    List<dynamic> episodes = const <dynamic>[];
    try {
      final detail = await _quickJsRuntime.call(source, 'getDetail', <Object?>[
        seriesUrl,
      ], timeout: const Duration(seconds: 12), cancelToken: _activeCancelToken);
      if (detail is Map && detail['episodes'] is List) {
        episodes = detail['episodes'] as List<dynamic>;
      }
    } catch (_) {
      _throwIfProbeCancelled();
      // getDetail is optional in the source contract.
    }

    if (episodes.isEmpty) {
      try {
        final rawEpisodes = await _quickJsRuntime.call(
          source,
          'getEpisodes',
          <Object?>[
            seriesUrl,
            <String, dynamic>{'category': 'sub'},
          ],
          timeout: const Duration(seconds: 15),
          cancelToken: _activeCancelToken,
        );
        if (rawEpisodes is List) {
          episodes = rawEpisodes;
        } else if (rawEpisodes is Map && rawEpisodes['episodes'] is List) {
          episodes = rawEpisodes['episodes'] as List<dynamic>;
        }
      } catch (_) {
        _throwIfProbeCancelled();
        // Some providers expose streams directly on the series URL.
      }
    }

    for (final raw in episodes) {
      if (raw is! Map) continue;
      final url = _readString(Map<String, dynamic>.from(raw), const <String>[
        'url',
        'link',
        'id',
      ]);
      if (url.isNotEmpty) return url;
    }
    return null;
  }

  List<String> _priorityCategoryNames(
    SourceManifest source,
    String providerCategory,
  ) {
    if (providerCategory == 'movie') return const <String>['movies'];
    final tags = source.tags
        .map((tag) => tag.trim().toLowerCase().replaceAll('_', '-'))
        .toSet();
    final providerType = (source.engine.config['providerType'] ?? '')
        .toString()
        .toLowerCase();
    final hasAnime =
        source.isAnimeOnly ||
        providerType.contains('anime') ||
        providerType.contains('donghua') ||
        tags.contains('anime') ||
        tags.contains('donghua');
    final hasSeries = tags.any(
      const <String>{'series', 'tv', 'show', 'shows'}.contains,
    );
    if (hasAnime && hasSeries) return const <String>['anime', 'series'];
    if (hasAnime) return const <String>['anime'];
    return const <String>['series'];
  }

  List<String> _quickJsSearchCategories(SourceManifest source) {
    final providerType = (source.engine.config['providerType'] ?? '')
        .toString()
        .toLowerCase();
    final tags = source.tags
        .map((tag) => tag.toLowerCase().replaceAll('_', '-'))
        .toSet();
    final hasMovies = tags.any(
      const <String>{'movie', 'movies', 'film', 'films'}.contains,
    );
    final hasSeries = tags.any(
      const <String>{'series', 'tv', 'show', 'shows'}.contains,
    );
    final advertisesAnime =
        source.isAnimeOnly ||
        providerType.contains('anime') ||
        providerType.contains('donghua') ||
        tags.contains('anime') ||
        tags.contains('donghua');
    if ((advertisesAnime && !hasMovies) || (hasSeries && !hasMovies)) {
      return const <String>['sub'];
    }
    if (hasMovies && !hasSeries && !advertisesAnime) {
      return const <String>['movie'];
    }
    // For mixed or undeclared sources, test both movie and sub contracts so
    // one successful category cannot hide a broken second category.
    return const <String>['movie', 'sub'];
  }



  Future<_MediaValidationSummary> _validateMediaStreams(List<UnifiedStreamOption> streams) async {
    final valid = <UnifiedStreamOption>[];
    _MediaProbeOutcome? strongestFailure;
    var attempts = 0;
    for (final stream in streams) {
      if (!stream.isPlayable || stream.container == StreamContainer.torrent ||
          (stream.drmType?.trim().isNotEmpty ?? false)) continue;
      if (attempts >= 2) break;
      attempts++;
      final result = await _validateMediaStream(stream.url, container: stream.container);
      if (result.validated) {
        valid.add(stream);
      } else if (strongestFailure == null ||
          _mediaFailurePriority(result) > _mediaFailurePriority(strongestFailure)) {
        strongestFailure = result;
      }
    }
    if (attempts == 0 && streams.isNotEmpty) strongestFailure = const _MediaProbeOutcome();
    return _MediaValidationSummary(validatedStreams: List<UnifiedStreamOption>.unmodifiable(valid), failure: strongestFailure);
  }

  int _mediaFailurePriority(_MediaProbeOutcome value) => switch (value.status) {
    SourceHealthStatus.needsConfiguration => 5,
    SourceHealthStatus.temporarilyBlocked => 4,
    SourceHealthStatus.failed => 3,
    SourceHealthStatus.partial || SourceHealthStatus.attention => 2,
    _ => 0,
  };

  Future<_MediaProbeOutcome> _validateMediaStream(
    String rawUrl, {
    StreamContainer container = StreamContainer.unknown,
    Map<String, String> headers = const <String, String>{},
  }) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    var kind = container;
    if (kind == StreamContainer.unknown) {
      kind = uri.path.toLowerCase().endsWith('.m3u8')
          ? StreamContainer.hls
          : uri.path.toLowerCase().endsWith('.mpd')
          ? StreamContainer.dash
          : StreamContainer.mp4;
    }
    try {
      return switch (kind) {
        StreamContainer.hls => await _validateHls(uri, headers: headers),
        StreamContainer.dash => await _validateDash(uri, headers: headers),
        StreamContainer.mp4 || StreamContainer.webm => await _validateRange(
          uri,
          headers: headers,
        ),
        StreamContainer.torrent || StreamContainer.unknown =>
          const _MediaProbeOutcome(),
      };
    } catch (error) {
      final failure = _classifyError(error);
      return _MediaProbeOutcome(
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: failure.httpStatusCode,
      );
    }
  }

  Map<String, String> _stremioStreamRequestHeaders(
    Map<String, dynamic> stream,
  ) {
    final behaviorHints = stream['behaviorHints'];
    final proxyHeaders = behaviorHints is Map
        ? behaviorHints['proxyHeaders']
        : null;
    final proxyRequest = proxyHeaders is Map ? proxyHeaders['request'] : null;
    final merged = <String, MapEntry<String, String>>{};

    void merge(dynamic rawHeaders) {
      if (rawHeaders is! Map) return;
      for (final entry in rawHeaders.entries) {
        if (entry.key == null || entry.value == null) continue;
        final name = entry.key.toString().trim();
        final value = entry.value.toString();
        final normalizedName = name.toLowerCase();
        if (!RegExp(r"^[A-Za-z0-9!#$%&'*+.^_|~-]{1,64}$").hasMatch(name) ||
            value.length > 2048 ||
            value.contains('\r') ||
            value.contains('\n') ||
            value.contains('\u0000')) {
          continue;
        }
        if (const <String>{
          'host',
          'connection',
          'content-length',
          'transfer-encoding',
          'proxy-connection',
          'proxy-authorization',
          'keep-alive',
          'te',
          'trailer',
          'upgrade',
          'set-cookie',
          'range',
        }.contains(normalizedName)) {
          continue;
        }
        merged[normalizedName] = MapEntry<String, String>(name, value);
      }
    }

    merge(proxyRequest);
    merge(stream['headers']);

    final result = <String, String>{};
    var totalCharacters = 0;
    for (final entry in merged.values) {
      final size = entry.key.length + entry.value.length;
      if (result.length >= 16 || totalCharacters + size > 8192) break;
      result[entry.key] = entry.value;
      totalCharacters += size;
    }
    return result;
  }

  bool _sameHttpOrigin(Uri first, Uri second) =>
      first.scheme.toLowerCase() == second.scheme.toLowerCase() &&
      first.host.toLowerCase() == second.host.toLowerCase() &&
      first.port == second.port;

  Map<String, String> _headersForMediaTarget(
    Uri originalStreamUri,
    Uri targetUri,
    Map<String, String> headers,
  ) => _sameHttpOrigin(originalStreamUri, targetUri)
      ? headers
      : _rangeOnlyHeaders(headers);

  Map<String, String> _rangeOnlyHeaders(Map<String, String> headers) =>
      <String, String>{
        for (final entry in headers.entries)
          if (entry.key.toLowerCase() == 'range') entry.key: entry.value,
      };

  _MediaProbeOutcome? _mediaHttpFailure(Response<String> response) {
    final code = response.statusCode ?? 0;
    if (_looksLikeCloudflare(response.data, response.headers, statusCode: code)) {
      return _MediaProbeOutcome(status: SourceHealthStatus.temporarilyBlocked, reason: SourceHealthReason.cloudflare, httpStatusCode: code > 0 ? code : null);
    }
    if (code >= 200 && code < 300) return null;
    final failure = _classifyResponse(response);
    return _MediaProbeOutcome(status: failure.status, reason: failure.reason, httpStatusCode: code > 0 ? code : failure.httpStatusCode);
  }

  Future<_MediaProbeOutcome> _validateRange(
    Uri uri, {
    String range = 'bytes=0-0',
    Map<String, String> headers = const <String, String>{},
  }) async {
    final match = RegExp(r'^bytes=(\d+)-(\d+)
    var failure = _mediaHttpFailure(response);
    if (failure != null) return failure;
    var lines = (response.data ?? '').replaceAll('\r','').split('\n').map((v)=>v.trim()).toList();
    if (!lines.contains('#EXTM3U')) return const _MediaProbeOutcome();
    var playlistUri = response.realUri;
    final variant = _firstHlsVariant(lines);
    if (variant != null) {
      final variantUri = playlistUri.resolve(variant);
      if (playlistUri.scheme == 'https' && variantUri.scheme != 'https') {
        return const _MediaProbeOutcome(
          status: SourceHealthStatus.failed,
          reason: SourceHealthReason.invalidEndpoint,
        );
      }
      response = await _safeGet(
        variantUri,
        headers: _headersForMediaTarget(uri, variantUri, headers),
      );
      failure = _mediaHttpFailure(response);
      if (failure != null) return failure;
      lines = (response.data ?? '').replaceAll('\r','').split('\n').map((v)=>v.trim()).toList();
      if (!lines.contains('#EXTM3U') || _firstHlsVariant(lines) != null) return const _MediaProbeOutcome();
      playlistUri = response.realUri;
    }
    final segment = _firstHlsSegment(lines);
    if (segment == null) return const _MediaProbeOutcome();
    final segmentUri = playlistUri.resolve(segment);
    if (playlistUri.scheme == 'https' && segmentUri.scheme != 'https') {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    return _validateRange(
      segmentUri,
      headers: _headersForMediaTarget(uri, segmentUri, headers),
    );
  }

  String? _firstHlsVariant(List<String> lines) {
    for (var i=0;i<lines.length;i++) {
      if (!lines[i].toUpperCase().startsWith('#EXT-X-STREAM-INF:')) continue;
      for (var j=i+1;j<lines.length;j++) {
        final value=lines[j].trim();
        if (value.isNotEmpty && !value.startsWith('#')) return value;
      }
      return null;
    }
    return null;
  }

  String? _firstHlsSegment(List<String> lines) {
    for (var i=0;i<lines.length;i++) {
      if (!lines[i].toUpperCase().startsWith('#EXTINF:')) continue;
      for (var j=i+1;j<lines.length;j++) {
        final value=lines[j].trim();
        if (value.isNotEmpty && !value.startsWith('#')) return value;
      }
    }
    for (final line in lines) {
      if (line.toUpperCase().startsWith('#EXT-X-PART:')) {
        final match=RegExp(r'(?:^|,)URI="([^"]+)"').firstMatch(line);
        if (match!=null) return match.group(1);
      }
    }
    return null;
  }

  Future<_MediaProbeOutcome> _validateDash(
    Uri uri, {
    Map<String, String> headers = const <String, String>{},
  }) async {
    final response = await _safeGet(uri, headers: headers);
    final failure = _mediaHttpFailure(response);
    if (failure != null) return failure;
    late final XmlDocument xml;
    try { xml=XmlDocument.parse(response.data ?? ''); } catch (_) { return const _MediaProbeOutcome(); }
    final root=xml.rootElement;
    if (root.name.local!='MPD') return const _MediaProbeOutcome();
    final period=_xmlChild(root,'Period');
    final adaptation=_xmlChild(period,'AdaptationSet');
    final representation=_xmlChild(adaptation,'Representation');
    if (period==null) return const _MediaProbeOutcome();
    var base=response.realUri;
    for (final node in <XmlElement?>[root,period,adaptation,representation]) {
      final text=_xmlChild(node,'BaseURL')?.innerText.trim();
      if (text!=null && text.isNotEmpty) base=base.resolve(text);
    }
    if (response.realUri.scheme == 'https' && base.scheme != 'https') {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    String? initialization;
    String? byteRange;
    final template=_xmlChild(representation,'SegmentTemplate') ??
      _xmlChild(adaptation,'SegmentTemplate') ?? _xmlChild(period,'SegmentTemplate');
    if (template!=null) {
      initialization=template.getAttribute('initialization');
      if (initialization!=null) {
        final id=representation?.getAttribute('id');
        final bandwidth=representation?.getAttribute('bandwidth');
        if (id!=null) initialization=initialization.replaceAll(r'$RepresentationID$',id);
        if (bandwidth!=null) initialization=initialization.replaceAll(r'$Bandwidth$',bandwidth);
      }
    }
    final list=_xmlChild(representation,'SegmentList') ?? _xmlChild(adaptation,'SegmentList') ?? _xmlChild(period,'SegmentList');
    if (initialization==null && list!=null) {
      final init=_xmlChild(list,'Initialization');
      initialization=init?.getAttribute('sourceURL');
      byteRange=init?.getAttribute('range');
      initialization ??= _xmlChild(list,'SegmentURL')?.getAttribute('media');
    }
    final segmentBase=_xmlChild(representation,'SegmentBase') ?? _xmlChild(adaptation,'SegmentBase') ?? _xmlChild(period,'SegmentBase');
    if (initialization==null && segmentBase!=null) {
      final init=_xmlChild(segmentBase,'Initialization');
      initialization=init?.getAttribute('sourceURL');
      byteRange ??=init?.getAttribute('range');
    }
    if (initialization!=null && initialization.contains(r'$')) return const _MediaProbeOutcome();
    if (initialization==null) {
      if (byteRange==null || !RegExp(r'^\d+-\d+$').hasMatch(byteRange)) return const _MediaProbeOutcome();
      return _validateRange(
        base,
        range: 'bytes=$byteRange',
        headers: _headersForMediaTarget(uri, base, headers),
      );
    }
    if (byteRange!=null && !RegExp(r'^\d+-\d+$').hasMatch(byteRange)) return const _MediaProbeOutcome();
    final initializationUri=base.resolve(initialization);
    if (response.realUri.scheme == 'https' && initializationUri.scheme != 'https') {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    return _validateRange(
      initializationUri,
      range: byteRange == null ? 'bytes=0-0' : 'bytes=$byteRange',
      headers: _headersForMediaTarget(uri, initializationUri, headers),
    );
  }

  XmlElement? _xmlChild(XmlElement? parent,String name) {
    if (parent==null) return null;
    for (final child in parent.children.whereType<XmlElement>()) {
      if (child.name.local==name) return child;
    }
    return null;
  }

  Future<SourceHealthCheckResult> _checkStremio(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    if (source.engine.config['configurationRequired'] == true ||
        source.engine.config['needsConfiguration'] == true) {
      return _result(
        source,
        status: SourceHealthStatus.needsConfiguration,
        reason: SourceHealthReason.configurationRequired,
        watch: watch,
      );
    }

    final manifestUri = _stremioManifestUri(source.engine.endpoint);
    final manifestResponse = await _safeGet(manifestUri);
    final manifestStatus = manifestResponse.statusCode ?? 0;
    if (manifestStatus < 200 || manifestStatus >= 300) {
      final failure = _classifyResponse(manifestResponse);
      return _result(
        source,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final manifest = _decodeStremioObject(manifestResponse);
    if (manifest == null) {
      final blocked = _looksLikeCloudflare(
        manifestResponse.data,
        manifestResponse.headers,
        statusCode: manifestStatus,
      );
      final needsConfiguration =
          _isStremioConfigurationPage(manifestResponse);
      return _result(
        source,
        status: blocked
            ? SourceHealthStatus.temporarilyBlocked
            : needsConfiguration
            ? SourceHealthStatus.needsConfiguration
            : SourceHealthStatus.failed,
        reason: blocked
            ? SourceHealthReason.cloudflare
            : needsConfiguration
            ? SourceHealthReason.configurationRequired
            : SourceHealthReason.invalidResponse,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final rawResources = manifest['resources'];
    if (_nonEmptyString(manifest['id']) == null ||
        rawResources is! List ||
        rawResources.isEmpty ||
        rawResources.length > 64 ||
        rawResources.every((resource) => _stremioResourceName(resource) == null) ||
        (manifest.containsKey('types') && manifest['types'] is! List) ||
        (manifest.containsKey('idPrefixes') &&
            manifest['idPrefixes'] is! List) ||
        (manifest.containsKey('catalogs') && manifest['catalogs'] is! List) ||
        (manifest.containsKey('behaviorHints') &&
            manifest['behaviorHints'] is! Map)) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidResponse,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final behaviorHints = manifest['behaviorHints'];
    if (behaviorHints is Map &&
        behaviorHints['configurationRequired'] == true) {
      return _result(
        source,
        status: SourceHealthStatus.needsConfiguration,
        reason: SourceHealthReason.configurationRequired,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final rootTypes = _stringList(manifest['types'])
        .map((value) => value.toLowerCase())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
    final rootIdPrefixes = _stringList(manifest['idPrefixes'])
        .where((value) => value.isNotEmpty)
        .toList(growable: false);

    if (!_stremioSupportsResource(
      rawResources,
      'catalog',
      rootTypes: rootTypes,
      rootIdPrefixes: rootIdPrefixes,
    )) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final rawCatalogs = manifest['catalogs'];
    if (rawCatalogs is! List || rawCatalogs.isEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    // Retain at most two optional-extra-free, resource-compatible
    // catalogues per category: a default and one bounded alternate.
    final catalogsByCategory = <String, List<Map<String, dynamic>>>{};
    for (final rawCatalog in rawCatalogs.whereType<Map>()) {
      final candidate = Map<String, dynamic>.from(rawCatalog);
      final catalogId = _nonEmptyString(candidate['id']);
      final catalogType = _nonEmptyString(candidate['type'])?.toLowerCase();
      if (catalogId == null ||
          catalogType == null ||
          !_stremioSupportsResource(
            rawResources,
            'catalog',
            type: catalogType,
            rootTypes: rootTypes,
            rootIdPrefixes: rootIdPrefixes,
          )) {
        continue;
      }
      final extra = candidate['extra'];
      final requiresExtra = extra is List && extra.any(
        (item) => item is Map && item['isRequired'] == true,
      );
      if (requiresExtra) continue;

      final category = _stremioCategoryName(catalogType);
      final candidates = catalogsByCategory.putIfAbsent(
        category,
        () => <Map<String, dynamic>>[],
      );
      if (candidates.length < 2) candidates.add(candidate);
    }

    if (catalogsByCategory.isEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    // Prefer RAVEN23's core VOD lanes irrespective of upstream manifest
    // ordering. Fill any remaining slot from other distinct types in their
    // original declaration order; never exceed the three-category budget.
    const preferredCategoryOrder = <String>['movies', 'series', 'anime'];
    final orderedCategoryNames = <String>[
      ...preferredCategoryOrder.where(catalogsByCategory.containsKey),
      ...catalogsByCategory.keys.where(
        (category) => !preferredCategoryOrder.contains(category),
      ),
    ].take(3);

    final categoryResults = <SourceHealthCheckResult>[];
    for (final categoryName in orderedCategoryNames) {
      final categoryWatch = Stopwatch()..start();
      final result = await _checkStremioCategoryWithFallback(
        source,
        manifestUri: manifestUri,
        rawResources: rawResources,
        rootTypes: rootTypes,
        rootIdPrefixes: rootIdPrefixes,
        catalogs: catalogsByCategory[categoryName]!,
        categoryWatch: categoryWatch,
      );
      categoryResults.add(result);

      // Authentication/configuration and anti-bot blocks generally apply to
      // the whole add-on. Preserve the category evidence and stop there rather
      // than repeating requests against the same blocked service.
      if (result.status == SourceHealthStatus.needsConfiguration ||
          result.status == SourceHealthStatus.temporarilyBlocked ||
          result.reason == SourceHealthReason.unauthorized ||
          result.reason == SourceHealthReason.forbidden ||
          result.reason == SourceHealthReason.rateLimited ||
          result.reason == SourceHealthReason.cloudflare ||
          result.reason == SourceHealthReason.configurationRequired) {
        break;
      }
    }

    final categoryEvidence = <String, SourceHealthCategoryEvidence>{};
    for (final result in categoryResults) {
      categoryEvidence.addAll(result.categoryEvidence);
    }

    final firstResult = categoryResults.first;
    final sameOutcome = categoryResults.every(
      (result) =>
          result.status == firstResult.status &&
          result.reason == firstResult.reason,
    );
    final allHealthy = categoryResults.every(
      (result) => result.status == SourceHealthStatus.healthy,
    );
    final allReachable = categoryResults.every(
      (result) => result.status == SourceHealthStatus.reachable,
    );

    final aggregateStatus = allHealthy
        ? SourceHealthStatus.healthy
        : allReachable
        ? SourceHealthStatus.reachable
        : sameOutcome
        ? firstResult.status
        : SourceHealthStatus.partial;
    final aggregateReason = allHealthy
        ? SourceHealthReason.streamsExtracted
        : allReachable
        ? categoryResults.every(
                (result) =>
                    result.reason == SourceHealthReason.emptySearchResults,
              )
              ? SourceHealthReason.emptySearchResults
              : SourceHealthReason.endpointResponded
        : sameOutcome
        ? firstResult.reason
        : SourceHealthReason.partialCategoryFailure;

    final firstHttpFailure = categoryResults
        .map((result) => result.httpStatusCode)
        .firstWhere((value) => value != null, orElse: () => null);
    final totalResults = categoryResults.fold<int>(
      0,
      (total, result) => total + (result.resultCount ?? 0),
    );
    final totalStreams = categoryResults.fold<int>(
      0,
      (total, result) => total + result.extractedStreamCount,
    );

    return _result(
      source,
      status: aggregateStatus,
      reason: aggregateReason,
      resultCount: totalResults,
      extractedStreamCount: totalStreams,
      mediaTransportValidated: totalStreams > 0,
      httpStatusCode: firstHttpFailure,
      categoryEvidence: categoryEvidence,
      watch: watch,
    );
  }

  bool _isTerminalStremioResult(SourceHealthCheckResult result) =>
      result.status == SourceHealthStatus.needsConfiguration ||
      result.status == SourceHealthStatus.temporarilyBlocked ||
      result.reason == SourceHealthReason.unauthorized ||
      result.reason == SourceHealthReason.forbidden ||
      result.reason == SourceHealthReason.rateLimited ||
      result.reason == SourceHealthReason.cloudflare ||
      result.reason == SourceHealthReason.configurationRequired;

  bool _shouldTryAlternateStremioCatalog(SourceHealthCheckResult result) =>
      (result.status == SourceHealthStatus.reachable &&
          (result.reason == SourceHealthReason.emptySearchResults ||
              result.reason == SourceHealthReason.endpointResponded)) ||
      (result.status == SourceHealthStatus.failed &&
          result.reason == SourceHealthReason.pathNotFound);

  Future<SourceHealthCheckResult> _checkStremioCategoryWithFallback(
    SourceManifest source, {
    required Uri manifestUri,
    required List<dynamic> rawResources,
    required List<String> rootTypes,
    required List<String> rootIdPrefixes,
    required List<Map<String, dynamic>> catalogs,
    required Stopwatch categoryWatch,
  }) async {
    SourceHealthCheckResult? lastResult;
    final candidateCount = math.min(2, catalogs.length).toInt();
    for (var index = 0; index < candidateCount; index++) {
      // _checkStremioCatalog stops the category watch when it builds each
      // result. Resume it only when testing the one allowed alternate.
      if (index > 0) categoryWatch.start();
      final result = await _checkStremioCatalog(
        source,
        manifestUri: manifestUri,
        rawResources: rawResources,
        rootTypes: rootTypes,
        rootIdPrefixes: rootIdPrefixes,
        catalog: catalogs[index],
        categoryWatch: categoryWatch,
      );
      lastResult = result;
      if (index + 1 >= candidateCount ||
          _isTerminalStremioResult(result) ||
          !_shouldTryAlternateStremioCatalog(result)) {
        return result;
      }
    }
    return lastResult!;
  }

  Future<SourceHealthCheckResult> _checkStremioCatalog(
    SourceManifest source, {
    required Uri manifestUri,
    required List<dynamic> rawResources,
    required List<String> rootTypes,
    required List<String> rootIdPrefixes,
    required Map<String, dynamic> catalog,
    required Stopwatch categoryWatch,
  }) async {
    final catalogId = _nonEmptyString(catalog['id']);
    final catalogType = _nonEmptyString(catalog['type'])?.toLowerCase();
    if (catalogId == null || catalogType == null) {
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: 'unknown',
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidResponse,
      );
    }
    final category = _stremioCategoryName(catalogType);
    final catalogUri = _stremioResourceUri(
      manifestUri,
      <String>['catalog', catalogType, catalogId + '.json'],
    );

    late final Response<String> catalogResponse;
    try {
      catalogResponse = await _safeGet(catalogUri);
    } catch (error) {
      final failure = _classifyError(error);
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: failure.httpStatusCode,
      );
    }

    final catalogStatus = catalogResponse.statusCode ?? 0;
    if (catalogStatus < 200 || catalogStatus >= 300) {
      final failure = _classifyResponse(catalogResponse);
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: catalogStatus,
      );
    }

    final catalogPayload = _decodeStremioObject(catalogResponse);
    final rawMetas = catalogPayload?['metas'];
    if (rawMetas is! List) {
      final blocked = _looksLikeCloudflare(
        catalogResponse.data,
        catalogResponse.headers,
        statusCode: catalogStatus,
      );
      final needsConfiguration =
          _isStremioConfigurationPage(catalogResponse);
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: blocked
            ? SourceHealthStatus.temporarilyBlocked
            : needsConfiguration
            ? SourceHealthStatus.needsConfiguration
            : SourceHealthStatus.failed,
        reason: blocked
            ? SourceHealthReason.cloudflare
            : needsConfiguration
            ? SourceHealthReason.configurationRequired
            : SourceHealthReason.invalidResponse,
        httpStatusCode: catalogStatus,
      );
    }
    if (rawMetas.isEmpty) {
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.emptySearchResults,
        httpStatusCode: catalogStatus,
      );
    }

    final sampleMetas = <Map<String, dynamic>>[];
    for (final rawMeta in rawMetas.whereType<Map>()) {
      final candidate = Map<String, dynamic>.from(rawMeta);
      final metaId = _nonEmptyString(candidate['id']);
      final metaType =
          (_nonEmptyString(candidate['type']) ?? catalogType).toLowerCase();
      if (metaId == null || metaType != catalogType) continue;
      candidate['type'] = metaType;
      if (!_stremioSupportsResource(
        rawResources,
        'stream',
        type: metaType,
        id: metaId,
        rootTypes: rootTypes,
        rootIdPrefixes: rootIdPrefixes,
        requireType: true,
      )) {
        continue;
      }
      sampleMetas.add(candidate);
      if (sampleMetas.length >= 2) break;
    }

    if (sampleMetas.isEmpty) {
      final hasUsableMeta = rawMetas.whereType<Map>().any(
        (item) => _nonEmptyString(item['id']) != null,
      );
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        resultCount: rawMetas.length,
        status: hasUsableMeta
            ? SourceHealthStatus.reachable
            : SourceHealthStatus.failed,
        reason: hasUsableMeta
            ? SourceHealthReason.endpointResponded
            : SourceHealthReason.invalidResponse,
        httpStatusCode: catalogStatus,
      );
    }

    _MediaProbeOutcome? bestFailure;
    // Count distinct direct transport URLs across all selected metadata
    // entries, not just one URL per metadata response.
    final sampledStreamUrls = <String>{};
    var transportAttempts = 0;
    var lastStreamStatus = catalogStatus;

    for (final sampleMeta in sampleMetas) {
      final metaId = _nonEmptyString(sampleMeta['id'])!;
      final metaType = _nonEmptyString(sampleMeta['type'])!;
      final streamUri = _stremioResourceUri(
        manifestUri,
        <String>['stream', metaType, metaId + '.json'],
      );

      late final Response<String> streamResponse;
      try {
        streamResponse = await _safeGet(streamUri);
      } catch (error) {
        final failure = _classifyError(error);
        final outcome = _MediaProbeOutcome(
          status: failure.status,
          reason: failure.reason,
          httpStatusCode: failure.httpStatusCode,
        );
        if (_isTerminalStremioFailure(outcome)) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            status: outcome.status,
            reason: outcome.reason,
            httpStatusCode: outcome.httpStatusCode,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      lastStreamStatus = streamResponse.statusCode ?? 0;
      if (lastStreamStatus < 200 || lastStreamStatus >= 300) {
        final failure = _classifyResponse(streamResponse);
        final outcome = _MediaProbeOutcome(
          status: failure.status,
          reason: failure.reason,
          httpStatusCode: lastStreamStatus,
        );
        if (_isTerminalStremioFailure(outcome)) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            status: outcome.status,
            reason: outcome.reason,
            httpStatusCode: outcome.httpStatusCode,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      final streamPayload = _decodeStremioObject(streamResponse);
      final rawStreams = streamPayload?['streams'];
      if (rawStreams is! List) {
        final blocked = _looksLikeCloudflare(
          streamResponse.data,
          streamResponse.headers,
          statusCode: lastStreamStatus,
        );
        final needsConfiguration =
            _isStremioConfigurationPage(streamResponse);
        final outcome = _MediaProbeOutcome(
          status: blocked
              ? SourceHealthStatus.temporarilyBlocked
              : needsConfiguration
              ? SourceHealthStatus.needsConfiguration
              : SourceHealthStatus.failed,
          reason: blocked
              ? SourceHealthReason.cloudflare
              : needsConfiguration
              ? SourceHealthReason.configurationRequired
              : SourceHealthReason.invalidResponse,
          httpStatusCode: lastStreamStatus,
        );
        if (_isTerminalStremioFailure(outcome)) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            status: outcome.status,
            reason: outcome.reason,
            httpStatusCode: outcome.httpStatusCode,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      final sampleCandidates =
          <({String url, Map<String, String> headers})>[];
      final remainingAttempts = 2 - transportAttempts;
      for (final raw in rawStreams.whereType<Map>()) {
        final stream = Map<String, dynamic>.from(raw);
        final url = _nonEmptyString(stream['url']);
        if (url == null) continue;
        final parsed = Uri.tryParse(url);
        if (parsed == null ||
            (parsed.scheme != 'https' && parsed.scheme != 'http') ||
            parsed.host.isEmpty ||
            parsed.userInfo.isNotEmpty) {
          continue;
        }
        if (!sampledStreamUrls.add(url)) continue;
        sampleCandidates.add((
          url: url,
          headers: _stremioStreamRequestHeaders(stream),
        ));
        if (sampleCandidates.length >= remainingAttempts) break;
      }
      if (sampleCandidates.isEmpty) {
        const outcome = _MediaProbeOutcome(
          status: SourceHealthStatus.partial,
          reason: SourceHealthReason.streamExtractionFailed,
        );
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      // Phase86: the existing two-transport-candidate ceiling is shared by
      // all direct URLs and metadata entries in this category.
      for (final candidate in sampleCandidates) {
        transportAttempts++;
        final outcome = await _validateMediaStream(
          candidate.url,
          headers: candidate.headers,
        );
        if (outcome.validated) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            streamCount: 1,
            status: SourceHealthStatus.healthy,
            reason: SourceHealthReason.streamsExtracted,
            httpStatusCode: lastStreamStatus,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        if (transportAttempts >= 2) break;
      }
      if (transportAttempts >= 2) break;
    }

    final resultStatus = bestFailure?.status ?? SourceHealthStatus.partial;
    final resultReason =
        bestFailure?.reason ?? SourceHealthReason.streamExtractionFailed;
    return _stremioCategoryResult(
      source,
      watch: categoryWatch,
      category: category,
      resultCount: rawMetas.length,
      streamCount: 0,
      status: resultStatus,
      reason: resultReason,
      httpStatusCode: bestFailure?.httpStatusCode ?? lastStreamStatus,
    );
  }

  bool _isTerminalStremioFailure(_MediaProbeOutcome outcome) =>
      outcome.status == SourceHealthStatus.needsConfiguration ||
      outcome.status == SourceHealthStatus.temporarilyBlocked ||
      outcome.reason == SourceHealthReason.unauthorized ||
      outcome.reason == SourceHealthReason.forbidden ||
      outcome.reason == SourceHealthReason.rateLimited ||
      outcome.reason == SourceHealthReason.cloudflare ||
      outcome.reason == SourceHealthReason.configurationRequired;

  bool _isStremioConfigurationPage(Response<String> response) {
    final finalPath = response.realUri.pathSegments
        .map((segment) => segment.toLowerCase())
        .toList(growable: false);
    final contentType =
        response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
    return finalPath.isNotEmpty &&
        finalPath.last == 'configure' &&
        contentType.contains('text/html');
  }

  Map<String, dynamic>? _decodeStremioObject(Response<String> response) {
    final body = response.data ?? '';
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  String? _stremioResourceName(dynamic resource) {
    if (resource is String) return _nonEmptyString(resource)?.toLowerCase();
    if (resource is! Map ||
        (resource.containsKey('types') && resource['types'] is! List) ||
        (resource.containsKey('idPrefixes') &&
            resource['idPrefixes'] is! List)) {
      return null;
    }
    return _nonEmptyString(resource['name'])?.toLowerCase();
  }

  bool _stremioSupportsResource(
    List<dynamic> resources,
    String resourceName, {
    String? type,
    String? id,
    List<String> rootTypes = const <String>[],
    List<String> rootIdPrefixes = const <String>[],
    bool requireType = false,
  }) {
    for (final resource in resources) {
      if (_stremioResourceName(resource) != resourceName) continue;

      var supportedTypes = rootTypes;
      List<String>? acceptedPrefixes = resource is String
          ? rootIdPrefixes
          : null;
      if (resource is Map) {
        final rawTypes = resource['types'];
        if (resource.containsKey('types')) {
          supportedTypes = _stringList(rawTypes)
              .map((value) => value.toLowerCase())
              .where((value) => value.isNotEmpty)
              .toList(growable: false);
        }
        final rawPrefixes = resource['idPrefixes'];
        if (resource.containsKey('idPrefixes')) {
          acceptedPrefixes = _stringList(rawPrefixes)
              .where((value) => value.isNotEmpty)
              .toList(growable: false);
        }
      }

      if (type != null) {
        if (supportedTypes.isNotEmpty && !supportedTypes.contains(type)) {
          continue;
        }
        if (requireType && supportedTypes.isEmpty) continue;
      }
      if (id != null &&
          acceptedPrefixes != null &&
          acceptedPrefixes.isNotEmpty &&
          !acceptedPrefixes.any((prefix) => id.startsWith(prefix))) {
        continue;
      }
      return true;
    }
    return false;
  }

  String _stremioCategoryName(String type) => switch (type.toLowerCase()) {
    'movie' || 'movies' => 'movies',
    'series' || 'tv' => 'series',
    'anime' => 'anime',
    _ => type.toLowerCase(),
  };

  Uri _stremioResourceUri(Uri manifestUri, List<String> resourceSegments) {
    final baseSegments = manifestUri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (baseSegments.isNotEmpty &&
        baseSegments.last.toLowerCase() == 'manifest.json') {
      baseSegments.removeLast();
    }
    return manifestUri.replace(
      pathSegments: <String>[...baseSegments, ...resourceSegments],
      fragment: '',
    );
  }

  SourceHealthCheckResult _stremioCategoryResult(
    SourceManifest source, {
    required Stopwatch watch,
    required String category,
    required SourceHealthStatus status,
    required SourceHealthReason reason,
    int resultCount = 0,
    int streamCount = 0,
    int? httpStatusCode,
  }) {
    final evidence = SourceHealthCategoryEvidence(
      category: category,
      resultCount: resultCount,
      streamCount: streamCount,
      elapsedMs: watch.elapsed.inMilliseconds,
      status: status,
      reason: reason,
      httpStatusCode: httpStatusCode,
      mediaTransportValidated: status == SourceHealthStatus.healthy && streamCount > 0,
    );
    return _result(
      source,
      status: status,
      reason: reason,
      watch: watch,
      resultCount: resultCount,
      extractedStreamCount: streamCount,
      httpStatusCode: httpStatusCode,
      mediaTransportValidated: status == SourceHealthStatus.healthy && streamCount > 0,
      categoryEvidence: <String, SourceHealthCategoryEvidence>{
        category: evidence,
      },
    );
  }

  Future<SourceHealthCheckResult> _checkVidkingDirect(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    final route = source.engine.endpoint.trim().replaceAll('\\', '/');
    final routeUri = Uri.tryParse(route);
    if (route.isEmpty ||
        routeUri == null ||
        routeUri.hasScheme ||
        routeUri.hasAuthority ||
        route.startsWith('/') ||
        routeUri.pathSegments.any(
          (segment) => segment == '.' || segment == '..',
        )) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
        watch: watch,
      );
    }
    // VidKing resolves streams only after receiving a TMDB media ID and seed.
    // Its seed endpoint can still confirm API reachability without selecting
    // any particular film or series. A 400/422 is expected without mediaId.
    final response = await _safeGet(
      Uri.parse('https://api.speedracelight.com/seed'),
      headers: const <String, String>{
        'Referer': 'https://www.vidking.net/',
        'Origin': 'https://www.vidking.net',
        'Cache-Control': 'no-cache, no-store, must-revalidate',
        'Pragma': 'no-cache',
      },
    );
    final statusCode = response.statusCode ?? 0;
    if (_looksLikeCloudflare(
      response.data,
      response.headers,
      statusCode: statusCode,
    )) {
      return _result(
        source,
        status: SourceHealthStatus.temporarilyBlocked,
        reason: SourceHealthReason.cloudflare,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    if (statusCode >= 200 && statusCode < 300) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    if (statusCode == 400 || statusCode == 422) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.apiRequiresMedia,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    final failure = _classifyResponse(response);
    return _result(
      source,
      status: failure.status,
      reason: failure.reason,
      httpStatusCode: statusCode,
      watch: watch,
    );
  }

  Future<SourceHealthCheckResult> _checkWebEmbed(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    final candidate =
        source.homepage ?? source.engine.movieUrl ?? source.engine.tvUrl ?? '';
    final parsed = Uri.tryParse(candidate);
    if (parsed == null || parsed.host.isEmpty || parsed.userInfo.isNotEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
        watch: watch,
      );
    }
    final uri = Uri(
      scheme: parsed.scheme,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
    );
    return _checkWebsite(source, uri.toString(), watch);
  }

  String _originUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return rawUrl;
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    ).toString();
  }

  Future<SourceHealthCheckResult> _checkWebsite(
    SourceManifest source,
    String rawUrl,
    Stopwatch watch,
  ) async {
    final parsed = Uri.tryParse(rawUrl);
    if (parsed == null ||
        (parsed.scheme != 'https' && parsed.scheme != 'http') ||
        parsed.host.isEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
        watch: watch,
      );
    }
    var response = await _safeHead(parsed);
    var statusCode = response.statusCode ?? 0;
    // Some origins intentionally do not implement HEAD. Fall back to a bounded
    // GET only for those explicit method-not-supported responses.
    if (statusCode == 405 || statusCode == 501) {
      response = await _safeGet(parsed);
      statusCode = response.statusCode ?? 0;
    }
    if (_looksLikeCloudflare(
      response.data,
      response.headers,
      statusCode: statusCode,
    )) {
      return _result(
        source,
        status: SourceHealthStatus.temporarilyBlocked,
        reason: SourceHealthReason.cloudflare,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    if (statusCode >= 200 && statusCode < 400) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    final failure = _classifyResponse(response);
    return _result(
      source,
      status: failure.status,
      reason: failure.reason,
      httpStatusCode: statusCode,
      watch: watch,
    );
  }


  Future<Response<ResponseBody>> _requestWithRetry(
    Uri uri, {
    required String method,
    required Map<String, String> headers,
  }) async {
    final cancelToken = _activeCancelToken;
    final maxRetries = _limits.maxTransientRetries.clamp(0, 1).toInt();
    for (var attempt = 0; ; attempt++) {
      _throwIfProbeCancelled();
      final response = await _requestBudget.withPermit(
        uri.host,
        cancelToken,
        () => _dio.request<ResponseBody>(
          uri.toString(),
          options: Options(
            method: method,
            headers: headers,
            responseType: ResponseType.stream,
            validateStatus: (_) => true,
            followRedirects: false,
            maxRedirects: 0,
            receiveTimeout: const Duration(seconds: 12),
          ),
          cancelToken: cancelToken,
        ),
      );
      final statusCode = response.statusCode ?? 0;
      final shouldRetry =
          const <int>{429, 502, 503, 504}.contains(statusCode) &&
          attempt < maxRetries &&
          !_looksLikeCloudflare(
            null,
            response.headers,
            statusCode: statusCode,
          );
      if (!shouldRetry) return response;

      final delay = _transientRetryDelay(
        response.headers.value('retry-after'),
      );
      if (delay == null) return response;
      await _cancelResponseBody(response.data);
      await _waitForRetry(delay, cancelToken);
    }
  }

  Duration? _transientRetryDelay(String? rawRetryAfter) {
    final raw = rawRetryAfter?.trim();
    Duration delay;
    if (raw == null || raw.isEmpty) {
      delay = _limits.fallbackRetryDelay;
    } else {
      final seconds = int.tryParse(raw);
      if (seconds != null) {
        if (seconds < 0) return _limits.fallbackRetryDelay;
        delay = Duration(seconds: seconds);
      } else {
        try {
          delay = HttpDate.parse(raw).difference(DateTime.now());
        } on FormatException {
          delay = _limits.fallbackRetryDelay;
        }
      }
    }
    if (delay.isNegative) delay = Duration.zero;
    if (delay > _limits.maxRetryAfterDelay) return null;
    return delay;
  }

  Future<void> _waitForRetry(
    Duration delay,
    CancelToken? cancelToken,
  ) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const _SourceHealthProbeCancelled();
    }
    final timer = Future<void>.delayed(delay);
    if (cancelToken == null) {
      await timer;
      return;
    }
    await Future.any<void>(<Future<void>>[
      timer,
      cancelToken.whenCancel.then<void>(
        (_) => throw const _SourceHealthProbeCancelled(),
      ),
    ]);
    _throwIfProbeCancelled();
  }

  Future<Response<String>> _safeGet(
    Uri initialUri, {
    Map<String, String> headers = const <String, String>{},
  }) => _safeRequest(initialUri, method: 'GET', headers: headers);

  Future<Response<String>> _safeHead(Uri initialUri) =>
      _safeRequest(initialUri, method: 'HEAD');

  Future<Response<String>> _safeRequest(
    Uri initialUri, {
    required String method,
    Map<String, String> headers = const <String, String>{},
  }) async {
    var currentUri = await _hostPolicy.validate(initialUri.toString());
    var requestHeaders = headers;
    for (var redirect = 0; ; redirect++) {
      // Stream every response and enforce the limit while reading it. Dio 5.x
      // does not expose BaseOptions.maxContentLength; a streamed cap prevents
      // a misconfigured provider from allocating an unbounded response body.
      final streamedResponse = await _requestWithRetry(
        currentUri,
        method: method,
        headers: requestHeaders,
      );
      final statusCode = streamedResponse.statusCode ?? 0;
      final location = streamedResponse.headers.value('location');
      if (statusCode >= 300 && statusCode < 400 && location != null) {
        // Redirect bodies are not needed. Cancel the stream before following
        // the next, separately validated URL.
        await _cancelResponseBody(streamedResponse.data);
        if (redirect >= _hostPolicy.maxRedirects) {
          throw const FormatException('Provider exceeded the redirect limit.');
        }
        final nextUri = await _hostPolicy.validate(
          currentUri.resolve(location).toString(),
        );
        if (currentUri.scheme == 'https' && nextUri.scheme != 'https') {
          throw const FormatException('Provider attempted an HTTPS downgrade.');
        }
        if (!_sameHttpOrigin(currentUri, nextUri)) {
          requestHeaders = _rangeOnlyHeaders(requestHeaders);
        }
        currentUri = nextUri;
        continue;
      }

      final isRangeRequest = requestHeaders.keys.any(
        (key) => key.toLowerCase() == 'range',
      );
      if (isRangeRequest && statusCode==200) {
        final prefix=<int>[];
        final body=streamedResponse.data;
        if (body!=null) {
          final iterator=StreamIterator<Uint8List>(body.stream.timeout(const Duration(seconds:12)));
          try {
            while(prefix.length<4096 && await iterator.moveNext()) {
              prefix.addAll(iterator.current.take(4096-prefix.length));
            }
          } finally { await iterator.cancel(); }
        }
        return Response<String>(
          data:utf8.decode(prefix,allowMalformed:true),headers:streamedResponse.headers,
          requestOptions:streamedResponse.requestOptions,statusCode:streamedResponse.statusCode,
          statusMessage:streamedResponse.statusMessage,
        );
      }
      final declaredLength = int.tryParse(
        streamedResponse.headers.value('content-length') ?? '',
      );
      if (declaredLength != null && declaredLength > _maxProbeResponseBytes) {
        await _cancelResponseBody(streamedResponse.data);
        throw const FormatException(
          'maxContentLength exceeded (512 KiB health-check response limit).',
        );
      }

      final responseBytes = <int>[];
      final responseBody = streamedResponse.data;
      if (responseBody != null) {
        await for (final chunk in responseBody.stream.timeout(
          const Duration(seconds: 12),
        )) {
          if (responseBytes.length + chunk.length > _maxProbeResponseBytes) {
            throw const FormatException(
              'maxContentLength exceeded (512 KiB health-check response limit).',
            );
          }
          responseBytes.addAll(chunk);
        }
      }

      return Response<String>(
        data: utf8.decode(responseBytes, allowMalformed: true),
        headers: streamedResponse.headers,
        requestOptions: streamedResponse.requestOptions,
        statusCode: streamedResponse.statusCode,
        statusMessage: streamedResponse.statusMessage,
      );
    }
  }

  Future<void> _cancelResponseBody(ResponseBody? body) async {
    if (body == null) return;
    await body.stream.listen(null).cancel();
  }

  Uri _stremioManifestUri(String endpoint) {
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Stremio manifest endpoint is invalid.');
    }
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isNotEmpty && segments.last.toLowerCase() == 'manifest.json') {
      segments.removeLast();
    }
    return uri.replace(
      pathSegments: <String>[...segments, 'manifest.json'],
      fragment: '',
    );
  }

  Future<List<SourceHealthCheckResult>> checkMihonSources({
    List<MihonSourceInfo>? sources,
    void Function(int completed, int total)? onProgress,
    void Function(MihonSourceInfo source, SourceHealthCheckResult result)?
    onResult,
  }) async {
    final installedSources = sources ?? await _mihonRuntime.listSources();
    if (installedSources.isEmpty) return const <SourceHealthCheckResult>[];
    final results = List<SourceHealthCheckResult?>.filled(
      installedSources.length,
      null,
    );
    var next = 0;
    var completed = 0;
    final workerCount = math.min(3, installedSources.length).toInt();

    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= installedSources.length) return;
        final source = installedSources[index];
        final result = await checkMihonSource(source);
        results[index] = result;
        onResult?.call(source, result);
        completed++;
        onProgress?.call(completed, installedSources.length);
      }
    }

    await Future.wait(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );
    return results.whereType<SourceHealthCheckResult>().toList(growable: false);
  }

  Future<SourceHealthCheckResult> checkMihonSource(
    MihonSourceInfo source,
  ) async {
    final watch = Stopwatch()..start();
    try {
      final matches = await _mihonRuntime
          .search(source.id, 'M', page: 1)
          .timeout(const Duration(seconds: 20));
      watch.stop();
      return SourceHealthCheckResult(
        id: source.id.toString(),
        name: source.name,
        engineLabel: 'Mihon · ${source.lang}',
        status: SourceHealthStatus.reachable,
        reason: matches.isEmpty
            ? SourceHealthReason.emptySearchResults
            : SourceHealthReason.searchResponded,
        elapsed: watch.elapsed,
        resultCount: matches.length,
        mihonSource: source,
      );
    } catch (error) {
      watch.stop();
      final failure = _classifyError(error);
      return SourceHealthCheckResult(
        id: source.id.toString(),
        name: source.name,
        engineLabel: 'Mihon · ${source.lang}',
        status: failure.status,
        reason: failure.reason,
        elapsed: watch.elapsed,
        httpStatusCode: failure.httpStatusCode,
        mihonSource: source,
      );
    }
  }

  SourceHealthCheckResult _result(
    SourceManifest source, {
    required SourceHealthStatus status,
    required SourceHealthReason reason,
    required Stopwatch watch,
    int? resultCount,
    int? httpStatusCode,
    bool mediaTransportValidated = false,
    int extractedStreamCount = 0,
    List<String> qualityLabels = const <String>[],
    List<String> containerLabels = const <String>[],
    List<String> audioKinds = const <String>[],
    int subtitleTrackCount = 0,
    Map<String, SourceHealthCategoryEvidence> categoryEvidence =
        const <String, SourceHealthCategoryEvidence>{},
  }) {
    watch.stop();
    return SourceHealthCheckResult(
      id: source.stableKey,
      name: source.name,
      engineLabel: source.engine.rawType,
      status: status,
      reason: reason,
      elapsed: watch.elapsed,
      resultCount: resultCount,
      httpStatusCode: httpStatusCode,
      mediaTransportValidated: mediaTransportValidated,
      extractedStreamCount: extractedStreamCount,
      qualityLabels: qualityLabels,
      containerLabels: containerLabels,
      audioKinds: audioKinds,
      subtitleTrackCount: subtitleTrackCount,
      categoryEvidence: categoryEvidence,
      videoSource: source,
    );
  }

  _HealthFailure _classifyResponse(Response<String> response) {
    final statusCode = response.statusCode ?? 0;
    if (_looksLikeCloudflare(
      response.data,
      response.headers,
      statusCode: statusCode,
    )) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.cloudflare,
      );
    }
    return _classifyHttpStatus(statusCode);
  }

  bool _looksLikeCloudflare(
    Object? body,
    Headers? headers, {
    required int statusCode,
  }) {
    final text = body is String
        ? body.toLowerCase()
        : body?.toString().toLowerCase() ?? '';
    final server = headers?.value('server')?.toLowerCase() ?? '';
    final mitigation = headers?.value('cf-mitigated')?.toLowerCase() ?? '';
    if (mitigation.contains('challenge')) return true;
    if ((statusCode == 403 || statusCode == 429 || statusCode == 503) &&
        (server.contains('cloudflare') || headers?.value('cf-ray') != null)) {
      return true;
    }
    return text.contains('cf-browser-verification') ||
        text.contains('cf-challenge') ||
        text.contains('cloudflare ray id') ||
        text.contains('checking your browser') ||
        text.contains('attention required! | cloudflare') ||
        text.contains('cf_chl_') ||
        text.contains('just a moment...');
  }

  _HealthFailure _classifyError(Object error) {
    if (error is PlatformException) {
      if (error.code.toUpperCase() == 'CLOUDFLARE') {
        return const _HealthFailure(
          SourceHealthStatus.temporarilyBlocked,
          SourceHealthReason.cloudflare,
        );
      }
      if (error.code.toUpperCase() == 'NO_SOURCE') {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.sourceMissing,
        );
      }
    }

    if (error is DioException) {
      if (_looksLikeCloudflare(
        error.response?.data,
        error.response?.headers,
        statusCode: error.response?.statusCode ?? 0,
      )) {
        return const _HealthFailure(
          SourceHealthStatus.temporarilyBlocked,
          SourceHealthReason.cloudflare,
        );
      }
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return const _HealthFailure(
            SourceHealthStatus.failed,
            SourceHealthReason.timeout,
          );
        case DioExceptionType.badCertificate:
          return const _HealthFailure(
            SourceHealthStatus.failed,
            SourceHealthReason.tlsFailure,
          );
        case DioExceptionType.connectionError:
          return _networkFailure(error.message ?? '');
        case DioExceptionType.unknown:
          if (error.error is SocketException) {
            return _networkFailure(error.toString());
          }
          return _messageFailure(error.toString());
        case DioExceptionType.badResponse:
          final status = error.response?.statusCode ?? 0;
          return _classifyHttpStatus(status);
        case DioExceptionType.cancel:
          return const _HealthFailure(
            SourceHealthStatus.failed,
            SourceHealthReason.unknown,
          );
      }
    }
    if (error is SocketException) return _networkFailure(error.message);
    if (error is TimeoutException) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.timeout,
      );
    }
    if (error is FormatException) {
      final message = error.message.toLowerCase();
      if (message.contains('maxcontentlength') ||
          message.contains('maximum content length') ||
          message.contains('content-length exceeded')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.invalidResponse,
        );
      }
      if (message.contains('timeout') || message.contains('timed out')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.timeout,
        );
      }
      if (message.contains('dns')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.dnsFailure,
        );
      }
      if (message.contains('url') ||
          message.contains('endpoint') ||
          message.contains('private') ||
          message.contains('reserved network') ||
          message.contains('redirect') ||
          message.contains('https downgrade') ||
          message.contains('host must') ||
          message.contains('scheme')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.invalidEndpoint,
        );
      }
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.invalidResponse,
      );
    }
    return _messageFailure(error.toString());
  }

  _HealthFailure _messageFailure(String raw) {
    final message = raw.toLowerCase();
    if (message.contains('unknownhostexception') ||
        message.contains('failed host lookup') ||
        message.contains('name or service not known') ||
        message.contains('no address associated with hostname')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.dnsFailure,
      );
    }
    if (message.contains('sockettimeoutexception') ||
        message.contains('timed out') ||
        message.contains('timeout')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.timeout,
      );
    }
    if (message.contains('sslhandshakeexception') ||
        message.contains('certificate') ||
        message.contains('certpath') ||
        message.contains('trust anchor') ||
        message.contains('certificate verify failed') ||
        message.contains('handshake exception')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.tlsFailure,
      );
    }
    if (message.contains('http error 401') || message.contains('401')) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.unauthorized,
        httpStatusCode: 401,
      );
    }
    if (message.contains('http error 403') || message.contains('403')) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.forbidden,
        httpStatusCode: 403,
      );
    }
    if (message.contains('http error 404') || message.contains('404')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.pathNotFound,
        httpStatusCode: 404,
      );
    }
    if (message.contains('http error 429') || message.contains('429')) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.rateLimited,
        httpStatusCode: 429,
      );
    }
    if (message.contains('http error 5') ||
        message.contains('internal server error') ||
        message.contains('bad gateway') ||
        message.contains('service unavailable')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.serverError,
      );
    }
    if (message.contains('maxcontentlength') ||
        message.contains('maximum content length') ||
        message.contains('content-length exceeded')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.invalidResponse,
      );
    }
    if (message.contains('cloudflare')) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.cloudflare,
      );
    }
    if (message.contains('configure required') ||
        message.contains('requires setup') ||
        message.contains('configuration required')) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.configurationRequired,
      );
    }
    if (message.contains('no_source') ||
        (message.contains('source ') && message.contains(' not found'))) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.sourceMissing,
      );
    }
    if (message.contains('unsupportedoperationexception') ||
        message.contains('nosuchmethoderror') ||
        message.contains('abstractmethoderror') ||
        message.contains('noclassdeffounderror') ||
        message.contains('classnotfoundexception')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.extensionFailure,
      );
    }
    if (message.contains('connectexception') ||
        message.contains('connection refused') ||
        message.contains('no route to host') ||
        message.contains('network is unreachable') ||
        message.contains('failed to connect')) {
      return _networkFailure(message);
    }
    return const _HealthFailure(
      SourceHealthStatus.failed,
      SourceHealthReason.unknown,
    );
  }

  _HealthFailure _networkFailure(String message) {
    final lower = message.toLowerCase();
    if (lower.contains('failed host lookup') ||
        lower.contains('name or service not known') ||
        lower.contains('no address associated with hostname') ||
        lower.contains('unknownhost')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.dnsFailure,
      );
    }
    return const _HealthFailure(
      SourceHealthStatus.failed,
      SourceHealthReason.networkUnavailable,
    );
  }

  _HealthFailure _classifyHttpStatus(int statusCode) {
    if (statusCode == 401) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.unauthorized,
        httpStatusCode: 401,
      );
    }
    if (statusCode == 403) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.forbidden,
        httpStatusCode: 403,
      );
    }
    if (statusCode == 429) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.rateLimited,
        httpStatusCode: 429,
      );
    }
    if (statusCode == 404 || statusCode == 410) {
      return _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.pathNotFound,
        httpStatusCode: statusCode,
      );
    }
    if (statusCode >= 500) {
      return _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.serverError,
        httpStatusCode: statusCode,
      );
    }
    return _HealthFailure(
      SourceHealthStatus.failed,
      SourceHealthReason.invalidResponse,
      httpStatusCode: statusCode > 0 ? statusCode : null,
    );
  }
}

class _HealthFailure {
  const _HealthFailure(this.status, this.reason, {this.httpStatusCode});

  final SourceHealthStatus status;
  final SourceHealthReason reason;
  final int? httpStatusCode;
}


class _MediaValidationSummary {
  const _MediaValidationSummary({this.validatedStreams=const <UnifiedStreamOption>[],this.failure});
  final List<UnifiedStreamOption> validatedStreams;
  final _MediaProbeOutcome? failure;
}
class _MediaProbeOutcome {
  const _MediaProbeOutcome({
    this.status = SourceHealthStatus.partial,
    this.reason = SourceHealthReason.streamExtractionFailed,
    this.httpStatusCode,
  }) : validated = false;

  const _MediaProbeOutcome.validated()
      : validated = true,
        status = SourceHealthStatus.healthy,
        reason = SourceHealthReason.streamsExtracted,
        httpStatusCode = null;
  final bool validated;
  final SourceHealthStatus status;
  final SourceHealthReason reason;
  final int? httpStatusCode;
}

class _SourceHealthProbeCancelled implements Exception {
  const _SourceHealthProbeCancelled();
}

class _ProbePermitWaiter {
  final Completer<void> completer = Completer<void>();
  bool granted = false;
}

class _ProbeSemaphore {
  _ProbeSemaphore(int limit) : _limit = limit < 1 ? 1 : limit;

  final int _limit;
  int _active = 0;
  final List<_ProbePermitWaiter> _waiters = <_ProbePermitWaiter>[];

  bool get isIdle => _active == 0 && _waiters.isEmpty;

  Future<void> acquire(CancelToken? cancelToken) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const _SourceHealthProbeCancelled();
    }
    if (_active < _limit) {
      _active++;
      return;
    }

    final waiter = _ProbePermitWaiter();
    _waiters.add(waiter);
    try {
      if (cancelToken == null) {
        await waiter.completer.future;
      } else {
        await Future.any<void>(<Future<void>>[
          waiter.completer.future,
          cancelToken.whenCancel.then<void>(
            (_) => throw const _SourceHealthProbeCancelled(),
          ),
        ]);
      }
      if (cancelToken?.isCancelled ?? false) {
        throw const _SourceHealthProbeCancelled();
      }
    } catch (_) {
      if (waiter.granted) {
        release();
      } else {
        _waiters.remove(waiter);
      }
      rethrow;
    }
  }

  void release() {
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeAt(0);
      if (waiter.completer.isCompleted) continue;
      waiter.granted = true;
      waiter.completer.complete();
      return;
    }
    _active = (_active - 1).clamp(0, _limit).toInt();
  }
}

class _HostProbeBudgetEntry {
  _HostProbeBudgetEntry(int limit) : semaphore = _ProbeSemaphore(limit);

  final _ProbeSemaphore semaphore;
  int users = 0;
}

class _SourceHealthRequestBudget {
  _SourceHealthRequestBudget({
    required int globalLimit,
    required int perHostLimit,
  }) : _global = _ProbeSemaphore(globalLimit),
       _perHostLimit = perHostLimit;

  final _ProbeSemaphore _global;
  final int _perHostLimit;
  final Map<String, _HostProbeBudgetEntry> _hosts =
      <String, _HostProbeBudgetEntry>{};

  Future<T> withPermit<T>(
    String host,
    CancelToken? cancelToken,
    Future<T> Function() operation,
  ) async {
    final key = host.toLowerCase();
    final entry = _hosts.putIfAbsent(
      key,
      () => _HostProbeBudgetEntry(_perHostLimit),
    );
    entry.users++;
    var globalAcquired = false;
    var hostAcquired = false;
    try {
      await _global.acquire(cancelToken);
      globalAcquired = true;
      await entry.semaphore.acquire(cancelToken);
      hostAcquired = true;
      return await operation();
    } finally {
      if (hostAcquired) entry.semaphore.release();
      if (globalAcquired) _global.release();
      entry.users--;
      if (entry.users == 0 && entry.semaphore.isIdle) {
        _hosts.remove(key);
      }
    }
  }
}

).firstMatch(range);
    final start = int.tryParse(match?.group(1) ?? '');
    final end = int.tryParse(match?.group(2) ?? '');
    if (start == null || end == null || end < start || end - start > 4095) {
      return const _MediaProbeOutcome();
    }
    final requestHeaders = <String, String>{...headers, 'Range': range};
    final response = await _safeGet(uri, headers: requestHeaders);
    final failure = _mediaHttpFailure(response);
    if (failure != null) return failure;
    if (response.statusCode != 206) return const _MediaProbeOutcome();
    final content = RegExp(
      r'^bytes\s+(\d+)-(\d+)/(\d+|\*)
    var failure = _mediaHttpFailure(response);
    if (failure != null) return failure;
    var lines = (response.data ?? '').replaceAll('\r','').split('\n').map((v)=>v.trim()).toList();
    if (!lines.contains('#EXTM3U')) return const _MediaProbeOutcome();
    var playlistUri = response.realUri;
    final variant = _firstHlsVariant(lines);
    if (variant != null) {
      final variantUri = playlistUri.resolve(variant);
      if (playlistUri.scheme == 'https' && variantUri.scheme != 'https') {
        return const _MediaProbeOutcome(
          status: SourceHealthStatus.failed,
          reason: SourceHealthReason.invalidEndpoint,
        );
      }
      response = await _safeGet(variantUri);
      failure = _mediaHttpFailure(response);
      if (failure != null) return failure;
      lines = (response.data ?? '').replaceAll('\r','').split('\n').map((v)=>v.trim()).toList();
      if (!lines.contains('#EXTM3U') || _firstHlsVariant(lines) != null) return const _MediaProbeOutcome();
      playlistUri = response.realUri;
    }
    final segment = _firstHlsSegment(lines);
    if (segment == null) return const _MediaProbeOutcome();
    final segmentUri = playlistUri.resolve(segment);
    if (playlistUri.scheme == 'https' && segmentUri.scheme != 'https') {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    return _validateRange(segmentUri);
  }

  String? _firstHlsVariant(List<String> lines) {
    for (var i=0;i<lines.length;i++) {
      if (!lines[i].toUpperCase().startsWith('#EXT-X-STREAM-INF:')) continue;
      for (var j=i+1;j<lines.length;j++) {
        final value=lines[j].trim();
        if (value.isNotEmpty && !value.startsWith('#')) return value;
      }
      return null;
    }
    return null;
  }

  String? _firstHlsSegment(List<String> lines) {
    for (var i=0;i<lines.length;i++) {
      if (!lines[i].toUpperCase().startsWith('#EXTINF:')) continue;
      for (var j=i+1;j<lines.length;j++) {
        final value=lines[j].trim();
        if (value.isNotEmpty && !value.startsWith('#')) return value;
      }
    }
    for (final line in lines) {
      if (line.toUpperCase().startsWith('#EXT-X-PART:')) {
        final match=RegExp(r'(?:^|,)URI="([^"]+)"').firstMatch(line);
        if (match!=null) return match.group(1);
      }
    }
    return null;
  }

  Future<_MediaProbeOutcome> _validateDash(Uri uri) async {
    final response = await _safeGet(uri);
    final failure = _mediaHttpFailure(response);
    if (failure != null) return failure;
    late final XmlDocument xml;
    try { xml=XmlDocument.parse(response.data ?? ''); } catch (_) { return const _MediaProbeOutcome(); }
    final root=xml.rootElement;
    if (root.name.local!='MPD') return const _MediaProbeOutcome();
    final period=_xmlChild(root,'Period');
    final adaptation=_xmlChild(period,'AdaptationSet');
    final representation=_xmlChild(adaptation,'Representation');
    if (period==null) return const _MediaProbeOutcome();
    var base=response.realUri;
    for (final node in <XmlElement?>[root,period,adaptation,representation]) {
      final text=_xmlChild(node,'BaseURL')?.innerText.trim();
      if (text!=null && text.isNotEmpty) base=base.resolve(text);
    }
    if (response.realUri.scheme == 'https' && base.scheme != 'https') {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    String? initialization;
    String? byteRange;
    final template=_xmlChild(representation,'SegmentTemplate') ??
      _xmlChild(adaptation,'SegmentTemplate') ?? _xmlChild(period,'SegmentTemplate');
    if (template!=null) {
      initialization=template.getAttribute('initialization');
      if (initialization!=null) {
        final id=representation?.getAttribute('id');
        final bandwidth=representation?.getAttribute('bandwidth');
        if (id!=null) initialization=initialization.replaceAll(r'$RepresentationID$',id);
        if (bandwidth!=null) initialization=initialization.replaceAll(r'$Bandwidth$',bandwidth);
      }
    }
    final list=_xmlChild(representation,'SegmentList') ?? _xmlChild(adaptation,'SegmentList') ?? _xmlChild(period,'SegmentList');
    if (initialization==null && list!=null) {
      final init=_xmlChild(list,'Initialization');
      initialization=init?.getAttribute('sourceURL');
      byteRange=init?.getAttribute('range');
      initialization ??= _xmlChild(list,'SegmentURL')?.getAttribute('media');
    }
    final segmentBase=_xmlChild(representation,'SegmentBase') ?? _xmlChild(adaptation,'SegmentBase') ?? _xmlChild(period,'SegmentBase');
    if (initialization==null && segmentBase!=null) {
      final init=_xmlChild(segmentBase,'Initialization');
      initialization=init?.getAttribute('sourceURL');
      byteRange ??=init?.getAttribute('range');
    }
    if (initialization!=null && initialization.contains(r'$')) return const _MediaProbeOutcome();
    if (initialization==null) {
      if (byteRange==null || !RegExp(r'^\d+-\d+$').hasMatch(byteRange)) return const _MediaProbeOutcome();
      return _validateRange(base,range:'bytes=$byteRange');
    }
    if (byteRange!=null && !RegExp(r'^\d+-\d+$').hasMatch(byteRange)) return const _MediaProbeOutcome();
    final initializationUri=base.resolve(initialization);
    if (response.realUri.scheme == 'https' && initializationUri.scheme != 'https') {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    return _validateRange(initializationUri,range:byteRange==null?'bytes=0-0':'bytes=$byteRange');
  }

  XmlElement? _xmlChild(XmlElement? parent,String name) {
    if (parent==null) return null;
    for (final child in parent.children.whereType<XmlElement>()) {
      if (child.name.local==name) return child;
    }
    return null;
  }

  Future<SourceHealthCheckResult> _checkStremio(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    if (source.engine.config['configurationRequired'] == true ||
        source.engine.config['needsConfiguration'] == true) {
      return _result(
        source,
        status: SourceHealthStatus.needsConfiguration,
        reason: SourceHealthReason.configurationRequired,
        watch: watch,
      );
    }

    final manifestUri = _stremioManifestUri(source.engine.endpoint);
    final manifestResponse = await _safeGet(manifestUri);
    final manifestStatus = manifestResponse.statusCode ?? 0;
    if (manifestStatus < 200 || manifestStatus >= 300) {
      final failure = _classifyResponse(manifestResponse);
      return _result(
        source,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final manifest = _decodeStremioObject(manifestResponse);
    if (manifest == null) {
      final blocked = _looksLikeCloudflare(
        manifestResponse.data,
        manifestResponse.headers,
        statusCode: manifestStatus,
      );
      final needsConfiguration =
          _isStremioConfigurationPage(manifestResponse);
      return _result(
        source,
        status: blocked
            ? SourceHealthStatus.temporarilyBlocked
            : needsConfiguration
            ? SourceHealthStatus.needsConfiguration
            : SourceHealthStatus.failed,
        reason: blocked
            ? SourceHealthReason.cloudflare
            : needsConfiguration
            ? SourceHealthReason.configurationRequired
            : SourceHealthReason.invalidResponse,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final rawResources = manifest['resources'];
    if (_nonEmptyString(manifest['id']) == null ||
        rawResources is! List ||
        rawResources.isEmpty ||
        rawResources.length > 64 ||
        rawResources.every((resource) => _stremioResourceName(resource) == null) ||
        (manifest.containsKey('types') && manifest['types'] is! List) ||
        (manifest.containsKey('idPrefixes') &&
            manifest['idPrefixes'] is! List) ||
        (manifest.containsKey('catalogs') && manifest['catalogs'] is! List) ||
        (manifest.containsKey('behaviorHints') &&
            manifest['behaviorHints'] is! Map)) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidResponse,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final behaviorHints = manifest['behaviorHints'];
    if (behaviorHints is Map &&
        behaviorHints['configurationRequired'] == true) {
      return _result(
        source,
        status: SourceHealthStatus.needsConfiguration,
        reason: SourceHealthReason.configurationRequired,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final rootTypes = _stringList(manifest['types'])
        .map((value) => value.toLowerCase())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
    final rootIdPrefixes = _stringList(manifest['idPrefixes'])
        .where((value) => value.isNotEmpty)
        .toList(growable: false);

    if (!_stremioSupportsResource(
      rawResources,
      'catalog',
      rootTypes: rootTypes,
      rootIdPrefixes: rootIdPrefixes,
    )) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final rawCatalogs = manifest['catalogs'];
    if (rawCatalogs is! List || rawCatalogs.isEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    // Retain at most two optional-extra-free, resource-compatible
    // catalogues per category: a default and one bounded alternate.
    final catalogsByCategory = <String, List<Map<String, dynamic>>>{};
    for (final rawCatalog in rawCatalogs.whereType<Map>()) {
      final candidate = Map<String, dynamic>.from(rawCatalog);
      final catalogId = _nonEmptyString(candidate['id']);
      final catalogType = _nonEmptyString(candidate['type'])?.toLowerCase();
      if (catalogId == null ||
          catalogType == null ||
          !_stremioSupportsResource(
            rawResources,
            'catalog',
            type: catalogType,
            rootTypes: rootTypes,
            rootIdPrefixes: rootIdPrefixes,
          )) {
        continue;
      }
      final extra = candidate['extra'];
      final requiresExtra = extra is List && extra.any(
        (item) => item is Map && item['isRequired'] == true,
      );
      if (requiresExtra) continue;

      final category = _stremioCategoryName(catalogType);
      final candidates = catalogsByCategory.putIfAbsent(
        category,
        () => <Map<String, dynamic>>[],
      );
      if (candidates.length < 2) candidates.add(candidate);
    }

    if (catalogsByCategory.isEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    // Prefer RAVEN23's core VOD lanes irrespective of upstream manifest
    // ordering. Fill any remaining slot from other distinct types in their
    // original declaration order; never exceed the three-category budget.
    const preferredCategoryOrder = <String>['movies', 'series', 'anime'];
    final orderedCategoryNames = <String>[
      ...preferredCategoryOrder.where(catalogsByCategory.containsKey),
      ...catalogsByCategory.keys.where(
        (category) => !preferredCategoryOrder.contains(category),
      ),
    ].take(3);

    final categoryResults = <SourceHealthCheckResult>[];
    for (final categoryName in orderedCategoryNames) {
      final categoryWatch = Stopwatch()..start();
      final result = await _checkStremioCategoryWithFallback(
        source,
        manifestUri: manifestUri,
        rawResources: rawResources,
        rootTypes: rootTypes,
        rootIdPrefixes: rootIdPrefixes,
        catalogs: catalogsByCategory[categoryName]!,
        categoryWatch: categoryWatch,
      );
      categoryResults.add(result);

      // Authentication/configuration and anti-bot blocks generally apply to
      // the whole add-on. Preserve the category evidence and stop there rather
      // than repeating requests against the same blocked service.
      if (result.status == SourceHealthStatus.needsConfiguration ||
          result.status == SourceHealthStatus.temporarilyBlocked ||
          result.reason == SourceHealthReason.unauthorized ||
          result.reason == SourceHealthReason.forbidden ||
          result.reason == SourceHealthReason.rateLimited ||
          result.reason == SourceHealthReason.cloudflare ||
          result.reason == SourceHealthReason.configurationRequired) {
        break;
      }
    }

    final categoryEvidence = <String, SourceHealthCategoryEvidence>{};
    for (final result in categoryResults) {
      categoryEvidence.addAll(result.categoryEvidence);
    }

    final firstResult = categoryResults.first;
    final sameOutcome = categoryResults.every(
      (result) =>
          result.status == firstResult.status &&
          result.reason == firstResult.reason,
    );
    final allHealthy = categoryResults.every(
      (result) => result.status == SourceHealthStatus.healthy,
    );
    final allReachable = categoryResults.every(
      (result) => result.status == SourceHealthStatus.reachable,
    );

    final aggregateStatus = allHealthy
        ? SourceHealthStatus.healthy
        : allReachable
        ? SourceHealthStatus.reachable
        : sameOutcome
        ? firstResult.status
        : SourceHealthStatus.partial;
    final aggregateReason = allHealthy
        ? SourceHealthReason.streamsExtracted
        : allReachable
        ? categoryResults.every(
                (result) =>
                    result.reason == SourceHealthReason.emptySearchResults,
              )
              ? SourceHealthReason.emptySearchResults
              : SourceHealthReason.endpointResponded
        : sameOutcome
        ? firstResult.reason
        : SourceHealthReason.partialCategoryFailure;

    final firstHttpFailure = categoryResults
        .map((result) => result.httpStatusCode)
        .firstWhere((value) => value != null, orElse: () => null);
    final totalResults = categoryResults.fold<int>(
      0,
      (total, result) => total + (result.resultCount ?? 0),
    );
    final totalStreams = categoryResults.fold<int>(
      0,
      (total, result) => total + result.extractedStreamCount,
    );

    return _result(
      source,
      status: aggregateStatus,
      reason: aggregateReason,
      resultCount: totalResults,
      extractedStreamCount: totalStreams,
      mediaTransportValidated: totalStreams > 0,
      httpStatusCode: firstHttpFailure,
      categoryEvidence: categoryEvidence,
      watch: watch,
    );
  }

  bool _isTerminalStremioResult(SourceHealthCheckResult result) =>
      result.status == SourceHealthStatus.needsConfiguration ||
      result.status == SourceHealthStatus.temporarilyBlocked ||
      result.reason == SourceHealthReason.unauthorized ||
      result.reason == SourceHealthReason.forbidden ||
      result.reason == SourceHealthReason.rateLimited ||
      result.reason == SourceHealthReason.cloudflare ||
      result.reason == SourceHealthReason.configurationRequired;

  bool _shouldTryAlternateStremioCatalog(SourceHealthCheckResult result) =>
      (result.status == SourceHealthStatus.reachable &&
          (result.reason == SourceHealthReason.emptySearchResults ||
              result.reason == SourceHealthReason.endpointResponded)) ||
      (result.status == SourceHealthStatus.failed &&
          result.reason == SourceHealthReason.pathNotFound);

  Future<SourceHealthCheckResult> _checkStremioCategoryWithFallback(
    SourceManifest source, {
    required Uri manifestUri,
    required List<dynamic> rawResources,
    required List<String> rootTypes,
    required List<String> rootIdPrefixes,
    required List<Map<String, dynamic>> catalogs,
    required Stopwatch categoryWatch,
  }) async {
    SourceHealthCheckResult? lastResult;
    final candidateCount = math.min(2, catalogs.length).toInt();
    for (var index = 0; index < candidateCount; index++) {
      // _checkStremioCatalog stops the category watch when it builds each
      // result. Resume it only when testing the one allowed alternate.
      if (index > 0) categoryWatch.start();
      final result = await _checkStremioCatalog(
        source,
        manifestUri: manifestUri,
        rawResources: rawResources,
        rootTypes: rootTypes,
        rootIdPrefixes: rootIdPrefixes,
        catalog: catalogs[index],
        categoryWatch: categoryWatch,
      );
      lastResult = result;
      if (index + 1 >= candidateCount ||
          _isTerminalStremioResult(result) ||
          !_shouldTryAlternateStremioCatalog(result)) {
        return result;
      }
    }
    return lastResult!;
  }

  Future<SourceHealthCheckResult> _checkStremioCatalog(
    SourceManifest source, {
    required Uri manifestUri,
    required List<dynamic> rawResources,
    required List<String> rootTypes,
    required List<String> rootIdPrefixes,
    required Map<String, dynamic> catalog,
    required Stopwatch categoryWatch,
  }) async {
    final catalogId = _nonEmptyString(catalog['id']);
    final catalogType = _nonEmptyString(catalog['type'])?.toLowerCase();
    if (catalogId == null || catalogType == null) {
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: 'unknown',
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidResponse,
      );
    }
    final category = _stremioCategoryName(catalogType);
    final catalogUri = _stremioResourceUri(
      manifestUri,
      <String>['catalog', catalogType, catalogId + '.json'],
    );

    late final Response<String> catalogResponse;
    try {
      catalogResponse = await _safeGet(catalogUri);
    } catch (error) {
      final failure = _classifyError(error);
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: failure.httpStatusCode,
      );
    }

    final catalogStatus = catalogResponse.statusCode ?? 0;
    if (catalogStatus < 200 || catalogStatus >= 300) {
      final failure = _classifyResponse(catalogResponse);
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: catalogStatus,
      );
    }

    final catalogPayload = _decodeStremioObject(catalogResponse);
    final rawMetas = catalogPayload?['metas'];
    if (rawMetas is! List) {
      final blocked = _looksLikeCloudflare(
        catalogResponse.data,
        catalogResponse.headers,
        statusCode: catalogStatus,
      );
      final needsConfiguration =
          _isStremioConfigurationPage(catalogResponse);
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: blocked
            ? SourceHealthStatus.temporarilyBlocked
            : needsConfiguration
            ? SourceHealthStatus.needsConfiguration
            : SourceHealthStatus.failed,
        reason: blocked
            ? SourceHealthReason.cloudflare
            : needsConfiguration
            ? SourceHealthReason.configurationRequired
            : SourceHealthReason.invalidResponse,
        httpStatusCode: catalogStatus,
      );
    }
    if (rawMetas.isEmpty) {
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.emptySearchResults,
        httpStatusCode: catalogStatus,
      );
    }

    final sampleMetas = <Map<String, dynamic>>[];
    for (final rawMeta in rawMetas.whereType<Map>()) {
      final candidate = Map<String, dynamic>.from(rawMeta);
      final metaId = _nonEmptyString(candidate['id']);
      final metaType =
          (_nonEmptyString(candidate['type']) ?? catalogType).toLowerCase();
      if (metaId == null || metaType != catalogType) continue;
      candidate['type'] = metaType;
      if (!_stremioSupportsResource(
        rawResources,
        'stream',
        type: metaType,
        id: metaId,
        rootTypes: rootTypes,
        rootIdPrefixes: rootIdPrefixes,
        requireType: true,
      )) {
        continue;
      }
      sampleMetas.add(candidate);
      if (sampleMetas.length >= 2) break;
    }

    if (sampleMetas.isEmpty) {
      final hasUsableMeta = rawMetas.whereType<Map>().any(
        (item) => _nonEmptyString(item['id']) != null,
      );
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        resultCount: rawMetas.length,
        status: hasUsableMeta
            ? SourceHealthStatus.reachable
            : SourceHealthStatus.failed,
        reason: hasUsableMeta
            ? SourceHealthReason.endpointResponded
            : SourceHealthReason.invalidResponse,
        httpStatusCode: catalogStatus,
      );
    }

    _MediaProbeOutcome? bestFailure;
    // Count distinct direct transport URLs across all selected metadata
    // entries, not just one URL per metadata response.
    final sampledStreamUrls = <String>{};
    var transportAttempts = 0;
    var lastStreamStatus = catalogStatus;

    for (final sampleMeta in sampleMetas) {
      final metaId = _nonEmptyString(sampleMeta['id'])!;
      final metaType = _nonEmptyString(sampleMeta['type'])!;
      final streamUri = _stremioResourceUri(
        manifestUri,
        <String>['stream', metaType, metaId + '.json'],
      );

      late final Response<String> streamResponse;
      try {
        streamResponse = await _safeGet(streamUri);
      } catch (error) {
        final failure = _classifyError(error);
        final outcome = _MediaProbeOutcome(
          status: failure.status,
          reason: failure.reason,
          httpStatusCode: failure.httpStatusCode,
        );
        if (_isTerminalStremioFailure(outcome)) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            status: outcome.status,
            reason: outcome.reason,
            httpStatusCode: outcome.httpStatusCode,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      lastStreamStatus = streamResponse.statusCode ?? 0;
      if (lastStreamStatus < 200 || lastStreamStatus >= 300) {
        final failure = _classifyResponse(streamResponse);
        final outcome = _MediaProbeOutcome(
          status: failure.status,
          reason: failure.reason,
          httpStatusCode: lastStreamStatus,
        );
        if (_isTerminalStremioFailure(outcome)) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            status: outcome.status,
            reason: outcome.reason,
            httpStatusCode: outcome.httpStatusCode,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      final streamPayload = _decodeStremioObject(streamResponse);
      final rawStreams = streamPayload?['streams'];
      if (rawStreams is! List) {
        final blocked = _looksLikeCloudflare(
          streamResponse.data,
          streamResponse.headers,
          statusCode: lastStreamStatus,
        );
        final needsConfiguration =
            _isStremioConfigurationPage(streamResponse);
        final outcome = _MediaProbeOutcome(
          status: blocked
              ? SourceHealthStatus.temporarilyBlocked
              : needsConfiguration
              ? SourceHealthStatus.needsConfiguration
              : SourceHealthStatus.failed,
          reason: blocked
              ? SourceHealthReason.cloudflare
              : needsConfiguration
              ? SourceHealthReason.configurationRequired
              : SourceHealthReason.invalidResponse,
          httpStatusCode: lastStreamStatus,
        );
        if (_isTerminalStremioFailure(outcome)) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            status: outcome.status,
            reason: outcome.reason,
            httpStatusCode: outcome.httpStatusCode,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      final sampleUrls = <String>[];
      final remainingAttempts = 2 - transportAttempts;
      for (final raw in rawStreams.whereType<Map>()) {
        final url = _nonEmptyString(raw['url']);
        if (url == null) continue;
        final parsed = Uri.tryParse(url);
        if (parsed == null ||
            (parsed.scheme != 'https' && parsed.scheme != 'http') ||
            parsed.host.isEmpty ||
            parsed.userInfo.isNotEmpty) {
          continue;
        }
        if (!sampledStreamUrls.add(url)) continue;
        sampleUrls.add(url);
        if (sampleUrls.length >= remainingAttempts) break;
      }
      if (sampleUrls.isEmpty) {
        const outcome = _MediaProbeOutcome(
          status: SourceHealthStatus.partial,
          reason: SourceHealthReason.streamExtractionFailed,
        );
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      // Phase86: the existing two-transport-candidate ceiling is shared by
      // all direct URLs and metadata entries in this category.
      for (final sampleUrl in sampleUrls) {
        transportAttempts++;
        final outcome = await _validateMediaStream(sampleUrl);
        if (outcome.validated) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            streamCount: 1,
            status: SourceHealthStatus.healthy,
            reason: SourceHealthReason.streamsExtracted,
            httpStatusCode: lastStreamStatus,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        if (transportAttempts >= 2) break;
      }
      if (transportAttempts >= 2) break;
    }

    final resultStatus = bestFailure?.status ?? SourceHealthStatus.partial;
    final resultReason =
        bestFailure?.reason ?? SourceHealthReason.streamExtractionFailed;
    return _stremioCategoryResult(
      source,
      watch: categoryWatch,
      category: category,
      resultCount: rawMetas.length,
      streamCount: 0,
      status: resultStatus,
      reason: resultReason,
      httpStatusCode: bestFailure?.httpStatusCode ?? lastStreamStatus,
    );
  }

  bool _isTerminalStremioFailure(_MediaProbeOutcome outcome) =>
      outcome.status == SourceHealthStatus.needsConfiguration ||
      outcome.status == SourceHealthStatus.temporarilyBlocked ||
      outcome.reason == SourceHealthReason.unauthorized ||
      outcome.reason == SourceHealthReason.forbidden ||
      outcome.reason == SourceHealthReason.rateLimited ||
      outcome.reason == SourceHealthReason.cloudflare ||
      outcome.reason == SourceHealthReason.configurationRequired;

  bool _isStremioConfigurationPage(Response<String> response) {
    final finalPath = response.realUri.pathSegments
        .map((segment) => segment.toLowerCase())
        .toList(growable: false);
    final contentType =
        response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
    return finalPath.isNotEmpty &&
        finalPath.last == 'configure' &&
        contentType.contains('text/html');
  }

  Map<String, dynamic>? _decodeStremioObject(Response<String> response) {
    final body = response.data ?? '';
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  String? _stremioResourceName(dynamic resource) {
    if (resource is String) return _nonEmptyString(resource)?.toLowerCase();
    if (resource is! Map ||
        (resource.containsKey('types') && resource['types'] is! List) ||
        (resource.containsKey('idPrefixes') &&
            resource['idPrefixes'] is! List)) {
      return null;
    }
    return _nonEmptyString(resource['name'])?.toLowerCase();
  }

  bool _stremioSupportsResource(
    List<dynamic> resources,
    String resourceName, {
    String? type,
    String? id,
    List<String> rootTypes = const <String>[],
    List<String> rootIdPrefixes = const <String>[],
    bool requireType = false,
  }) {
    for (final resource in resources) {
      if (_stremioResourceName(resource) != resourceName) continue;

      var supportedTypes = rootTypes;
      List<String>? acceptedPrefixes = resource is String
          ? rootIdPrefixes
          : null;
      if (resource is Map) {
        final rawTypes = resource['types'];
        if (resource.containsKey('types')) {
          supportedTypes = _stringList(rawTypes)
              .map((value) => value.toLowerCase())
              .where((value) => value.isNotEmpty)
              .toList(growable: false);
        }
        final rawPrefixes = resource['idPrefixes'];
        if (resource.containsKey('idPrefixes')) {
          acceptedPrefixes = _stringList(rawPrefixes)
              .where((value) => value.isNotEmpty)
              .toList(growable: false);
        }
      }

      if (type != null) {
        if (supportedTypes.isNotEmpty && !supportedTypes.contains(type)) {
          continue;
        }
        if (requireType && supportedTypes.isEmpty) continue;
      }
      if (id != null &&
          acceptedPrefixes != null &&
          acceptedPrefixes.isNotEmpty &&
          !acceptedPrefixes.any((prefix) => id.startsWith(prefix))) {
        continue;
      }
      return true;
    }
    return false;
  }

  String _stremioCategoryName(String type) => switch (type.toLowerCase()) {
    'movie' || 'movies' => 'movies',
    'series' || 'tv' => 'series',
    'anime' => 'anime',
    _ => type.toLowerCase(),
  };

  Uri _stremioResourceUri(Uri manifestUri, List<String> resourceSegments) {
    final baseSegments = manifestUri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (baseSegments.isNotEmpty &&
        baseSegments.last.toLowerCase() == 'manifest.json') {
      baseSegments.removeLast();
    }
    return manifestUri.replace(
      pathSegments: <String>[...baseSegments, ...resourceSegments],
      fragment: '',
    );
  }

  SourceHealthCheckResult _stremioCategoryResult(
    SourceManifest source, {
    required Stopwatch watch,
    required String category,
    required SourceHealthStatus status,
    required SourceHealthReason reason,
    int resultCount = 0,
    int streamCount = 0,
    int? httpStatusCode,
  }) {
    final evidence = SourceHealthCategoryEvidence(
      category: category,
      resultCount: resultCount,
      streamCount: streamCount,
      elapsedMs: watch.elapsed.inMilliseconds,
      status: status,
      reason: reason,
      httpStatusCode: httpStatusCode,
      mediaTransportValidated: status == SourceHealthStatus.healthy && streamCount > 0,
    );
    return _result(
      source,
      status: status,
      reason: reason,
      watch: watch,
      resultCount: resultCount,
      extractedStreamCount: streamCount,
      httpStatusCode: httpStatusCode,
      mediaTransportValidated: status == SourceHealthStatus.healthy && streamCount > 0,
      categoryEvidence: <String, SourceHealthCategoryEvidence>{
        category: evidence,
      },
    );
  }

  Future<SourceHealthCheckResult> _checkVidkingDirect(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    final route = source.engine.endpoint.trim().replaceAll('\\', '/');
    final routeUri = Uri.tryParse(route);
    if (route.isEmpty ||
        routeUri == null ||
        routeUri.hasScheme ||
        routeUri.hasAuthority ||
        route.startsWith('/') ||
        routeUri.pathSegments.any(
          (segment) => segment == '.' || segment == '..',
        )) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
        watch: watch,
      );
    }
    // VidKing resolves streams only after receiving a TMDB media ID and seed.
    // Its seed endpoint can still confirm API reachability without selecting
    // any particular film or series. A 400/422 is expected without mediaId.
    final response = await _safeGet(
      Uri.parse('https://api.speedracelight.com/seed'),
      headers: const <String, String>{
        'Referer': 'https://www.vidking.net/',
        'Origin': 'https://www.vidking.net',
        'Cache-Control': 'no-cache, no-store, must-revalidate',
        'Pragma': 'no-cache',
      },
    );
    final statusCode = response.statusCode ?? 0;
    if (_looksLikeCloudflare(
      response.data,
      response.headers,
      statusCode: statusCode,
    )) {
      return _result(
        source,
        status: SourceHealthStatus.temporarilyBlocked,
        reason: SourceHealthReason.cloudflare,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    if (statusCode >= 200 && statusCode < 300) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    if (statusCode == 400 || statusCode == 422) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.apiRequiresMedia,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    final failure = _classifyResponse(response);
    return _result(
      source,
      status: failure.status,
      reason: failure.reason,
      httpStatusCode: statusCode,
      watch: watch,
    );
  }

  Future<SourceHealthCheckResult> _checkWebEmbed(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    final candidate =
        source.homepage ?? source.engine.movieUrl ?? source.engine.tvUrl ?? '';
    final parsed = Uri.tryParse(candidate);
    if (parsed == null || parsed.host.isEmpty || parsed.userInfo.isNotEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
        watch: watch,
      );
    }
    final uri = Uri(
      scheme: parsed.scheme,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
    );
    return _checkWebsite(source, uri.toString(), watch);
  }

  String _originUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return rawUrl;
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    ).toString();
  }

  Future<SourceHealthCheckResult> _checkWebsite(
    SourceManifest source,
    String rawUrl,
    Stopwatch watch,
  ) async {
    final parsed = Uri.tryParse(rawUrl);
    if (parsed == null ||
        (parsed.scheme != 'https' && parsed.scheme != 'http') ||
        parsed.host.isEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
        watch: watch,
      );
    }
    var response = await _safeHead(parsed);
    var statusCode = response.statusCode ?? 0;
    // Some origins intentionally do not implement HEAD. Fall back to a bounded
    // GET only for those explicit method-not-supported responses.
    if (statusCode == 405 || statusCode == 501) {
      response = await _safeGet(parsed);
      statusCode = response.statusCode ?? 0;
    }
    if (_looksLikeCloudflare(
      response.data,
      response.headers,
      statusCode: statusCode,
    )) {
      return _result(
        source,
        status: SourceHealthStatus.temporarilyBlocked,
        reason: SourceHealthReason.cloudflare,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    if (statusCode >= 200 && statusCode < 400) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    final failure = _classifyResponse(response);
    return _result(
      source,
      status: failure.status,
      reason: failure.reason,
      httpStatusCode: statusCode,
      watch: watch,
    );
  }


  Future<Response<ResponseBody>> _requestWithRetry(
    Uri uri, {
    required String method,
    required Map<String, String> headers,
  }) async {
    final cancelToken = _activeCancelToken;
    final maxRetries = _limits.maxTransientRetries.clamp(0, 1).toInt();
    for (var attempt = 0; ; attempt++) {
      _throwIfProbeCancelled();
      final response = await _requestBudget.withPermit(
        uri.host,
        cancelToken,
        () => _dio.request<ResponseBody>(
          uri.toString(),
          options: Options(
            method: method,
            headers: headers,
            responseType: ResponseType.stream,
            validateStatus: (_) => true,
            followRedirects: false,
            maxRedirects: 0,
            receiveTimeout: const Duration(seconds: 12),
          ),
          cancelToken: cancelToken,
        ),
      );
      final statusCode = response.statusCode ?? 0;
      final shouldRetry =
          const <int>{429, 502, 503, 504}.contains(statusCode) &&
          attempt < maxRetries &&
          !_looksLikeCloudflare(
            null,
            response.headers,
            statusCode: statusCode,
          );
      if (!shouldRetry) return response;

      final delay = _transientRetryDelay(
        response.headers.value('retry-after'),
      );
      if (delay == null) return response;
      await _cancelResponseBody(response.data);
      await _waitForRetry(delay, cancelToken);
    }
  }

  Duration? _transientRetryDelay(String? rawRetryAfter) {
    final raw = rawRetryAfter?.trim();
    Duration delay;
    if (raw == null || raw.isEmpty) {
      delay = _limits.fallbackRetryDelay;
    } else {
      final seconds = int.tryParse(raw);
      if (seconds != null) {
        if (seconds < 0) return _limits.fallbackRetryDelay;
        delay = Duration(seconds: seconds);
      } else {
        try {
          delay = HttpDate.parse(raw).difference(DateTime.now());
        } on FormatException {
          delay = _limits.fallbackRetryDelay;
        }
      }
    }
    if (delay.isNegative) delay = Duration.zero;
    if (delay > _limits.maxRetryAfterDelay) return null;
    return delay;
  }

  Future<void> _waitForRetry(
    Duration delay,
    CancelToken? cancelToken,
  ) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const _SourceHealthProbeCancelled();
    }
    final timer = Future<void>.delayed(delay);
    if (cancelToken == null) {
      await timer;
      return;
    }
    await Future.any<void>(<Future<void>>[
      timer,
      cancelToken.whenCancel.then<void>(
        (_) => throw const _SourceHealthProbeCancelled(),
      ),
    ]);
    _throwIfProbeCancelled();
  }

  Future<Response<String>> _safeGet(
    Uri initialUri, {
    Map<String, String> headers = const <String, String>{},
  }) => _safeRequest(initialUri, method: 'GET', headers: headers);

  Future<Response<String>> _safeHead(Uri initialUri) =>
      _safeRequest(initialUri, method: 'HEAD');

  Future<Response<String>> _safeRequest(
    Uri initialUri, {
    required String method,
    Map<String, String> headers = const <String, String>{},
  }) async {
    var currentUri = await _hostPolicy.validate(initialUri.toString());
    for (var redirect = 0; ; redirect++) {
      // Stream every response and enforce the limit while reading it. Dio 5.x
      // does not expose BaseOptions.maxContentLength; a streamed cap prevents
      // a misconfigured provider from allocating an unbounded response body.
      final streamedResponse = await _requestWithRetry(
        currentUri,
        method: method,
        headers: headers,
      );
      final statusCode = streamedResponse.statusCode ?? 0;
      final location = streamedResponse.headers.value('location');
      if (statusCode >= 300 && statusCode < 400 && location != null) {
        // Redirect bodies are not needed. Cancel the stream before following
        // the next, separately validated URL.
        await _cancelResponseBody(streamedResponse.data);
        if (redirect >= _hostPolicy.maxRedirects) {
          throw const FormatException('Provider exceeded the redirect limit.');
        }
        final nextUri = await _hostPolicy.validate(
          currentUri.resolve(location).toString(),
        );
        if (currentUri.scheme == 'https' && nextUri.scheme != 'https') {
          throw const FormatException('Provider attempted an HTTPS downgrade.');
        }
        currentUri = nextUri;
        continue;
      }

      final isRangeRequest=headers.keys.any((key)=>key.toLowerCase()=='range');
      if (isRangeRequest && statusCode==200) {
        final prefix=<int>[];
        final body=streamedResponse.data;
        if (body!=null) {
          final iterator=StreamIterator<Uint8List>(body.stream.timeout(const Duration(seconds:12)));
          try {
            while(prefix.length<4096 && await iterator.moveNext()) {
              prefix.addAll(iterator.current.take(4096-prefix.length));
            }
          } finally { await iterator.cancel(); }
        }
        return Response<String>(
          data:utf8.decode(prefix,allowMalformed:true),headers:streamedResponse.headers,
          requestOptions:streamedResponse.requestOptions,statusCode:streamedResponse.statusCode,
          statusMessage:streamedResponse.statusMessage,
        );
      }
      final declaredLength = int.tryParse(
        streamedResponse.headers.value('content-length') ?? '',
      );
      if (declaredLength != null && declaredLength > _maxProbeResponseBytes) {
        await _cancelResponseBody(streamedResponse.data);
        throw const FormatException(
          'maxContentLength exceeded (512 KiB health-check response limit).',
        );
      }

      final responseBytes = <int>[];
      final responseBody = streamedResponse.data;
      if (responseBody != null) {
        await for (final chunk in responseBody.stream.timeout(
          const Duration(seconds: 12),
        )) {
          if (responseBytes.length + chunk.length > _maxProbeResponseBytes) {
            throw const FormatException(
              'maxContentLength exceeded (512 KiB health-check response limit).',
            );
          }
          responseBytes.addAll(chunk);
        }
      }

      return Response<String>(
        data: utf8.decode(responseBytes, allowMalformed: true),
        headers: streamedResponse.headers,
        requestOptions: streamedResponse.requestOptions,
        statusCode: streamedResponse.statusCode,
        statusMessage: streamedResponse.statusMessage,
      );
    }
  }

  Future<void> _cancelResponseBody(ResponseBody? body) async {
    if (body == null) return;
    await body.stream.listen(null).cancel();
  }

  Uri _stremioManifestUri(String endpoint) {
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Stremio manifest endpoint is invalid.');
    }
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isNotEmpty && segments.last.toLowerCase() == 'manifest.json') {
      segments.removeLast();
    }
    return uri.replace(
      pathSegments: <String>[...segments, 'manifest.json'],
      fragment: '',
    );
  }

  Future<List<SourceHealthCheckResult>> checkMihonSources({
    List<MihonSourceInfo>? sources,
    void Function(int completed, int total)? onProgress,
    void Function(MihonSourceInfo source, SourceHealthCheckResult result)?
    onResult,
  }) async {
    final installedSources = sources ?? await _mihonRuntime.listSources();
    if (installedSources.isEmpty) return const <SourceHealthCheckResult>[];
    final results = List<SourceHealthCheckResult?>.filled(
      installedSources.length,
      null,
    );
    var next = 0;
    var completed = 0;
    final workerCount = math.min(3, installedSources.length).toInt();

    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= installedSources.length) return;
        final source = installedSources[index];
        final result = await checkMihonSource(source);
        results[index] = result;
        onResult?.call(source, result);
        completed++;
        onProgress?.call(completed, installedSources.length);
      }
    }

    await Future.wait(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );
    return results.whereType<SourceHealthCheckResult>().toList(growable: false);
  }

  Future<SourceHealthCheckResult> checkMihonSource(
    MihonSourceInfo source,
  ) async {
    final watch = Stopwatch()..start();
    try {
      final matches = await _mihonRuntime
          .search(source.id, 'M', page: 1)
          .timeout(const Duration(seconds: 20));
      watch.stop();
      return SourceHealthCheckResult(
        id: source.id.toString(),
        name: source.name,
        engineLabel: 'Mihon · ${source.lang}',
        status: SourceHealthStatus.reachable,
        reason: matches.isEmpty
            ? SourceHealthReason.emptySearchResults
            : SourceHealthReason.searchResponded,
        elapsed: watch.elapsed,
        resultCount: matches.length,
        mihonSource: source,
      );
    } catch (error) {
      watch.stop();
      final failure = _classifyError(error);
      return SourceHealthCheckResult(
        id: source.id.toString(),
        name: source.name,
        engineLabel: 'Mihon · ${source.lang}',
        status: failure.status,
        reason: failure.reason,
        elapsed: watch.elapsed,
        httpStatusCode: failure.httpStatusCode,
        mihonSource: source,
      );
    }
  }

  SourceHealthCheckResult _result(
    SourceManifest source, {
    required SourceHealthStatus status,
    required SourceHealthReason reason,
    required Stopwatch watch,
    int? resultCount,
    int? httpStatusCode,
    bool mediaTransportValidated = false,
    int extractedStreamCount = 0,
    List<String> qualityLabels = const <String>[],
    List<String> containerLabels = const <String>[],
    List<String> audioKinds = const <String>[],
    int subtitleTrackCount = 0,
    Map<String, SourceHealthCategoryEvidence> categoryEvidence =
        const <String, SourceHealthCategoryEvidence>{},
  }) {
    watch.stop();
    return SourceHealthCheckResult(
      id: source.stableKey,
      name: source.name,
      engineLabel: source.engine.rawType,
      status: status,
      reason: reason,
      elapsed: watch.elapsed,
      resultCount: resultCount,
      httpStatusCode: httpStatusCode,
      mediaTransportValidated: mediaTransportValidated,
      extractedStreamCount: extractedStreamCount,
      qualityLabels: qualityLabels,
      containerLabels: containerLabels,
      audioKinds: audioKinds,
      subtitleTrackCount: subtitleTrackCount,
      categoryEvidence: categoryEvidence,
      videoSource: source,
    );
  }

  _HealthFailure _classifyResponse(Response<String> response) {
    final statusCode = response.statusCode ?? 0;
    if (_looksLikeCloudflare(
      response.data,
      response.headers,
      statusCode: statusCode,
    )) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.cloudflare,
      );
    }
    return _classifyHttpStatus(statusCode);
  }

  bool _looksLikeCloudflare(
    Object? body,
    Headers? headers, {
    required int statusCode,
  }) {
    final text = body is String
        ? body.toLowerCase()
        : body?.toString().toLowerCase() ?? '';
    final server = headers?.value('server')?.toLowerCase() ?? '';
    final mitigation = headers?.value('cf-mitigated')?.toLowerCase() ?? '';
    if (mitigation.contains('challenge')) return true;
    if ((statusCode == 403 || statusCode == 429 || statusCode == 503) &&
        (server.contains('cloudflare') || headers?.value('cf-ray') != null)) {
      return true;
    }
    return text.contains('cf-browser-verification') ||
        text.contains('cf-challenge') ||
        text.contains('cloudflare ray id') ||
        text.contains('checking your browser') ||
        text.contains('attention required! | cloudflare') ||
        text.contains('cf_chl_') ||
        text.contains('just a moment...');
  }

  _HealthFailure _classifyError(Object error) {
    if (error is PlatformException) {
      if (error.code.toUpperCase() == 'CLOUDFLARE') {
        return const _HealthFailure(
          SourceHealthStatus.temporarilyBlocked,
          SourceHealthReason.cloudflare,
        );
      }
      if (error.code.toUpperCase() == 'NO_SOURCE') {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.sourceMissing,
        );
      }
    }

    if (error is DioException) {
      if (_looksLikeCloudflare(
        error.response?.data,
        error.response?.headers,
        statusCode: error.response?.statusCode ?? 0,
      )) {
        return const _HealthFailure(
          SourceHealthStatus.temporarilyBlocked,
          SourceHealthReason.cloudflare,
        );
      }
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return const _HealthFailure(
            SourceHealthStatus.failed,
            SourceHealthReason.timeout,
          );
        case DioExceptionType.badCertificate:
          return const _HealthFailure(
            SourceHealthStatus.failed,
            SourceHealthReason.tlsFailure,
          );
        case DioExceptionType.connectionError:
          return _networkFailure(error.message ?? '');
        case DioExceptionType.unknown:
          if (error.error is SocketException) {
            return _networkFailure(error.toString());
          }
          return _messageFailure(error.toString());
        case DioExceptionType.badResponse:
          final status = error.response?.statusCode ?? 0;
          return _classifyHttpStatus(status);
        case DioExceptionType.cancel:
          return const _HealthFailure(
            SourceHealthStatus.failed,
            SourceHealthReason.unknown,
          );
      }
    }
    if (error is SocketException) return _networkFailure(error.message);
    if (error is TimeoutException) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.timeout,
      );
    }
    if (error is FormatException) {
      final message = error.message.toLowerCase();
      if (message.contains('maxcontentlength') ||
          message.contains('maximum content length') ||
          message.contains('content-length exceeded')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.invalidResponse,
        );
      }
      if (message.contains('timeout') || message.contains('timed out')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.timeout,
        );
      }
      if (message.contains('dns')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.dnsFailure,
        );
      }
      if (message.contains('url') ||
          message.contains('endpoint') ||
          message.contains('private') ||
          message.contains('reserved network') ||
          message.contains('redirect') ||
          message.contains('https downgrade') ||
          message.contains('host must') ||
          message.contains('scheme')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.invalidEndpoint,
        );
      }
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.invalidResponse,
      );
    }
    return _messageFailure(error.toString());
  }

  _HealthFailure _messageFailure(String raw) {
    final message = raw.toLowerCase();
    if (message.contains('unknownhostexception') ||
        message.contains('failed host lookup') ||
        message.contains('name or service not known') ||
        message.contains('no address associated with hostname')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.dnsFailure,
      );
    }
    if (message.contains('sockettimeoutexception') ||
        message.contains('timed out') ||
        message.contains('timeout')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.timeout,
      );
    }
    if (message.contains('sslhandshakeexception') ||
        message.contains('certificate') ||
        message.contains('certpath') ||
        message.contains('trust anchor') ||
        message.contains('certificate verify failed') ||
        message.contains('handshake exception')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.tlsFailure,
      );
    }
    if (message.contains('http error 401') || message.contains('401')) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.unauthorized,
        httpStatusCode: 401,
      );
    }
    if (message.contains('http error 403') || message.contains('403')) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.forbidden,
        httpStatusCode: 403,
      );
    }
    if (message.contains('http error 404') || message.contains('404')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.pathNotFound,
        httpStatusCode: 404,
      );
    }
    if (message.contains('http error 429') || message.contains('429')) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.rateLimited,
        httpStatusCode: 429,
      );
    }
    if (message.contains('http error 5') ||
        message.contains('internal server error') ||
        message.contains('bad gateway') ||
        message.contains('service unavailable')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.serverError,
      );
    }
    if (message.contains('maxcontentlength') ||
        message.contains('maximum content length') ||
        message.contains('content-length exceeded')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.invalidResponse,
      );
    }
    if (message.contains('cloudflare')) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.cloudflare,
      );
    }
    if (message.contains('configure required') ||
        message.contains('requires setup') ||
        message.contains('configuration required')) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.configurationRequired,
      );
    }
    if (message.contains('no_source') ||
        (message.contains('source ') && message.contains(' not found'))) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.sourceMissing,
      );
    }
    if (message.contains('unsupportedoperationexception') ||
        message.contains('nosuchmethoderror') ||
        message.contains('abstractmethoderror') ||
        message.contains('noclassdeffounderror') ||
        message.contains('classnotfoundexception')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.extensionFailure,
      );
    }
    if (message.contains('connectexception') ||
        message.contains('connection refused') ||
        message.contains('no route to host') ||
        message.contains('network is unreachable') ||
        message.contains('failed to connect')) {
      return _networkFailure(message);
    }
    return const _HealthFailure(
      SourceHealthStatus.failed,
      SourceHealthReason.unknown,
    );
  }

  _HealthFailure _networkFailure(String message) {
    final lower = message.toLowerCase();
    if (lower.contains('failed host lookup') ||
        lower.contains('name or service not known') ||
        lower.contains('no address associated with hostname') ||
        lower.contains('unknownhost')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.dnsFailure,
      );
    }
    return const _HealthFailure(
      SourceHealthStatus.failed,
      SourceHealthReason.networkUnavailable,
    );
  }

  _HealthFailure _classifyHttpStatus(int statusCode) {
    if (statusCode == 401) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.unauthorized,
        httpStatusCode: 401,
      );
    }
    if (statusCode == 403) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.forbidden,
        httpStatusCode: 403,
      );
    }
    if (statusCode == 429) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.rateLimited,
        httpStatusCode: 429,
      );
    }
    if (statusCode == 404 || statusCode == 410) {
      return _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.pathNotFound,
        httpStatusCode: statusCode,
      );
    }
    if (statusCode >= 500) {
      return _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.serverError,
        httpStatusCode: statusCode,
      );
    }
    return _HealthFailure(
      SourceHealthStatus.failed,
      SourceHealthReason.invalidResponse,
      httpStatusCode: statusCode > 0 ? statusCode : null,
    );
  }
}

class _HealthFailure {
  const _HealthFailure(this.status, this.reason, {this.httpStatusCode});

  final SourceHealthStatus status;
  final SourceHealthReason reason;
  final int? httpStatusCode;
}


class _MediaValidationSummary {
  const _MediaValidationSummary({this.validatedStreams=const <UnifiedStreamOption>[],this.failure});
  final List<UnifiedStreamOption> validatedStreams;
  final _MediaProbeOutcome? failure;
}
class _MediaProbeOutcome {
  const _MediaProbeOutcome({
    this.status = SourceHealthStatus.partial,
    this.reason = SourceHealthReason.streamExtractionFailed,
    this.httpStatusCode,
  }) : validated = false;

  const _MediaProbeOutcome.validated()
      : validated = true,
        status = SourceHealthStatus.healthy,
        reason = SourceHealthReason.streamsExtracted,
        httpStatusCode = null;
  final bool validated;
  final SourceHealthStatus status;
  final SourceHealthReason reason;
  final int? httpStatusCode;
}

class _SourceHealthProbeCancelled implements Exception {
  const _SourceHealthProbeCancelled();
}

class _ProbePermitWaiter {
  final Completer<void> completer = Completer<void>();
  bool granted = false;
}

class _ProbeSemaphore {
  _ProbeSemaphore(int limit) : _limit = limit < 1 ? 1 : limit;

  final int _limit;
  int _active = 0;
  final List<_ProbePermitWaiter> _waiters = <_ProbePermitWaiter>[];

  bool get isIdle => _active == 0 && _waiters.isEmpty;

  Future<void> acquire(CancelToken? cancelToken) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const _SourceHealthProbeCancelled();
    }
    if (_active < _limit) {
      _active++;
      return;
    }

    final waiter = _ProbePermitWaiter();
    _waiters.add(waiter);
    try {
      if (cancelToken == null) {
        await waiter.completer.future;
      } else {
        await Future.any<void>(<Future<void>>[
          waiter.completer.future,
          cancelToken.whenCancel.then<void>(
            (_) => throw const _SourceHealthProbeCancelled(),
          ),
        ]);
      }
      if (cancelToken?.isCancelled ?? false) {
        throw const _SourceHealthProbeCancelled();
      }
    } catch (_) {
      if (waiter.granted) {
        release();
      } else {
        _waiters.remove(waiter);
      }
      rethrow;
    }
  }

  void release() {
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeAt(0);
      if (waiter.completer.isCompleted) continue;
      waiter.granted = true;
      waiter.completer.complete();
      return;
    }
    _active = (_active - 1).clamp(0, _limit).toInt();
  }
}

class _HostProbeBudgetEntry {
  _HostProbeBudgetEntry(int limit) : semaphore = _ProbeSemaphore(limit);

  final _ProbeSemaphore semaphore;
  int users = 0;
}

class _SourceHealthRequestBudget {
  _SourceHealthRequestBudget({
    required int globalLimit,
    required int perHostLimit,
  }) : _global = _ProbeSemaphore(globalLimit),
       _perHostLimit = perHostLimit;

  final _ProbeSemaphore _global;
  final int _perHostLimit;
  final Map<String, _HostProbeBudgetEntry> _hosts =
      <String, _HostProbeBudgetEntry>{};

  Future<T> withPermit<T>(
    String host,
    CancelToken? cancelToken,
    Future<T> Function() operation,
  ) async {
    final key = host.toLowerCase();
    final entry = _hosts.putIfAbsent(
      key,
      () => _HostProbeBudgetEntry(_perHostLimit),
    );
    entry.users++;
    var globalAcquired = false;
    var hostAcquired = false;
    try {
      await _global.acquire(cancelToken);
      globalAcquired = true;
      await entry.semaphore.acquire(cancelToken);
      hostAcquired = true;
      return await operation();
    } finally {
      if (hostAcquired) entry.semaphore.release();
      if (globalAcquired) _global.release();
      entry.users--;
      if (entry.users == 0 && entry.semaphore.isIdle) {
        _hosts.remove(key);
      }
    }
  }
}

,
      caseSensitive: false,
    ).firstMatch(response.headers.value('content-range')?.trim() ?? '');
    final receivedStart = int.tryParse(content?.group(1) ?? '');
    final receivedEnd = int.tryParse(content?.group(2) ?? '');
    if (receivedStart != start ||
        receivedEnd == null ||
        receivedEnd < start ||
        receivedEnd > end ||
        (response.data ?? '').isEmpty) {
      return const _MediaProbeOutcome();
    }
    return const _MediaProbeOutcome.validated();
  }

  Future<_MediaProbeOutcome> _validateHls(
    Uri uri, {
    Map<String, String> headers = const <String, String>{},
  }) async {
    var response = await _safeGet(uri, headers: headers);
    var failure = _mediaHttpFailure(response);
    if (failure != null) return failure;
    var lines = (response.data ?? '').replaceAll('\r','').split('\n').map((v)=>v.trim()).toList();
    if (!lines.contains('#EXTM3U')) return const _MediaProbeOutcome();
    var playlistUri = response.realUri;
    final variant = _firstHlsVariant(lines);
    if (variant != null) {
      final variantUri = playlistUri.resolve(variant);
      if (playlistUri.scheme == 'https' && variantUri.scheme != 'https') {
        return const _MediaProbeOutcome(
          status: SourceHealthStatus.failed,
          reason: SourceHealthReason.invalidEndpoint,
        );
      }
      response = await _safeGet(variantUri);
      failure = _mediaHttpFailure(response);
      if (failure != null) return failure;
      lines = (response.data ?? '').replaceAll('\r','').split('\n').map((v)=>v.trim()).toList();
      if (!lines.contains('#EXTM3U') || _firstHlsVariant(lines) != null) return const _MediaProbeOutcome();
      playlistUri = response.realUri;
    }
    final segment = _firstHlsSegment(lines);
    if (segment == null) return const _MediaProbeOutcome();
    final segmentUri = playlistUri.resolve(segment);
    if (playlistUri.scheme == 'https' && segmentUri.scheme != 'https') {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    return _validateRange(segmentUri);
  }

  String? _firstHlsVariant(List<String> lines) {
    for (var i=0;i<lines.length;i++) {
      if (!lines[i].toUpperCase().startsWith('#EXT-X-STREAM-INF:')) continue;
      for (var j=i+1;j<lines.length;j++) {
        final value=lines[j].trim();
        if (value.isNotEmpty && !value.startsWith('#')) return value;
      }
      return null;
    }
    return null;
  }

  String? _firstHlsSegment(List<String> lines) {
    for (var i=0;i<lines.length;i++) {
      if (!lines[i].toUpperCase().startsWith('#EXTINF:')) continue;
      for (var j=i+1;j<lines.length;j++) {
        final value=lines[j].trim();
        if (value.isNotEmpty && !value.startsWith('#')) return value;
      }
    }
    for (final line in lines) {
      if (line.toUpperCase().startsWith('#EXT-X-PART:')) {
        final match=RegExp(r'(?:^|,)URI="([^"]+)"').firstMatch(line);
        if (match!=null) return match.group(1);
      }
    }
    return null;
  }

  Future<_MediaProbeOutcome> _validateDash(Uri uri) async {
    final response = await _safeGet(uri);
    final failure = _mediaHttpFailure(response);
    if (failure != null) return failure;
    late final XmlDocument xml;
    try { xml=XmlDocument.parse(response.data ?? ''); } catch (_) { return const _MediaProbeOutcome(); }
    final root=xml.rootElement;
    if (root.name.local!='MPD') return const _MediaProbeOutcome();
    final period=_xmlChild(root,'Period');
    final adaptation=_xmlChild(period,'AdaptationSet');
    final representation=_xmlChild(adaptation,'Representation');
    if (period==null) return const _MediaProbeOutcome();
    var base=response.realUri;
    for (final node in <XmlElement?>[root,period,adaptation,representation]) {
      final text=_xmlChild(node,'BaseURL')?.innerText.trim();
      if (text!=null && text.isNotEmpty) base=base.resolve(text);
    }
    if (response.realUri.scheme == 'https' && base.scheme != 'https') {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    String? initialization;
    String? byteRange;
    final template=_xmlChild(representation,'SegmentTemplate') ??
      _xmlChild(adaptation,'SegmentTemplate') ?? _xmlChild(period,'SegmentTemplate');
    if (template!=null) {
      initialization=template.getAttribute('initialization');
      if (initialization!=null) {
        final id=representation?.getAttribute('id');
        final bandwidth=representation?.getAttribute('bandwidth');
        if (id!=null) initialization=initialization.replaceAll(r'$RepresentationID$',id);
        if (bandwidth!=null) initialization=initialization.replaceAll(r'$Bandwidth$',bandwidth);
      }
    }
    final list=_xmlChild(representation,'SegmentList') ?? _xmlChild(adaptation,'SegmentList') ?? _xmlChild(period,'SegmentList');
    if (initialization==null && list!=null) {
      final init=_xmlChild(list,'Initialization');
      initialization=init?.getAttribute('sourceURL');
      byteRange=init?.getAttribute('range');
      initialization ??= _xmlChild(list,'SegmentURL')?.getAttribute('media');
    }
    final segmentBase=_xmlChild(representation,'SegmentBase') ?? _xmlChild(adaptation,'SegmentBase') ?? _xmlChild(period,'SegmentBase');
    if (initialization==null && segmentBase!=null) {
      final init=_xmlChild(segmentBase,'Initialization');
      initialization=init?.getAttribute('sourceURL');
      byteRange ??=init?.getAttribute('range');
    }
    if (initialization!=null && initialization.contains(r'$')) return const _MediaProbeOutcome();
    if (initialization==null) {
      if (byteRange==null || !RegExp(r'^\d+-\d+$').hasMatch(byteRange)) return const _MediaProbeOutcome();
      return _validateRange(base,range:'bytes=$byteRange');
    }
    if (byteRange!=null && !RegExp(r'^\d+-\d+$').hasMatch(byteRange)) return const _MediaProbeOutcome();
    final initializationUri=base.resolve(initialization);
    if (response.realUri.scheme == 'https' && initializationUri.scheme != 'https') {
      return const _MediaProbeOutcome(
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
      );
    }
    return _validateRange(initializationUri,range:byteRange==null?'bytes=0-0':'bytes=$byteRange');
  }

  XmlElement? _xmlChild(XmlElement? parent,String name) {
    if (parent==null) return null;
    for (final child in parent.children.whereType<XmlElement>()) {
      if (child.name.local==name) return child;
    }
    return null;
  }

  Future<SourceHealthCheckResult> _checkStremio(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    if (source.engine.config['configurationRequired'] == true ||
        source.engine.config['needsConfiguration'] == true) {
      return _result(
        source,
        status: SourceHealthStatus.needsConfiguration,
        reason: SourceHealthReason.configurationRequired,
        watch: watch,
      );
    }

    final manifestUri = _stremioManifestUri(source.engine.endpoint);
    final manifestResponse = await _safeGet(manifestUri);
    final manifestStatus = manifestResponse.statusCode ?? 0;
    if (manifestStatus < 200 || manifestStatus >= 300) {
      final failure = _classifyResponse(manifestResponse);
      return _result(
        source,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final manifest = _decodeStremioObject(manifestResponse);
    if (manifest == null) {
      final blocked = _looksLikeCloudflare(
        manifestResponse.data,
        manifestResponse.headers,
        statusCode: manifestStatus,
      );
      final needsConfiguration =
          _isStremioConfigurationPage(manifestResponse);
      return _result(
        source,
        status: blocked
            ? SourceHealthStatus.temporarilyBlocked
            : needsConfiguration
            ? SourceHealthStatus.needsConfiguration
            : SourceHealthStatus.failed,
        reason: blocked
            ? SourceHealthReason.cloudflare
            : needsConfiguration
            ? SourceHealthReason.configurationRequired
            : SourceHealthReason.invalidResponse,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final rawResources = manifest['resources'];
    if (_nonEmptyString(manifest['id']) == null ||
        rawResources is! List ||
        rawResources.isEmpty ||
        rawResources.length > 64 ||
        rawResources.every((resource) => _stremioResourceName(resource) == null) ||
        (manifest.containsKey('types') && manifest['types'] is! List) ||
        (manifest.containsKey('idPrefixes') &&
            manifest['idPrefixes'] is! List) ||
        (manifest.containsKey('catalogs') && manifest['catalogs'] is! List) ||
        (manifest.containsKey('behaviorHints') &&
            manifest['behaviorHints'] is! Map)) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidResponse,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final behaviorHints = manifest['behaviorHints'];
    if (behaviorHints is Map &&
        behaviorHints['configurationRequired'] == true) {
      return _result(
        source,
        status: SourceHealthStatus.needsConfiguration,
        reason: SourceHealthReason.configurationRequired,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final rootTypes = _stringList(manifest['types'])
        .map((value) => value.toLowerCase())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
    final rootIdPrefixes = _stringList(manifest['idPrefixes'])
        .where((value) => value.isNotEmpty)
        .toList(growable: false);

    if (!_stremioSupportsResource(
      rawResources,
      'catalog',
      rootTypes: rootTypes,
      rootIdPrefixes: rootIdPrefixes,
    )) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    final rawCatalogs = manifest['catalogs'];
    if (rawCatalogs is! List || rawCatalogs.isEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    // Retain at most two optional-extra-free, resource-compatible
    // catalogues per category: a default and one bounded alternate.
    final catalogsByCategory = <String, List<Map<String, dynamic>>>{};
    for (final rawCatalog in rawCatalogs.whereType<Map>()) {
      final candidate = Map<String, dynamic>.from(rawCatalog);
      final catalogId = _nonEmptyString(candidate['id']);
      final catalogType = _nonEmptyString(candidate['type'])?.toLowerCase();
      if (catalogId == null ||
          catalogType == null ||
          !_stremioSupportsResource(
            rawResources,
            'catalog',
            type: catalogType,
            rootTypes: rootTypes,
            rootIdPrefixes: rootIdPrefixes,
          )) {
        continue;
      }
      final extra = candidate['extra'];
      final requiresExtra = extra is List && extra.any(
        (item) => item is Map && item['isRequired'] == true,
      );
      if (requiresExtra) continue;

      final category = _stremioCategoryName(catalogType);
      final candidates = catalogsByCategory.putIfAbsent(
        category,
        () => <Map<String, dynamic>>[],
      );
      if (candidates.length < 2) candidates.add(candidate);
    }

    if (catalogsByCategory.isEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: manifestStatus,
        watch: watch,
      );
    }

    // Prefer RAVEN23's core VOD lanes irrespective of upstream manifest
    // ordering. Fill any remaining slot from other distinct types in their
    // original declaration order; never exceed the three-category budget.
    const preferredCategoryOrder = <String>['movies', 'series', 'anime'];
    final orderedCategoryNames = <String>[
      ...preferredCategoryOrder.where(catalogsByCategory.containsKey),
      ...catalogsByCategory.keys.where(
        (category) => !preferredCategoryOrder.contains(category),
      ),
    ].take(3);

    final categoryResults = <SourceHealthCheckResult>[];
    for (final categoryName in orderedCategoryNames) {
      final categoryWatch = Stopwatch()..start();
      final result = await _checkStremioCategoryWithFallback(
        source,
        manifestUri: manifestUri,
        rawResources: rawResources,
        rootTypes: rootTypes,
        rootIdPrefixes: rootIdPrefixes,
        catalogs: catalogsByCategory[categoryName]!,
        categoryWatch: categoryWatch,
      );
      categoryResults.add(result);

      // Authentication/configuration and anti-bot blocks generally apply to
      // the whole add-on. Preserve the category evidence and stop there rather
      // than repeating requests against the same blocked service.
      if (result.status == SourceHealthStatus.needsConfiguration ||
          result.status == SourceHealthStatus.temporarilyBlocked ||
          result.reason == SourceHealthReason.unauthorized ||
          result.reason == SourceHealthReason.forbidden ||
          result.reason == SourceHealthReason.rateLimited ||
          result.reason == SourceHealthReason.cloudflare ||
          result.reason == SourceHealthReason.configurationRequired) {
        break;
      }
    }

    final categoryEvidence = <String, SourceHealthCategoryEvidence>{};
    for (final result in categoryResults) {
      categoryEvidence.addAll(result.categoryEvidence);
    }

    final firstResult = categoryResults.first;
    final sameOutcome = categoryResults.every(
      (result) =>
          result.status == firstResult.status &&
          result.reason == firstResult.reason,
    );
    final allHealthy = categoryResults.every(
      (result) => result.status == SourceHealthStatus.healthy,
    );
    final allReachable = categoryResults.every(
      (result) => result.status == SourceHealthStatus.reachable,
    );

    final aggregateStatus = allHealthy
        ? SourceHealthStatus.healthy
        : allReachable
        ? SourceHealthStatus.reachable
        : sameOutcome
        ? firstResult.status
        : SourceHealthStatus.partial;
    final aggregateReason = allHealthy
        ? SourceHealthReason.streamsExtracted
        : allReachable
        ? categoryResults.every(
                (result) =>
                    result.reason == SourceHealthReason.emptySearchResults,
              )
              ? SourceHealthReason.emptySearchResults
              : SourceHealthReason.endpointResponded
        : sameOutcome
        ? firstResult.reason
        : SourceHealthReason.partialCategoryFailure;

    final firstHttpFailure = categoryResults
        .map((result) => result.httpStatusCode)
        .firstWhere((value) => value != null, orElse: () => null);
    final totalResults = categoryResults.fold<int>(
      0,
      (total, result) => total + (result.resultCount ?? 0),
    );
    final totalStreams = categoryResults.fold<int>(
      0,
      (total, result) => total + result.extractedStreamCount,
    );

    return _result(
      source,
      status: aggregateStatus,
      reason: aggregateReason,
      resultCount: totalResults,
      extractedStreamCount: totalStreams,
      mediaTransportValidated: totalStreams > 0,
      httpStatusCode: firstHttpFailure,
      categoryEvidence: categoryEvidence,
      watch: watch,
    );
  }

  bool _isTerminalStremioResult(SourceHealthCheckResult result) =>
      result.status == SourceHealthStatus.needsConfiguration ||
      result.status == SourceHealthStatus.temporarilyBlocked ||
      result.reason == SourceHealthReason.unauthorized ||
      result.reason == SourceHealthReason.forbidden ||
      result.reason == SourceHealthReason.rateLimited ||
      result.reason == SourceHealthReason.cloudflare ||
      result.reason == SourceHealthReason.configurationRequired;

  bool _shouldTryAlternateStremioCatalog(SourceHealthCheckResult result) =>
      (result.status == SourceHealthStatus.reachable &&
          (result.reason == SourceHealthReason.emptySearchResults ||
              result.reason == SourceHealthReason.endpointResponded)) ||
      (result.status == SourceHealthStatus.failed &&
          result.reason == SourceHealthReason.pathNotFound);

  Future<SourceHealthCheckResult> _checkStremioCategoryWithFallback(
    SourceManifest source, {
    required Uri manifestUri,
    required List<dynamic> rawResources,
    required List<String> rootTypes,
    required List<String> rootIdPrefixes,
    required List<Map<String, dynamic>> catalogs,
    required Stopwatch categoryWatch,
  }) async {
    SourceHealthCheckResult? lastResult;
    final candidateCount = math.min(2, catalogs.length).toInt();
    for (var index = 0; index < candidateCount; index++) {
      // _checkStremioCatalog stops the category watch when it builds each
      // result. Resume it only when testing the one allowed alternate.
      if (index > 0) categoryWatch.start();
      final result = await _checkStremioCatalog(
        source,
        manifestUri: manifestUri,
        rawResources: rawResources,
        rootTypes: rootTypes,
        rootIdPrefixes: rootIdPrefixes,
        catalog: catalogs[index],
        categoryWatch: categoryWatch,
      );
      lastResult = result;
      if (index + 1 >= candidateCount ||
          _isTerminalStremioResult(result) ||
          !_shouldTryAlternateStremioCatalog(result)) {
        return result;
      }
    }
    return lastResult!;
  }

  Future<SourceHealthCheckResult> _checkStremioCatalog(
    SourceManifest source, {
    required Uri manifestUri,
    required List<dynamic> rawResources,
    required List<String> rootTypes,
    required List<String> rootIdPrefixes,
    required Map<String, dynamic> catalog,
    required Stopwatch categoryWatch,
  }) async {
    final catalogId = _nonEmptyString(catalog['id']);
    final catalogType = _nonEmptyString(catalog['type'])?.toLowerCase();
    if (catalogId == null || catalogType == null) {
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: 'unknown',
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidResponse,
      );
    }
    final category = _stremioCategoryName(catalogType);
    final catalogUri = _stremioResourceUri(
      manifestUri,
      <String>['catalog', catalogType, catalogId + '.json'],
    );

    late final Response<String> catalogResponse;
    try {
      catalogResponse = await _safeGet(catalogUri);
    } catch (error) {
      final failure = _classifyError(error);
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: failure.httpStatusCode,
      );
    }

    final catalogStatus = catalogResponse.statusCode ?? 0;
    if (catalogStatus < 200 || catalogStatus >= 300) {
      final failure = _classifyResponse(catalogResponse);
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: failure.status,
        reason: failure.reason,
        httpStatusCode: catalogStatus,
      );
    }

    final catalogPayload = _decodeStremioObject(catalogResponse);
    final rawMetas = catalogPayload?['metas'];
    if (rawMetas is! List) {
      final blocked = _looksLikeCloudflare(
        catalogResponse.data,
        catalogResponse.headers,
        statusCode: catalogStatus,
      );
      final needsConfiguration =
          _isStremioConfigurationPage(catalogResponse);
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: blocked
            ? SourceHealthStatus.temporarilyBlocked
            : needsConfiguration
            ? SourceHealthStatus.needsConfiguration
            : SourceHealthStatus.failed,
        reason: blocked
            ? SourceHealthReason.cloudflare
            : needsConfiguration
            ? SourceHealthReason.configurationRequired
            : SourceHealthReason.invalidResponse,
        httpStatusCode: catalogStatus,
      );
    }
    if (rawMetas.isEmpty) {
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.emptySearchResults,
        httpStatusCode: catalogStatus,
      );
    }

    final sampleMetas = <Map<String, dynamic>>[];
    for (final rawMeta in rawMetas.whereType<Map>()) {
      final candidate = Map<String, dynamic>.from(rawMeta);
      final metaId = _nonEmptyString(candidate['id']);
      final metaType =
          (_nonEmptyString(candidate['type']) ?? catalogType).toLowerCase();
      if (metaId == null || metaType != catalogType) continue;
      candidate['type'] = metaType;
      if (!_stremioSupportsResource(
        rawResources,
        'stream',
        type: metaType,
        id: metaId,
        rootTypes: rootTypes,
        rootIdPrefixes: rootIdPrefixes,
        requireType: true,
      )) {
        continue;
      }
      sampleMetas.add(candidate);
      if (sampleMetas.length >= 2) break;
    }

    if (sampleMetas.isEmpty) {
      final hasUsableMeta = rawMetas.whereType<Map>().any(
        (item) => _nonEmptyString(item['id']) != null,
      );
      return _stremioCategoryResult(
        source,
        watch: categoryWatch,
        category: category,
        resultCount: rawMetas.length,
        status: hasUsableMeta
            ? SourceHealthStatus.reachable
            : SourceHealthStatus.failed,
        reason: hasUsableMeta
            ? SourceHealthReason.endpointResponded
            : SourceHealthReason.invalidResponse,
        httpStatusCode: catalogStatus,
      );
    }

    _MediaProbeOutcome? bestFailure;
    // Count distinct direct transport URLs across all selected metadata
    // entries, not just one URL per metadata response.
    final sampledStreamUrls = <String>{};
    var transportAttempts = 0;
    var lastStreamStatus = catalogStatus;

    for (final sampleMeta in sampleMetas) {
      final metaId = _nonEmptyString(sampleMeta['id'])!;
      final metaType = _nonEmptyString(sampleMeta['type'])!;
      final streamUri = _stremioResourceUri(
        manifestUri,
        <String>['stream', metaType, metaId + '.json'],
      );

      late final Response<String> streamResponse;
      try {
        streamResponse = await _safeGet(streamUri);
      } catch (error) {
        final failure = _classifyError(error);
        final outcome = _MediaProbeOutcome(
          status: failure.status,
          reason: failure.reason,
          httpStatusCode: failure.httpStatusCode,
        );
        if (_isTerminalStremioFailure(outcome)) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            status: outcome.status,
            reason: outcome.reason,
            httpStatusCode: outcome.httpStatusCode,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      lastStreamStatus = streamResponse.statusCode ?? 0;
      if (lastStreamStatus < 200 || lastStreamStatus >= 300) {
        final failure = _classifyResponse(streamResponse);
        final outcome = _MediaProbeOutcome(
          status: failure.status,
          reason: failure.reason,
          httpStatusCode: lastStreamStatus,
        );
        if (_isTerminalStremioFailure(outcome)) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            status: outcome.status,
            reason: outcome.reason,
            httpStatusCode: outcome.httpStatusCode,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      final streamPayload = _decodeStremioObject(streamResponse);
      final rawStreams = streamPayload?['streams'];
      if (rawStreams is! List) {
        final blocked = _looksLikeCloudflare(
          streamResponse.data,
          streamResponse.headers,
          statusCode: lastStreamStatus,
        );
        final needsConfiguration =
            _isStremioConfigurationPage(streamResponse);
        final outcome = _MediaProbeOutcome(
          status: blocked
              ? SourceHealthStatus.temporarilyBlocked
              : needsConfiguration
              ? SourceHealthStatus.needsConfiguration
              : SourceHealthStatus.failed,
          reason: blocked
              ? SourceHealthReason.cloudflare
              : needsConfiguration
              ? SourceHealthReason.configurationRequired
              : SourceHealthReason.invalidResponse,
          httpStatusCode: lastStreamStatus,
        );
        if (_isTerminalStremioFailure(outcome)) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            status: outcome.status,
            reason: outcome.reason,
            httpStatusCode: outcome.httpStatusCode,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      final sampleUrls = <String>[];
      final remainingAttempts = 2 - transportAttempts;
      for (final raw in rawStreams.whereType<Map>()) {
        final url = _nonEmptyString(raw['url']);
        if (url == null) continue;
        final parsed = Uri.tryParse(url);
        if (parsed == null ||
            (parsed.scheme != 'https' && parsed.scheme != 'http') ||
            parsed.host.isEmpty ||
            parsed.userInfo.isNotEmpty) {
          continue;
        }
        if (!sampledStreamUrls.add(url)) continue;
        sampleUrls.add(url);
        if (sampleUrls.length >= remainingAttempts) break;
      }
      if (sampleUrls.isEmpty) {
        const outcome = _MediaProbeOutcome(
          status: SourceHealthStatus.partial,
          reason: SourceHealthReason.streamExtractionFailed,
        );
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        continue;
      }

      // Phase86: the existing two-transport-candidate ceiling is shared by
      // all direct URLs and metadata entries in this category.
      for (final sampleUrl in sampleUrls) {
        transportAttempts++;
        final outcome = await _validateMediaStream(sampleUrl);
        if (outcome.validated) {
          return _stremioCategoryResult(
            source,
            watch: categoryWatch,
            category: category,
            resultCount: rawMetas.length,
            streamCount: 1,
            status: SourceHealthStatus.healthy,
            reason: SourceHealthReason.streamsExtracted,
            httpStatusCode: lastStreamStatus,
          );
        }
        if (bestFailure == null ||
            _mediaFailurePriority(outcome) > _mediaFailurePriority(bestFailure)) {
          bestFailure = outcome;
        }
        if (transportAttempts >= 2) break;
      }
      if (transportAttempts >= 2) break;
    }

    final resultStatus = bestFailure?.status ?? SourceHealthStatus.partial;
    final resultReason =
        bestFailure?.reason ?? SourceHealthReason.streamExtractionFailed;
    return _stremioCategoryResult(
      source,
      watch: categoryWatch,
      category: category,
      resultCount: rawMetas.length,
      streamCount: 0,
      status: resultStatus,
      reason: resultReason,
      httpStatusCode: bestFailure?.httpStatusCode ?? lastStreamStatus,
    );
  }

  bool _isTerminalStremioFailure(_MediaProbeOutcome outcome) =>
      outcome.status == SourceHealthStatus.needsConfiguration ||
      outcome.status == SourceHealthStatus.temporarilyBlocked ||
      outcome.reason == SourceHealthReason.unauthorized ||
      outcome.reason == SourceHealthReason.forbidden ||
      outcome.reason == SourceHealthReason.rateLimited ||
      outcome.reason == SourceHealthReason.cloudflare ||
      outcome.reason == SourceHealthReason.configurationRequired;

  bool _isStremioConfigurationPage(Response<String> response) {
    final finalPath = response.realUri.pathSegments
        .map((segment) => segment.toLowerCase())
        .toList(growable: false);
    final contentType =
        response.headers.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
    return finalPath.isNotEmpty &&
        finalPath.last == 'configure' &&
        contentType.contains('text/html');
  }

  Map<String, dynamic>? _decodeStremioObject(Response<String> response) {
    final body = response.data ?? '';
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  String? _stremioResourceName(dynamic resource) {
    if (resource is String) return _nonEmptyString(resource)?.toLowerCase();
    if (resource is! Map ||
        (resource.containsKey('types') && resource['types'] is! List) ||
        (resource.containsKey('idPrefixes') &&
            resource['idPrefixes'] is! List)) {
      return null;
    }
    return _nonEmptyString(resource['name'])?.toLowerCase();
  }

  bool _stremioSupportsResource(
    List<dynamic> resources,
    String resourceName, {
    String? type,
    String? id,
    List<String> rootTypes = const <String>[],
    List<String> rootIdPrefixes = const <String>[],
    bool requireType = false,
  }) {
    for (final resource in resources) {
      if (_stremioResourceName(resource) != resourceName) continue;

      var supportedTypes = rootTypes;
      List<String>? acceptedPrefixes = resource is String
          ? rootIdPrefixes
          : null;
      if (resource is Map) {
        final rawTypes = resource['types'];
        if (resource.containsKey('types')) {
          supportedTypes = _stringList(rawTypes)
              .map((value) => value.toLowerCase())
              .where((value) => value.isNotEmpty)
              .toList(growable: false);
        }
        final rawPrefixes = resource['idPrefixes'];
        if (resource.containsKey('idPrefixes')) {
          acceptedPrefixes = _stringList(rawPrefixes)
              .where((value) => value.isNotEmpty)
              .toList(growable: false);
        }
      }

      if (type != null) {
        if (supportedTypes.isNotEmpty && !supportedTypes.contains(type)) {
          continue;
        }
        if (requireType && supportedTypes.isEmpty) continue;
      }
      if (id != null &&
          acceptedPrefixes != null &&
          acceptedPrefixes.isNotEmpty &&
          !acceptedPrefixes.any((prefix) => id.startsWith(prefix))) {
        continue;
      }
      return true;
    }
    return false;
  }

  String _stremioCategoryName(String type) => switch (type.toLowerCase()) {
    'movie' || 'movies' => 'movies',
    'series' || 'tv' => 'series',
    'anime' => 'anime',
    _ => type.toLowerCase(),
  };

  Uri _stremioResourceUri(Uri manifestUri, List<String> resourceSegments) {
    final baseSegments = manifestUri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (baseSegments.isNotEmpty &&
        baseSegments.last.toLowerCase() == 'manifest.json') {
      baseSegments.removeLast();
    }
    return manifestUri.replace(
      pathSegments: <String>[...baseSegments, ...resourceSegments],
      fragment: '',
    );
  }

  SourceHealthCheckResult _stremioCategoryResult(
    SourceManifest source, {
    required Stopwatch watch,
    required String category,
    required SourceHealthStatus status,
    required SourceHealthReason reason,
    int resultCount = 0,
    int streamCount = 0,
    int? httpStatusCode,
  }) {
    final evidence = SourceHealthCategoryEvidence(
      category: category,
      resultCount: resultCount,
      streamCount: streamCount,
      elapsedMs: watch.elapsed.inMilliseconds,
      status: status,
      reason: reason,
      httpStatusCode: httpStatusCode,
      mediaTransportValidated: status == SourceHealthStatus.healthy && streamCount > 0,
    );
    return _result(
      source,
      status: status,
      reason: reason,
      watch: watch,
      resultCount: resultCount,
      extractedStreamCount: streamCount,
      httpStatusCode: httpStatusCode,
      mediaTransportValidated: status == SourceHealthStatus.healthy && streamCount > 0,
      categoryEvidence: <String, SourceHealthCategoryEvidence>{
        category: evidence,
      },
    );
  }

  Future<SourceHealthCheckResult> _checkVidkingDirect(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    final route = source.engine.endpoint.trim().replaceAll('\\', '/');
    final routeUri = Uri.tryParse(route);
    if (route.isEmpty ||
        routeUri == null ||
        routeUri.hasScheme ||
        routeUri.hasAuthority ||
        route.startsWith('/') ||
        routeUri.pathSegments.any(
          (segment) => segment == '.' || segment == '..',
        )) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
        watch: watch,
      );
    }
    // VidKing resolves streams only after receiving a TMDB media ID and seed.
    // Its seed endpoint can still confirm API reachability without selecting
    // any particular film or series. A 400/422 is expected without mediaId.
    final response = await _safeGet(
      Uri.parse('https://api.speedracelight.com/seed'),
      headers: const <String, String>{
        'Referer': 'https://www.vidking.net/',
        'Origin': 'https://www.vidking.net',
        'Cache-Control': 'no-cache, no-store, must-revalidate',
        'Pragma': 'no-cache',
      },
    );
    final statusCode = response.statusCode ?? 0;
    if (_looksLikeCloudflare(
      response.data,
      response.headers,
      statusCode: statusCode,
    )) {
      return _result(
        source,
        status: SourceHealthStatus.temporarilyBlocked,
        reason: SourceHealthReason.cloudflare,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    if (statusCode >= 200 && statusCode < 300) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    if (statusCode == 400 || statusCode == 422) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.apiRequiresMedia,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    final failure = _classifyResponse(response);
    return _result(
      source,
      status: failure.status,
      reason: failure.reason,
      httpStatusCode: statusCode,
      watch: watch,
    );
  }

  Future<SourceHealthCheckResult> _checkWebEmbed(
    SourceManifest source,
    Stopwatch watch,
  ) async {
    final candidate =
        source.homepage ?? source.engine.movieUrl ?? source.engine.tvUrl ?? '';
    final parsed = Uri.tryParse(candidate);
    if (parsed == null || parsed.host.isEmpty || parsed.userInfo.isNotEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
        watch: watch,
      );
    }
    final uri = Uri(
      scheme: parsed.scheme,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
    );
    return _checkWebsite(source, uri.toString(), watch);
  }

  String _originUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return rawUrl;
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    ).toString();
  }

  Future<SourceHealthCheckResult> _checkWebsite(
    SourceManifest source,
    String rawUrl,
    Stopwatch watch,
  ) async {
    final parsed = Uri.tryParse(rawUrl);
    if (parsed == null ||
        (parsed.scheme != 'https' && parsed.scheme != 'http') ||
        parsed.host.isEmpty) {
      return _result(
        source,
        status: SourceHealthStatus.failed,
        reason: SourceHealthReason.invalidEndpoint,
        watch: watch,
      );
    }
    var response = await _safeHead(parsed);
    var statusCode = response.statusCode ?? 0;
    // Some origins intentionally do not implement HEAD. Fall back to a bounded
    // GET only for those explicit method-not-supported responses.
    if (statusCode == 405 || statusCode == 501) {
      response = await _safeGet(parsed);
      statusCode = response.statusCode ?? 0;
    }
    if (_looksLikeCloudflare(
      response.data,
      response.headers,
      statusCode: statusCode,
    )) {
      return _result(
        source,
        status: SourceHealthStatus.temporarilyBlocked,
        reason: SourceHealthReason.cloudflare,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    if (statusCode >= 200 && statusCode < 400) {
      return _result(
        source,
        status: SourceHealthStatus.reachable,
        reason: SourceHealthReason.endpointResponded,
        httpStatusCode: statusCode,
        watch: watch,
      );
    }
    final failure = _classifyResponse(response);
    return _result(
      source,
      status: failure.status,
      reason: failure.reason,
      httpStatusCode: statusCode,
      watch: watch,
    );
  }


  Future<Response<ResponseBody>> _requestWithRetry(
    Uri uri, {
    required String method,
    required Map<String, String> headers,
  }) async {
    final cancelToken = _activeCancelToken;
    final maxRetries = _limits.maxTransientRetries.clamp(0, 1).toInt();
    for (var attempt = 0; ; attempt++) {
      _throwIfProbeCancelled();
      final response = await _requestBudget.withPermit(
        uri.host,
        cancelToken,
        () => _dio.request<ResponseBody>(
          uri.toString(),
          options: Options(
            method: method,
            headers: headers,
            responseType: ResponseType.stream,
            validateStatus: (_) => true,
            followRedirects: false,
            maxRedirects: 0,
            receiveTimeout: const Duration(seconds: 12),
          ),
          cancelToken: cancelToken,
        ),
      );
      final statusCode = response.statusCode ?? 0;
      final shouldRetry =
          const <int>{429, 502, 503, 504}.contains(statusCode) &&
          attempt < maxRetries &&
          !_looksLikeCloudflare(
            null,
            response.headers,
            statusCode: statusCode,
          );
      if (!shouldRetry) return response;

      final delay = _transientRetryDelay(
        response.headers.value('retry-after'),
      );
      if (delay == null) return response;
      await _cancelResponseBody(response.data);
      await _waitForRetry(delay, cancelToken);
    }
  }

  Duration? _transientRetryDelay(String? rawRetryAfter) {
    final raw = rawRetryAfter?.trim();
    Duration delay;
    if (raw == null || raw.isEmpty) {
      delay = _limits.fallbackRetryDelay;
    } else {
      final seconds = int.tryParse(raw);
      if (seconds != null) {
        if (seconds < 0) return _limits.fallbackRetryDelay;
        delay = Duration(seconds: seconds);
      } else {
        try {
          delay = HttpDate.parse(raw).difference(DateTime.now());
        } on FormatException {
          delay = _limits.fallbackRetryDelay;
        }
      }
    }
    if (delay.isNegative) delay = Duration.zero;
    if (delay > _limits.maxRetryAfterDelay) return null;
    return delay;
  }

  Future<void> _waitForRetry(
    Duration delay,
    CancelToken? cancelToken,
  ) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const _SourceHealthProbeCancelled();
    }
    final timer = Future<void>.delayed(delay);
    if (cancelToken == null) {
      await timer;
      return;
    }
    await Future.any<void>(<Future<void>>[
      timer,
      cancelToken.whenCancel.then<void>(
        (_) => throw const _SourceHealthProbeCancelled(),
      ),
    ]);
    _throwIfProbeCancelled();
  }

  Future<Response<String>> _safeGet(
    Uri initialUri, {
    Map<String, String> headers = const <String, String>{},
  }) => _safeRequest(initialUri, method: 'GET', headers: headers);

  Future<Response<String>> _safeHead(Uri initialUri) =>
      _safeRequest(initialUri, method: 'HEAD');

  Future<Response<String>> _safeRequest(
    Uri initialUri, {
    required String method,
    Map<String, String> headers = const <String, String>{},
  }) async {
    var currentUri = await _hostPolicy.validate(initialUri.toString());
    for (var redirect = 0; ; redirect++) {
      // Stream every response and enforce the limit while reading it. Dio 5.x
      // does not expose BaseOptions.maxContentLength; a streamed cap prevents
      // a misconfigured provider from allocating an unbounded response body.
      final streamedResponse = await _requestWithRetry(
        currentUri,
        method: method,
        headers: headers,
      );
      final statusCode = streamedResponse.statusCode ?? 0;
      final location = streamedResponse.headers.value('location');
      if (statusCode >= 300 && statusCode < 400 && location != null) {
        // Redirect bodies are not needed. Cancel the stream before following
        // the next, separately validated URL.
        await _cancelResponseBody(streamedResponse.data);
        if (redirect >= _hostPolicy.maxRedirects) {
          throw const FormatException('Provider exceeded the redirect limit.');
        }
        final nextUri = await _hostPolicy.validate(
          currentUri.resolve(location).toString(),
        );
        if (currentUri.scheme == 'https' && nextUri.scheme != 'https') {
          throw const FormatException('Provider attempted an HTTPS downgrade.');
        }
        currentUri = nextUri;
        continue;
      }

      final isRangeRequest=headers.keys.any((key)=>key.toLowerCase()=='range');
      if (isRangeRequest && statusCode==200) {
        final prefix=<int>[];
        final body=streamedResponse.data;
        if (body!=null) {
          final iterator=StreamIterator<Uint8List>(body.stream.timeout(const Duration(seconds:12)));
          try {
            while(prefix.length<4096 && await iterator.moveNext()) {
              prefix.addAll(iterator.current.take(4096-prefix.length));
            }
          } finally { await iterator.cancel(); }
        }
        return Response<String>(
          data:utf8.decode(prefix,allowMalformed:true),headers:streamedResponse.headers,
          requestOptions:streamedResponse.requestOptions,statusCode:streamedResponse.statusCode,
          statusMessage:streamedResponse.statusMessage,
        );
      }
      final declaredLength = int.tryParse(
        streamedResponse.headers.value('content-length') ?? '',
      );
      if (declaredLength != null && declaredLength > _maxProbeResponseBytes) {
        await _cancelResponseBody(streamedResponse.data);
        throw const FormatException(
          'maxContentLength exceeded (512 KiB health-check response limit).',
        );
      }

      final responseBytes = <int>[];
      final responseBody = streamedResponse.data;
      if (responseBody != null) {
        await for (final chunk in responseBody.stream.timeout(
          const Duration(seconds: 12),
        )) {
          if (responseBytes.length + chunk.length > _maxProbeResponseBytes) {
            throw const FormatException(
              'maxContentLength exceeded (512 KiB health-check response limit).',
            );
          }
          responseBytes.addAll(chunk);
        }
      }

      return Response<String>(
        data: utf8.decode(responseBytes, allowMalformed: true),
        headers: streamedResponse.headers,
        requestOptions: streamedResponse.requestOptions,
        statusCode: streamedResponse.statusCode,
        statusMessage: streamedResponse.statusMessage,
      );
    }
  }

  Future<void> _cancelResponseBody(ResponseBody? body) async {
    if (body == null) return;
    await body.stream.listen(null).cancel();
  }

  Uri _stremioManifestUri(String endpoint) {
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Stremio manifest endpoint is invalid.');
    }
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isNotEmpty && segments.last.toLowerCase() == 'manifest.json') {
      segments.removeLast();
    }
    return uri.replace(
      pathSegments: <String>[...segments, 'manifest.json'],
      fragment: '',
    );
  }

  Future<List<SourceHealthCheckResult>> checkMihonSources({
    List<MihonSourceInfo>? sources,
    void Function(int completed, int total)? onProgress,
    void Function(MihonSourceInfo source, SourceHealthCheckResult result)?
    onResult,
  }) async {
    final installedSources = sources ?? await _mihonRuntime.listSources();
    if (installedSources.isEmpty) return const <SourceHealthCheckResult>[];
    final results = List<SourceHealthCheckResult?>.filled(
      installedSources.length,
      null,
    );
    var next = 0;
    var completed = 0;
    final workerCount = math.min(3, installedSources.length).toInt();

    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= installedSources.length) return;
        final source = installedSources[index];
        final result = await checkMihonSource(source);
        results[index] = result;
        onResult?.call(source, result);
        completed++;
        onProgress?.call(completed, installedSources.length);
      }
    }

    await Future.wait(
      List<Future<void>>.generate(workerCount, (_) => worker()),
    );
    return results.whereType<SourceHealthCheckResult>().toList(growable: false);
  }

  Future<SourceHealthCheckResult> checkMihonSource(
    MihonSourceInfo source,
  ) async {
    final watch = Stopwatch()..start();
    try {
      final matches = await _mihonRuntime
          .search(source.id, 'M', page: 1)
          .timeout(const Duration(seconds: 20));
      watch.stop();
      return SourceHealthCheckResult(
        id: source.id.toString(),
        name: source.name,
        engineLabel: 'Mihon · ${source.lang}',
        status: SourceHealthStatus.reachable,
        reason: matches.isEmpty
            ? SourceHealthReason.emptySearchResults
            : SourceHealthReason.searchResponded,
        elapsed: watch.elapsed,
        resultCount: matches.length,
        mihonSource: source,
      );
    } catch (error) {
      watch.stop();
      final failure = _classifyError(error);
      return SourceHealthCheckResult(
        id: source.id.toString(),
        name: source.name,
        engineLabel: 'Mihon · ${source.lang}',
        status: failure.status,
        reason: failure.reason,
        elapsed: watch.elapsed,
        httpStatusCode: failure.httpStatusCode,
        mihonSource: source,
      );
    }
  }

  SourceHealthCheckResult _result(
    SourceManifest source, {
    required SourceHealthStatus status,
    required SourceHealthReason reason,
    required Stopwatch watch,
    int? resultCount,
    int? httpStatusCode,
    bool mediaTransportValidated = false,
    int extractedStreamCount = 0,
    List<String> qualityLabels = const <String>[],
    List<String> containerLabels = const <String>[],
    List<String> audioKinds = const <String>[],
    int subtitleTrackCount = 0,
    Map<String, SourceHealthCategoryEvidence> categoryEvidence =
        const <String, SourceHealthCategoryEvidence>{},
  }) {
    watch.stop();
    return SourceHealthCheckResult(
      id: source.stableKey,
      name: source.name,
      engineLabel: source.engine.rawType,
      status: status,
      reason: reason,
      elapsed: watch.elapsed,
      resultCount: resultCount,
      httpStatusCode: httpStatusCode,
      mediaTransportValidated: mediaTransportValidated,
      extractedStreamCount: extractedStreamCount,
      qualityLabels: qualityLabels,
      containerLabels: containerLabels,
      audioKinds: audioKinds,
      subtitleTrackCount: subtitleTrackCount,
      categoryEvidence: categoryEvidence,
      videoSource: source,
    );
  }

  _HealthFailure _classifyResponse(Response<String> response) {
    final statusCode = response.statusCode ?? 0;
    if (_looksLikeCloudflare(
      response.data,
      response.headers,
      statusCode: statusCode,
    )) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.cloudflare,
      );
    }
    return _classifyHttpStatus(statusCode);
  }

  bool _looksLikeCloudflare(
    Object? body,
    Headers? headers, {
    required int statusCode,
  }) {
    final text = body is String
        ? body.toLowerCase()
        : body?.toString().toLowerCase() ?? '';
    final server = headers?.value('server')?.toLowerCase() ?? '';
    final mitigation = headers?.value('cf-mitigated')?.toLowerCase() ?? '';
    if (mitigation.contains('challenge')) return true;
    if ((statusCode == 403 || statusCode == 429 || statusCode == 503) &&
        (server.contains('cloudflare') || headers?.value('cf-ray') != null)) {
      return true;
    }
    return text.contains('cf-browser-verification') ||
        text.contains('cf-challenge') ||
        text.contains('cloudflare ray id') ||
        text.contains('checking your browser') ||
        text.contains('attention required! | cloudflare') ||
        text.contains('cf_chl_') ||
        text.contains('just a moment...');
  }

  _HealthFailure _classifyError(Object error) {
    if (error is PlatformException) {
      if (error.code.toUpperCase() == 'CLOUDFLARE') {
        return const _HealthFailure(
          SourceHealthStatus.temporarilyBlocked,
          SourceHealthReason.cloudflare,
        );
      }
      if (error.code.toUpperCase() == 'NO_SOURCE') {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.sourceMissing,
        );
      }
    }

    if (error is DioException) {
      if (_looksLikeCloudflare(
        error.response?.data,
        error.response?.headers,
        statusCode: error.response?.statusCode ?? 0,
      )) {
        return const _HealthFailure(
          SourceHealthStatus.temporarilyBlocked,
          SourceHealthReason.cloudflare,
        );
      }
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return const _HealthFailure(
            SourceHealthStatus.failed,
            SourceHealthReason.timeout,
          );
        case DioExceptionType.badCertificate:
          return const _HealthFailure(
            SourceHealthStatus.failed,
            SourceHealthReason.tlsFailure,
          );
        case DioExceptionType.connectionError:
          return _networkFailure(error.message ?? '');
        case DioExceptionType.unknown:
          if (error.error is SocketException) {
            return _networkFailure(error.toString());
          }
          return _messageFailure(error.toString());
        case DioExceptionType.badResponse:
          final status = error.response?.statusCode ?? 0;
          return _classifyHttpStatus(status);
        case DioExceptionType.cancel:
          return const _HealthFailure(
            SourceHealthStatus.failed,
            SourceHealthReason.unknown,
          );
      }
    }
    if (error is SocketException) return _networkFailure(error.message);
    if (error is TimeoutException) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.timeout,
      );
    }
    if (error is FormatException) {
      final message = error.message.toLowerCase();
      if (message.contains('maxcontentlength') ||
          message.contains('maximum content length') ||
          message.contains('content-length exceeded')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.invalidResponse,
        );
      }
      if (message.contains('timeout') || message.contains('timed out')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.timeout,
        );
      }
      if (message.contains('dns')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.dnsFailure,
        );
      }
      if (message.contains('url') ||
          message.contains('endpoint') ||
          message.contains('private') ||
          message.contains('reserved network') ||
          message.contains('redirect') ||
          message.contains('https downgrade') ||
          message.contains('host must') ||
          message.contains('scheme')) {
        return const _HealthFailure(
          SourceHealthStatus.failed,
          SourceHealthReason.invalidEndpoint,
        );
      }
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.invalidResponse,
      );
    }
    return _messageFailure(error.toString());
  }

  _HealthFailure _messageFailure(String raw) {
    final message = raw.toLowerCase();
    if (message.contains('unknownhostexception') ||
        message.contains('failed host lookup') ||
        message.contains('name or service not known') ||
        message.contains('no address associated with hostname')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.dnsFailure,
      );
    }
    if (message.contains('sockettimeoutexception') ||
        message.contains('timed out') ||
        message.contains('timeout')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.timeout,
      );
    }
    if (message.contains('sslhandshakeexception') ||
        message.contains('certificate') ||
        message.contains('certpath') ||
        message.contains('trust anchor') ||
        message.contains('certificate verify failed') ||
        message.contains('handshake exception')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.tlsFailure,
      );
    }
    if (message.contains('http error 401') || message.contains('401')) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.unauthorized,
        httpStatusCode: 401,
      );
    }
    if (message.contains('http error 403') || message.contains('403')) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.forbidden,
        httpStatusCode: 403,
      );
    }
    if (message.contains('http error 404') || message.contains('404')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.pathNotFound,
        httpStatusCode: 404,
      );
    }
    if (message.contains('http error 429') || message.contains('429')) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.rateLimited,
        httpStatusCode: 429,
      );
    }
    if (message.contains('http error 5') ||
        message.contains('internal server error') ||
        message.contains('bad gateway') ||
        message.contains('service unavailable')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.serverError,
      );
    }
    if (message.contains('maxcontentlength') ||
        message.contains('maximum content length') ||
        message.contains('content-length exceeded')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.invalidResponse,
      );
    }
    if (message.contains('cloudflare')) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.cloudflare,
      );
    }
    if (message.contains('configure required') ||
        message.contains('requires setup') ||
        message.contains('configuration required')) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.configurationRequired,
      );
    }
    if (message.contains('no_source') ||
        (message.contains('source ') && message.contains(' not found'))) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.sourceMissing,
      );
    }
    if (message.contains('unsupportedoperationexception') ||
        message.contains('nosuchmethoderror') ||
        message.contains('abstractmethoderror') ||
        message.contains('noclassdeffounderror') ||
        message.contains('classnotfoundexception')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.extensionFailure,
      );
    }
    if (message.contains('connectexception') ||
        message.contains('connection refused') ||
        message.contains('no route to host') ||
        message.contains('network is unreachable') ||
        message.contains('failed to connect')) {
      return _networkFailure(message);
    }
    return const _HealthFailure(
      SourceHealthStatus.failed,
      SourceHealthReason.unknown,
    );
  }

  _HealthFailure _networkFailure(String message) {
    final lower = message.toLowerCase();
    if (lower.contains('failed host lookup') ||
        lower.contains('name or service not known') ||
        lower.contains('no address associated with hostname') ||
        lower.contains('unknownhost')) {
      return const _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.dnsFailure,
      );
    }
    return const _HealthFailure(
      SourceHealthStatus.failed,
      SourceHealthReason.networkUnavailable,
    );
  }

  _HealthFailure _classifyHttpStatus(int statusCode) {
    if (statusCode == 401) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.unauthorized,
        httpStatusCode: 401,
      );
    }
    if (statusCode == 403) {
      return const _HealthFailure(
        SourceHealthStatus.needsConfiguration,
        SourceHealthReason.forbidden,
        httpStatusCode: 403,
      );
    }
    if (statusCode == 429) {
      return const _HealthFailure(
        SourceHealthStatus.temporarilyBlocked,
        SourceHealthReason.rateLimited,
        httpStatusCode: 429,
      );
    }
    if (statusCode == 404 || statusCode == 410) {
      return _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.pathNotFound,
        httpStatusCode: statusCode,
      );
    }
    if (statusCode >= 500) {
      return _HealthFailure(
        SourceHealthStatus.failed,
        SourceHealthReason.serverError,
        httpStatusCode: statusCode,
      );
    }
    return _HealthFailure(
      SourceHealthStatus.failed,
      SourceHealthReason.invalidResponse,
      httpStatusCode: statusCode > 0 ? statusCode : null,
    );
  }
}

class _HealthFailure {
  const _HealthFailure(this.status, this.reason, {this.httpStatusCode});

  final SourceHealthStatus status;
  final SourceHealthReason reason;
  final int? httpStatusCode;
}


class _MediaValidationSummary {
  const _MediaValidationSummary({this.validatedStreams=const <UnifiedStreamOption>[],this.failure});
  final List<UnifiedStreamOption> validatedStreams;
  final _MediaProbeOutcome? failure;
}
class _MediaProbeOutcome {
  const _MediaProbeOutcome({
    this.status = SourceHealthStatus.partial,
    this.reason = SourceHealthReason.streamExtractionFailed,
    this.httpStatusCode,
  }) : validated = false;

  const _MediaProbeOutcome.validated()
      : validated = true,
        status = SourceHealthStatus.healthy,
        reason = SourceHealthReason.streamsExtracted,
        httpStatusCode = null;
  final bool validated;
  final SourceHealthStatus status;
  final SourceHealthReason reason;
  final int? httpStatusCode;
}

class _SourceHealthProbeCancelled implements Exception {
  const _SourceHealthProbeCancelled();
}

class _ProbePermitWaiter {
  final Completer<void> completer = Completer<void>();
  bool granted = false;
}

class _ProbeSemaphore {
  _ProbeSemaphore(int limit) : _limit = limit < 1 ? 1 : limit;

  final int _limit;
  int _active = 0;
  final List<_ProbePermitWaiter> _waiters = <_ProbePermitWaiter>[];

  bool get isIdle => _active == 0 && _waiters.isEmpty;

  Future<void> acquire(CancelToken? cancelToken) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const _SourceHealthProbeCancelled();
    }
    if (_active < _limit) {
      _active++;
      return;
    }

    final waiter = _ProbePermitWaiter();
    _waiters.add(waiter);
    try {
      if (cancelToken == null) {
        await waiter.completer.future;
      } else {
        await Future.any<void>(<Future<void>>[
          waiter.completer.future,
          cancelToken.whenCancel.then<void>(
            (_) => throw const _SourceHealthProbeCancelled(),
          ),
        ]);
      }
      if (cancelToken?.isCancelled ?? false) {
        throw const _SourceHealthProbeCancelled();
      }
    } catch (_) {
      if (waiter.granted) {
        release();
      } else {
        _waiters.remove(waiter);
      }
      rethrow;
    }
  }

  void release() {
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeAt(0);
      if (waiter.completer.isCompleted) continue;
      waiter.granted = true;
      waiter.completer.complete();
      return;
    }
    _active = (_active - 1).clamp(0, _limit).toInt();
  }
}

class _HostProbeBudgetEntry {
  _HostProbeBudgetEntry(int limit) : semaphore = _ProbeSemaphore(limit);

  final _ProbeSemaphore semaphore;
  int users = 0;
}

class _SourceHealthRequestBudget {
  _SourceHealthRequestBudget({
    required int globalLimit,
    required int perHostLimit,
  }) : _global = _ProbeSemaphore(globalLimit),
       _perHostLimit = perHostLimit;

  final _ProbeSemaphore _global;
  final int _perHostLimit;
  final Map<String, _HostProbeBudgetEntry> _hosts =
      <String, _HostProbeBudgetEntry>{};

  Future<T> withPermit<T>(
    String host,
    CancelToken? cancelToken,
    Future<T> Function() operation,
  ) async {
    final key = host.toLowerCase();
    final entry = _hosts.putIfAbsent(
      key,
      () => _HostProbeBudgetEntry(_perHostLimit),
    );
    entry.users++;
    var globalAcquired = false;
    var hostAcquired = false;
    try {
      await _global.acquire(cancelToken);
      globalAcquired = true;
      await entry.semaphore.acquire(cancelToken);
      hostAcquired = true;
      return await operation();
    } finally {
      if (hostAcquired) entry.semaphore.release();
      if (globalAcquired) _global.release();
      entry.users--;
      if (entry.users == 0 && entry.semaphore.isIdle) {
        _hosts.remove(key);
      }
    }
  }
}

