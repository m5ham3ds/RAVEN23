import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'stream_feedback_session.dart';

enum PlaybackDiagnosticsEventType {
  playbackEnd('playback_end'),
  playbackFailure('playback_failure'),
  subtitleFailure('subtitle_failure'),
  providerHealthResult('provider_health_result');

  const PlaybackDiagnosticsEventType(this.wireValue);
  final String wireValue;
}

enum PlaybackDiagnosticsMediaType {
  movie('movie'),
  tv('tv'),
  anime('anime'),
  liveTv('live_tv'),
  other('other');

  const PlaybackDiagnosticsMediaType(this.wireValue);
  final String wireValue;
}

enum PlaybackDiagnosticsSurface {
  mobile('mobile'),
  tv('tv'),
  other('other');

  const PlaybackDiagnosticsSurface(this.wireValue);
  final String wireValue;
}

enum PlaybackDiagnosticsProvider {
  quickJs('quickjs'),
  stremio('stremio'),
  vidking('vidking'),
  webEmbed('web_embed'),
  animeSite('anime_site'),
  liveTv('live_tv'),
  other('other'),
  unknown('unknown');

  const PlaybackDiagnosticsProvider(this.wireValue);
  final String wireValue;
}

enum PlaybackDiagnosticsFailureCategory {
  network('network'),
  provider('provider'),
  startup('startup'),
  buffering('buffering'),
  decoding('decoding'),
  subtitles('subtitles'),
  configuration('configuration'),
  other('other');

  const PlaybackDiagnosticsFailureCategory(this.wireValue);
  final String wireValue;
}

enum PlaybackDiagnosticsReasonCode {
  completed('completed'),
  userExit('user_exit'),
  contentSwitch('content_switch'),
  routeDisposed('route_disposed'),
  startupTimeout('startup_timeout'),
  sourceUnavailable('source_unavailable'),
  networkUnavailable('network_unavailable'),
  decodeFailure('decode_failure'),
  subtitleUnavailable('subtitle_unavailable'),
  providerUnavailable('provider_unavailable'),
  other('other'),
  unknown('unknown');

  const PlaybackDiagnosticsReasonCode(this.wireValue);
  final String wireValue;
}

enum PlaybackDiagnosticsOutcome {
  completed('completed'),
  exited('exited'),
  failed('failed'),
  partial('partial'),
  unknown('unknown');

  const PlaybackDiagnosticsOutcome(this.wireValue);
  final String wireValue;
}

enum PlaybackDiagnosticsNetworkClass {
  wifi('wifi'),
  cellular('cellular'),
  ethernet('ethernet'),
  none('none'),
  other('other'),
  unknown('unknown');

  const PlaybackDiagnosticsNetworkClass(this.wireValue);
  final String wireValue;
}

/// A v1 allow-listed record. There is intentionally no generic property map:
/// content, identity, transport URLs, credentials and raw errors cannot enter
/// the serialized event through this type.
class PlaybackDiagnosticsEvent {
  PlaybackDiagnosticsEvent({
    String? eventId,
    DateTime? occurredAt,
    required this.eventType,
    required this.mediaType,
    required this.surface,
    required this.providerKey,
    required this.outcome,
    required this.reasonCode,
    required this.watchedMs,
    required this.bufferingMs,
    required this.bufferCount,
    required this.errorCount,
    required this.sourceSwitchCount,
    this.failureCategory,
    this.startupMs,
    this.networkClass,
  }) : eventId = eventId ?? _newUuidV4(),
       occurredAt = (occurredAt ?? DateTime.now()).toUtc() {
    if (!_uuidPattern.hasMatch(this.eventId)) {
      throw ArgumentError.value(eventId, 'eventId', 'Must be a UUID.');
    }
    _checkMetric('startupMs', startupMs, maxStartupMs);
    _checkMetric('watchedMs', watchedMs, maxDurationMs);
    _checkMetric('bufferingMs', bufferingMs, maxDurationMs);
    _checkMetric('bufferCount', bufferCount, maxCount);
    _checkMetric('errorCount', errorCount, maxCount);
    _checkMetric('sourceSwitchCount', sourceSwitchCount, maxCount);
  }

  static const int schemaVersion = 1;
  static const int maxStartupMs = 10 * 60 * 1000;
  static const int maxDurationMs = 24 * 60 * 60 * 1000;
  static const int maxCount = 1000;
  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );
  static final Random _secureRandom = Random.secure();

  final String eventId;
  final DateTime occurredAt;
  final PlaybackDiagnosticsEventType eventType;
  final PlaybackDiagnosticsMediaType mediaType;
  final PlaybackDiagnosticsSurface surface;
  final PlaybackDiagnosticsProvider providerKey;
  final PlaybackDiagnosticsFailureCategory? failureCategory;
  final PlaybackDiagnosticsReasonCode reasonCode;
  final PlaybackDiagnosticsOutcome outcome;
  final int? startupMs;
  final int watchedMs;
  final int bufferingMs;
  final int bufferCount;
  final int errorCount;
  final int sourceSwitchCount;
  final PlaybackDiagnosticsNetworkClass? networkClass;

  static void _checkMetric(String name, int? value, int maximum) {
    if (value == null) return;
    if (value < 0 || value > maximum) {
      throw RangeError.range(value, 0, maximum, name);
    }
  }

  static String _newUuidV4() {
    final bytes = List<int>.generate(
      16,
      (_) => _secureRandom.nextInt(256),
      growable: false,
    );
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return hex.substring(0, 8) + '-' +
        hex.substring(8, 12) + '-' +
        hex.substring(12, 16) + '-' +
        hex.substring(16, 20) + '-' +
        hex.substring(20);
  }

  /// Converts an installed-provider health result into coarse, aggregate
  /// telemetry. Source IDs/names, endpoints, HTTP codes, manifests and probe
  /// details are deliberately not accepted by this factory.
  factory PlaybackDiagnosticsEvent.fromProviderHealthResult({
    required String engineLabel,
    required String status,
    required String reason,
  }) {
    final normalizedStatus = status.trim().toLowerCase();
    final normalizedReason = reason.trim().toLowerCase();
    final networkFailure = const <String>{
      'networkunavailable',
      'dnsfailure',
      'timeout',
      'tlsfailure',
    }.contains(normalizedReason);
    final configurationFailure = const <String>{
      'configurationrequired',
      'invalidendpoint',
    }.contains(normalizedReason);
    final isFailed = !const <String>{
      'healthy',
      'reachable',
    }.contains(normalizedStatus);
    final failureCategory = !isFailed
        ? null
        : networkFailure
            ? PlaybackDiagnosticsFailureCategory.network
            : configurationFailure
                ? PlaybackDiagnosticsFailureCategory.configuration
                : PlaybackDiagnosticsFailureCategory.provider;
    final reasonCode = networkFailure
        ? PlaybackDiagnosticsReasonCode.networkUnavailable
        : normalizedReason == 'sourcemissing'
            ? PlaybackDiagnosticsReasonCode.sourceUnavailable
            : isFailed
                ? PlaybackDiagnosticsReasonCode.providerUnavailable
                : PlaybackDiagnosticsReasonCode.completed;
    final outcome = normalizedStatus == 'partial'
        ? PlaybackDiagnosticsOutcome.partial
        : isFailed
            ? PlaybackDiagnosticsOutcome.failed
            : PlaybackDiagnosticsOutcome.completed;

    return PlaybackDiagnosticsEvent(
      eventType: PlaybackDiagnosticsEventType.providerHealthResult,
      mediaType: PlaybackDiagnosticsMediaType.other,
      surface: PlaybackDiagnosticsSurface.other,
      providerKey: PlaybackDiagnosticsEvent.parseProvider(engineLabel, 'other'),
      failureCategory: failureCategory,
      reasonCode: reasonCode,
      outcome: outcome,
      startupMs: null,
      watchedMs: 0,
      bufferingMs: 0,
      bufferCount: 0,
      errorCount: isFailed ? 1 : 0,
      sourceSwitchCount: 0,
      networkClass: null,
    );
  }

  factory PlaybackDiagnosticsEvent.fromPlayback({
    String? eventId,
    DateTime? occurredAt,
    required PlaybackDiagnosticsEventType eventType,
    required PlaybackDiagnosticsOutcome outcome,
    required PlaybackDiagnosticsReasonCode reasonCode,
    required StreamFeedbackContext context,
    required StreamFeedbackMeasurement measurement,
    PlaybackDiagnosticsFailureCategory? failureCategory,
  }) {
    return PlaybackDiagnosticsEvent(
      eventId: eventId,
      occurredAt: occurredAt,
      eventType: eventType,
      mediaType: parseMediaType(context.mediaType),
      surface: parseSurface(context.surface),
      providerKey: parseProvider(context.provider, context.mediaType),
      failureCategory: failureCategory,
      reasonCode: reasonCode,
      outcome: outcome,
      startupMs: measurement.startupMs,
      watchedMs: measurement.watchedMs,
      bufferingMs: measurement.bufferingMs,
      bufferCount: measurement.bufferCount,
      errorCount: measurement.errorCount,
      sourceSwitchCount: context.sourceSwitches,
      networkClass: parseNetworkClass(context.connectionType),
    );
  }

  static PlaybackDiagnosticsMediaType parseMediaType(String raw) {
    final value = raw.trim().toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
    return switch (value) {
      'movie' || 'movies' => PlaybackDiagnosticsMediaType.movie,
      'tv' || 'series' || 'episode' => PlaybackDiagnosticsMediaType.tv,
      'anime' => PlaybackDiagnosticsMediaType.anime,
      'live_tv' || 'livetv' => PlaybackDiagnosticsMediaType.liveTv,
      _ => PlaybackDiagnosticsMediaType.other,
    };
  }

  static PlaybackDiagnosticsSurface parseSurface(String raw) {
    final value = raw.trim().toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
    return switch (value) {
      'tv' || 'android_tv' || 'television' => PlaybackDiagnosticsSurface.tv,
      'mobile' || 'android' || 'phone' || 'tablet' => PlaybackDiagnosticsSurface.mobile,
      _ => PlaybackDiagnosticsSurface.other,
    };
  }

  static PlaybackDiagnosticsProvider parseProvider(String raw, String mediaType) {
    if (parseMediaType(mediaType) == PlaybackDiagnosticsMediaType.liveTv) {
      return PlaybackDiagnosticsProvider.liveTv;
    }
    final value = raw.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    if (value.isEmpty) return PlaybackDiagnosticsProvider.unknown;
    if (value.contains('stremio')) return PlaybackDiagnosticsProvider.stremio;
    if (value.contains('vidking')) return PlaybackDiagnosticsProvider.vidking;
    if (value.contains('quickjs') || value.contains('javascript')) {
      return PlaybackDiagnosticsProvider.quickJs;
    }
    if (value.contains('web_embed') || value.contains('webembed')) {
      return PlaybackDiagnosticsProvider.webEmbed;
    }
    if (value.contains('anime_site') || value.contains('animepahe')) {
      return PlaybackDiagnosticsProvider.animeSite;
    }
    return PlaybackDiagnosticsProvider.other;
  }

  static PlaybackDiagnosticsNetworkClass parseNetworkClass(String raw) {
    final value = raw.trim().toLowerCase();
    if (value.isEmpty || value == 'unknown') {
      return PlaybackDiagnosticsNetworkClass.unknown;
    }
    if (value == 'none' || value == 'offline') {
      return PlaybackDiagnosticsNetworkClass.none;
    }
    if (value.contains('wifi')) return PlaybackDiagnosticsNetworkClass.wifi;
    if (value.contains('mobile') || value.contains('cellular')) {
      return PlaybackDiagnosticsNetworkClass.cellular;
    }
    if (value.contains('ethernet')) return PlaybackDiagnosticsNetworkClass.ethernet;
    return PlaybackDiagnosticsNetworkClass.other;
  }

  /// The explicit object literal is the entire outbound allow-list.
  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': schemaVersion,
    'event_id': eventId,
    'event_type': eventType.wireValue,
    'occurred_at': occurredAt.toIso8601String(),
    'media_type': mediaType.wireValue,
    'surface': surface.wireValue,
    'provider_key': providerKey.wireValue,
    'outcome': outcome.wireValue,
    'reason_code': reasonCode.wireValue,
    if (failureCategory != null)
      'failure_category': failureCategory!.wireValue,
    if (startupMs != null) 'startup_ms': startupMs!,
    'watched_ms': watchedMs,
    'buffering_ms': bufferingMs,
    'buffer_count': bufferCount,
    'error_count': errorCount,
    'source_switch_count': sourceSwitchCount,
    if (networkClass != null) 'network_class': networkClass!.wireValue,
  };
}

/// Converts the existing player measurements into the first-party v1
/// allow-list. It deliberately reads only coarse context fields; identifiers
/// in StreamFeedbackContext are never copied into the event.
PlaybackDiagnosticsEvent? buildPlaybackDiagnosticsEvent({
  required StreamFeedbackMeasurement measurement,
  required StreamFeedbackContext context,
  required String endReason,
}) {
  if (!measurement.eligible) return null;

  final failed = measurement.errorCount > 0 ||
      measurement.outcome == 'failed_to_start';
  final completed = measurement.outcome == 'completed';
  final outcome = failed
      ? PlaybackDiagnosticsOutcome.failed
      : completed
          ? PlaybackDiagnosticsOutcome.completed
          : endReason == 'content_switch'
              ? PlaybackDiagnosticsOutcome.partial
              : PlaybackDiagnosticsOutcome.exited;
  final reasonCode = completed
      ? PlaybackDiagnosticsReasonCode.completed
      : endReason == 'user_exit'
          ? PlaybackDiagnosticsReasonCode.userExit
          : endReason == 'content_switch'
              ? PlaybackDiagnosticsReasonCode.contentSwitch
              : endReason == 'route_disposed'
                  ? PlaybackDiagnosticsReasonCode.routeDisposed
                  : failed
                      ? PlaybackDiagnosticsReasonCode.other
                      : PlaybackDiagnosticsReasonCode.unknown;
  final failureCategory = measurement.outcome == 'failed_to_start'
      ? PlaybackDiagnosticsFailureCategory.startup
      : failed
          ? PlaybackDiagnosticsFailureCategory.other
          : measurement.bufferingMs > 0
          ? PlaybackDiagnosticsFailureCategory.buffering
          : (measurement.startupMs ?? 0) >= 10000
              ? PlaybackDiagnosticsFailureCategory.startup
              : null;

  return PlaybackDiagnosticsEvent.fromPlayback(
    eventType: failed
        ? PlaybackDiagnosticsEventType.playbackFailure
        : PlaybackDiagnosticsEventType.playbackEnd,
    outcome: outcome,
    reasonCode: reasonCode,
    context: context,
    measurement: measurement,
    failureCategory: failureCategory,
  );
}

/// Builds a subtitle-specific report without copying the selected
/// subtitle, media identity, provider URL, or response/error text.
PlaybackDiagnosticsEvent buildSubtitleFailureDiagnosticEvent({
  required StreamFeedbackContext context,
  required int failedCount,
}) {
  final count = failedCount.clamp(1, PlaybackDiagnosticsEvent.maxCount).toInt();
  return PlaybackDiagnosticsEvent(
    eventType: PlaybackDiagnosticsEventType.subtitleFailure,
    mediaType: PlaybackDiagnosticsEvent.parseMediaType(context.mediaType),
    surface: PlaybackDiagnosticsEvent.parseSurface(context.surface),
    providerKey: PlaybackDiagnosticsEvent.parseProvider(
      context.provider,
      context.mediaType,
    ),
    failureCategory: PlaybackDiagnosticsFailureCategory.subtitles,
    reasonCode: PlaybackDiagnosticsReasonCode.subtitleUnavailable,
    outcome: PlaybackDiagnosticsOutcome.failed,
    startupMs: null,
    watchedMs: 0,
    bufferingMs: 0,
    bufferCount: 0,
    errorCount: count,
    sourceSwitchCount: context.sourceSwitches.clamp(0, PlaybackDiagnosticsEvent.maxCount).toInt(),
    networkClass: PlaybackDiagnosticsEvent.parseNetworkClass(context.connectionType),
  );
}

/// Small v1 envelope. No event-level identity or arbitrary metadata is added.
class PlaybackDiagnosticsBatch {
  PlaybackDiagnosticsBatch(Iterable<PlaybackDiagnosticsEvent> events)
      : events = List<PlaybackDiagnosticsEvent>.unmodifiable(events) {
    if (this.events.isEmpty || this.events.length > maxEvents) {
      throw ArgumentError.value(this.events.length, 'events', 'Batch must contain 1–10 events.');
    }
    final ids = this.events.map((event) => event.eventId).toSet();
    if (ids.length != this.events.length) {
      throw ArgumentError('A batch cannot contain duplicate event IDs.');
    }
    if (utf8.encode(jsonEncode(toJson())).length > maxBytes) {
      throw ArgumentError('Playback diagnostics batch exceeds 16 KiB.');
    }
  }

  static const int schemaVersion = 1;
  static const int maxEvents = 10;
  static const int maxBytes = 16 * 1024;

  final List<PlaybackDiagnosticsEvent> events;

  Map<String, Object?> toJson() => <String, Object?>{
    'schema_version': schemaVersion,
    'events': events.map((event) => event.toJson()).toList(growable: false),
  };

  String encode() => jsonEncode(toJson());
}

typedef PlaybackDiagnosticsConsentReader = Future<bool> Function();
typedef PlaybackDiagnosticsAuthenticationReader = Future<bool> Function();
typedef PlaybackDiagnosticsBatchWriter = Future<void> Function(
  Map<String, Object?> payload, {
  required CancelToken cancelToken,
});

/// Best-effort upload gate. No writer is installed until the first-party
/// Backend route is implemented. Consent is rechecked immediately before send.
class PlaybackDiagnosticsReporter {
  const PlaybackDiagnosticsReporter({
    required PlaybackDiagnosticsConsentReader consentEnabled,
    required PlaybackDiagnosticsAuthenticationReader isAuthenticated,
    PlaybackDiagnosticsBatchWriter? writer,
    this.timeout = const Duration(seconds: 2),
  }) : _consentEnabled = consentEnabled,
       _isAuthenticated = isAuthenticated,
       _writer = writer;

  final PlaybackDiagnosticsConsentReader _consentEnabled;
  final PlaybackDiagnosticsAuthenticationReader _isAuthenticated;
  final PlaybackDiagnosticsBatchWriter? _writer;
  final Duration timeout;

  Future<void> submit(PlaybackDiagnosticsBatch batch) async {
    final writer = _writer;
    if (writer == null) return;
    final cancelToken = CancelToken();
    try {
      if (!await _consentEnabled()) return;
      if (!await _isAuthenticated()) return;
      if (!await _consentEnabled()) return;
      await writer(batch.toJson(), cancelToken: cancelToken).timeout(
        timeout,
        onTimeout: () {
          cancelToken.cancel('Playback diagnostics upload timed out.');
        },
      );
    } catch (error) {
      // Reporting can never block playback, download, navigation or auth.
      debugPrint('[PlaybackDiagnostics] report unavailable: ' + error.runtimeType.toString());
    }
  }
}
