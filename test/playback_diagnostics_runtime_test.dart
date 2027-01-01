import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:raven23/constants/app_constants.dart';
import 'package:raven23/data/sources/laravel_api.dart';
import 'package:raven23/preferences/setting_preferences.dart';
import 'package:raven23/services/playback_diagnostics_contract.dart';
import 'package:raven23/services/playback_diagnostics_runtime.dart';
import 'package:raven23/services/stream_feedback_session.dart';

class _TestSession extends ChangeNotifier {
  bool authenticated = false;
  String? owner;

  bool isAuthenticated() =>
      authenticated && (owner?.startsWith('user:') ?? false);
  String? accountKey() => owner;

  void setAuthenticated(String? value) {
    owner = value;
    authenticated = value != null;
    notifyListeners();
  }
}

class _CapturingAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(<String, Object?>{
        'success': true,
        'data': <String, Object?>{'enabled': true},
      }),
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _context = StreamFeedbackContext(
  mediaType: 'movie',
  surface: 'mobile',
  provider: 'QuickJS',
  initialProvider: 'QuickJS',
  sourceSwitches: 1,
  connectionType: 'wifi',
  networkChanges: 0,
);

const _measurement = StreamFeedbackMeasurement(
  sessionMs: 90000,
  watchedMs: 65000,
  bufferingMs: 1000,
  bufferCount: 1,
  errorCount: 0,
  startupMs: 1500,
  outcome: 'exited',
  transferBaseline: 100,
  transferSampleMs: 60000,
);

Map<String, dynamic> _decodeRequestBody(RequestOptions request) {
  final raw = request.data;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return Map<String, dynamic>.from(jsonDecode(raw as String) as Map);
}

PlaybackDiagnosticsEvent _event() => PlaybackDiagnosticsEvent.fromPlayback(
  eventId: '550e8400-e29b-41d4-a716-446655440000',
  occurredAt: DateTime.utc(2027, 1, 1),
  eventType: PlaybackDiagnosticsEventType.playbackEnd,
  outcome: PlaybackDiagnosticsOutcome.exited,
  reasonCode: PlaybackDiagnosticsReasonCode.userExit,
  context: _context,
  measurement: _measurement,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsPreferences preferences;
  late _TestSession session;
  late _CapturingAdapter adapter;
  late Dio dio;
  late PlaybackDiagnosticsRuntime runtime;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    preferences = SettingsPreferences();
    session = _TestSession();
    adapter = _CapturingAdapter();
    dio = Dio(BaseOptions(baseUrl: 'https://api.example.test/api/v1/'));
    dio.httpClientAdapter = adapter;
    runtime = PlaybackDiagnosticsRuntime.install(
      api: LaravelApi(dio),
      preferences: preferences,
      sessionNotifier: session,
      isAuthenticated: session.isAuthenticated,
      accountKey: session.accountKey,
    );
  });

  tearDown(() {
    runtime.dispose();
    dio.close(force: true);
    session.dispose();
  });

  test('builds a redacted Live TV failure event without channel identifiers', () {
    const liveContext = StreamFeedbackContext(
      mediaType: 'live_tv',
      surface: 'tv',
      provider: 'DLHD',
      initialProvider: 'DLHD',
      sourceSwitches: 2,
      connectionType: 'wifi',
      networkChanges: 1,
      channelId: 'private-channel-42',
      initialChannelId: 'private-channel-7',
    );
    const failedToStart = StreamFeedbackMeasurement(
      sessionMs: 12000,
      watchedMs: 0,
      bufferingMs: 0,
      bufferCount: 0,
      errorCount: 1,
      startupMs: null,
      outcome: 'failed_to_start',
      transferBaseline: null,
      transferSampleMs: 0,
    );

    final event = buildPlaybackDiagnosticsEvent(
      measurement: failedToStart,
      context: liveContext,
      endReason: 'route_disposed',
    );

    expect(event, isNotNull);
    final payload = event!.toJson();
    expect(payload['event_type'], 'playback_failure');
    expect(payload['media_type'], 'live_tv');
    expect(payload['provider_key'], 'live_tv');
    expect(payload['outcome'], 'failed');
    expect(payload['reason_code'], 'route_disposed');
    expect(payload['failure_category'], 'startup');
    expect(payload.containsKey('channel_id'), isFalse);
    expect(payload.containsKey('initial_channel_id'), isFalse);
  });

  test('does not build a report for an ineligible session without errors', () {
    const shortSession = StreamFeedbackMeasurement(
      sessionMs: 12000,
      watchedMs: 12000,
      bufferingMs: 0,
      bufferCount: 0,
      errorCount: 0,
      startupMs: 1500,
      outcome: 'exited',
      transferBaseline: null,
      transferSampleMs: 0,
    );
    expect(
      buildPlaybackDiagnosticsEvent(
        measurement: shortSession,
        context: _context,
        endReason: 'user_exit',
      ),
      isNull,
    );
  });

  test('provider health result maps reasons to coarse network or provider categories', () {
    final networkEvent = PlaybackDiagnosticsEvent.fromProviderHealthResult(
      engineLabel: 'vidking-direct',
      status: 'failed',
      reason: 'dnsFailure',
    );
    final networkPayload = networkEvent.toJson();
    expect(networkPayload['event_type'], 'provider_health_result');
    expect(networkPayload['provider_key'], 'vidking');
    expect(networkPayload['failure_category'], 'network');
    expect(networkPayload['reason_code'], 'network_unavailable');
    expect(networkPayload['outcome'], 'failed');
    expect(networkPayload['error_count'], 1);
    expect(networkPayload.containsKey('source_id'), isFalse);
    expect(networkPayload.containsKey('source_name'), isFalse);
    expect(networkPayload.containsKey('endpoint'), isFalse);
    expect(networkPayload.containsKey('http_status_code'), isFalse);

    final providerEvent = PlaybackDiagnosticsEvent.fromProviderHealthResult(
      engineLabel: 'javascript',
      status: 'failed',
      reason: 'extensionFailure',
    );
    expect(providerEvent.toJson()['provider_key'], 'quickjs');
    expect(providerEvent.toJson()['failure_category'], 'provider');
  });

  test('subtitle failure diagnostic contains only coarse allow-listed fields', () {
    const context = StreamFeedbackContext(
      mediaType: 'tv',
      surface: 'mobile',
      provider: 'quickjs',
      initialProvider: 'quickjs',
      sourceSwitches: 1,
      connectionType: 'wifi',
      networkChanges: 1,
      tmdbId: 1399,
      seasonNumber: 2,
      episodeNumber: 7,
    );

    final event = buildSubtitleFailureDiagnosticEvent(
      context: context,
      failedCount: 2,
    );
    final payload = event.toJson();

    expect(payload['event_type'], 'subtitle_failure');
    expect(payload['media_type'], 'tv');
    expect(payload['provider_key'], 'quickjs');
    expect(payload['failure_category'], 'subtitles');
    expect(payload['reason_code'], 'subtitle_unavailable');
    expect(payload['error_count'], 2);
    expect(payload.containsKey('tmdb_id'), isFalse);
    expect(payload.containsKey('season_number'), isFalse);
    expect(payload.containsKey('episode_number'), isFalse);
    expect(payload.containsKey('subtitle_id'), isFalse);
    expect(payload.containsKey('subtitle_url'), isFalse);
  });

  test('does not create server consent or send events when preference is absent', () async {
    session.setAuthenticated('user:7');
    await runtime.flushConsentChanges();
    await runtime.submit(_event());

    expect(adapter.requests, isEmpty);
    expect(runtime.serverConsentActive, isFalse);
  });

  test('syncs explicit opt-in for authenticated users then sends allow-listed events', () async {
    await preferences.setSharePlaybackDiagnostics(true);
    session.setAuthenticated('user:7');
    await runtime.flushConsentChanges();

    expect(runtime.serverConsentActive, isTrue);
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.uri.path, '/api/v1/diagnostics/playback/consent');
    expect(_decodeRequestBody(adapter.requests.single), <String, dynamic>{
      'enabled': true,
      'consent_version': 1,
    });

    await runtime.submit(_event());
    expect(adapter.requests, hasLength(2));
    final eventRequest = adapter.requests.last;
    expect(eventRequest.uri.path, '/api/v1/diagnostics/playback');
    expect(eventRequest.extra['raven23VersionHeaders'], isTrue);
    final payload = _decodeRequestBody(eventRequest);
    expect(payload.keys.toSet(), <String>{'schema_version', 'events'});
    final event = (payload['events'] as List).single as Map<String, dynamic>;
    expect(event.containsKey('tmdb_id'), isFalse);
    expect(event.containsKey('url'), isFalse);
    expect(event.containsKey('account_id'), isFalse);
  });

  test('never enables server consent or uploads for a guest session', () async {
    await preferences.setSharePlaybackDiagnostics(true);
    session.setAuthenticated('guest:4');
    await runtime.flushConsentChanges();
    await runtime.submit(_event());

    expect(adapter.requests, isEmpty);
    expect(runtime.serverConsentActive, isFalse);
  });

  test('revocation closes upload gate immediately and sends server revocation', () async {
    await preferences.setSharePlaybackDiagnostics(true);
    session.setAuthenticated('user:7');
    await runtime.flushConsentChanges();
    expect(runtime.serverConsentActive, isTrue);

    await preferences.setSharePlaybackDiagnostics(false);
    final revoking = runtime.onLocalConsentChanged(false);
    expect(runtime.serverConsentActive, isFalse);
    await revoking;
    await runtime.submit(_event());

    expect(adapter.requests, hasLength(2));
    expect(adapter.requests.last.uri.path, '/api/v1/diagnostics/playback/consent');
    expect(_decodeRequestBody(adapter.requests.last), <String, dynamic>{
      'enabled': false,
      'consent_version': 1,
    });
  });

  test('syncs a pending local opt-in when authentication is restored later', () async {
    await preferences.setSharePlaybackDiagnostics(true);
    await runtime.onSessionChanged();
    expect(adapter.requests, isEmpty);

    session.setAuthenticated('user:9');
    await runtime.flushConsentChanges();
    expect(adapter.requests, hasLength(1));
    expect(runtime.serverConsentActive, isTrue);
  });

  test('clears server authorization when the authenticated account changes', () async {
    await preferences.setSharePlaybackDiagnostics(true);
    session.setAuthenticated('user:7');
    await runtime.flushConsentChanges();
    expect(runtime.serverConsentActive, isTrue);

    session.setAuthenticated('user:8');
    await runtime.flushConsentChanges();
    expect(runtime.serverConsentActive, isTrue);
    expect(adapter.requests, hasLength(2));
    expect(_decodeRequestBody(adapter.requests.last), <String, dynamic>{
      'enabled': true,
      'consent_version': 1,
    });
  });
}
