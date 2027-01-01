import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:raven23/constants/app_constants.dart';
import 'package:raven23/preferences/setting_preferences.dart';
import 'package:raven23/provider/settings_provider.dart';
import 'package:raven23/services/playback_diagnostics_contract.dart';
import 'package:raven23/services/stream_feedback_session.dart';

const _contextWithSensitiveFields = StreamFeedbackContext(
  mediaType: 'tv',
  surface: 'tv',
  tmdbId: 1399,
  seasonNumber: 2,
  episodeNumber: 3,
  channelId: 'private-channel-id',
  initialChannelId: 'initial-channel-id',
  provider: 'VidKing Direct',
  initialProvider: 'Stremio',
  sourceSwitches: 2,
  connectionType: 'wifi_mobile',
  networkChanges: 4,
  videoHeight: 1080,
);

const _measurement = StreamFeedbackMeasurement(
  sessionMs: 90000,
  watchedMs: 60000,
  bufferingMs: 2000,
  bufferCount: 1,
  errorCount: 0,
  startupMs: 1500,
  outcome: 'exited',
  transferBaseline: 100,
  transferSampleMs: 60000,
);

PlaybackDiagnosticsEvent _event({
  String id = '550e8400-e29b-41d4-a716-446655440000',
  PlaybackDiagnosticsEventType type = PlaybackDiagnosticsEventType.playbackEnd,
}) => PlaybackDiagnosticsEvent.fromPlayback(
  eventId: id,
  occurredAt: DateTime.utc(2027, 1, 1),
  eventType: type,
  outcome: PlaybackDiagnosticsOutcome.exited,
  reasonCode: PlaybackDiagnosticsReasonCode.userExit,
  context: _contextWithSensitiveFields,
  measurement: _measurement,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  test('fresh installs and upgrades default playback diagnostics consent to OFF', () async {
    final preferences = SettingsPreferences();
    expect(await preferences.getSharePlaybackDiagnostics(), isFalse);
    expect(
      sharedPrefsSingleton.getBool(
        SettingsPreferences.PLAYBACK_DIAGNOSTICS_CONSENT,
      ),
      isNull,
    );
  });

  test('consent persists locally across provider instances and can be revoked', () async {
    final first = SettingsProvider();
    await first.getSharePlaybackDiagnostics();
    expect(first.sharePlaybackDiagnostics, isFalse);

    await first.setSharePlaybackDiagnostics(true);
    expect(first.sharePlaybackDiagnostics, isTrue);

    final restored = SettingsProvider();
    await restored.getSharePlaybackDiagnostics();
    expect(restored.sharePlaybackDiagnostics, isTrue);

    await restored.setSharePlaybackDiagnostics(false);
    final revoked = SettingsProvider();
    await revoked.getSharePlaybackDiagnostics();
    expect(revoked.sharePlaybackDiagnostics, isFalse);

    expect(
      sharedPrefsSingleton.getBool(
        SettingsPreferences.PLAYBACK_DIAGNOSTICS_CONSENT,
      ),
      isFalse,
    );
    expect(
      sharedPrefsSingleton.getKeys()
          .where((key) => key.contains('share_playback_diagnostics'))
          .toList(),
      <String>[SettingsPreferences.PLAYBACK_DIAGNOSTICS_CONSENT],
    );

    first.dispose();
    restored.dispose();
    revoked.dispose();
  });

  test('serializes only the v1 privacy-safe allow-list', () {
    final event = _event();
    final json = event.toJson();
    final encoded = jsonEncode(json);

    expect(json.keys.toSet(), <String>{
      'schema_version',
      'event_id',
      'event_type',
      'occurred_at',
      'media_type',
      'surface',
      'provider_key',
      'outcome',
      'reason_code',
      'startup_ms',
      'watched_ms',
      'buffering_ms',
      'buffer_count',
      'error_count',
      'source_switch_count',
      'network_class',
    });
    expect(json['media_type'], 'tv');
    expect(json['surface'], 'tv');
    expect(json['provider_key'], 'vidking');
    expect(json['network_class'], 'wifi');
    expect(json['source_switch_count'], 2);
    expect(encoded, isNot(contains('1399')));
    for (final forbidden in <String>[
      'tmdb_id',
      'season_number',
      'episode_number',
      'channel_id',
      'initial_channel_id',
      'title',
      'url',
      'headers',
      'token',
      'account_id',
      'device_id',
      'network_bytes',
      'stream_mbps',
    ]) {
      expect(json.containsKey(forbidden), isFalse, reason: forbidden);
    }
    expect(encoded, isNot(contains('private-channel-id')));
    expect(encoded, isNot(contains('initial-channel-id')));
    expect(encoded, isNot(contains('Stremio')));
  });

  test('provider names outside the finite alias set collapse to other', () {
    const context = StreamFeedbackContext(
      mediaType: 'movie',
      surface: 'mobile',
      provider: 'private-provider-token-123',
      initialProvider: 'first-private-provider',
      sourceSwitches: 0,
      connectionType: 'unknown',
      networkChanges: 0,
    );
    final event = PlaybackDiagnosticsEvent.fromPlayback(
      eventId: '550e8400-e29b-41d4-a716-446655440001',
      eventType: PlaybackDiagnosticsEventType.playbackFailure,
      outcome: PlaybackDiagnosticsOutcome.failed,
      reasonCode: PlaybackDiagnosticsReasonCode.sourceUnavailable,
      context: context,
      measurement: _measurement,
      failureCategory: PlaybackDiagnosticsFailureCategory.provider,
    );
    final json = event.toJson();
    expect(json['provider_key'], 'other');
    expect(jsonEncode(json), isNot(contains('private-provider-token-123')));
  });

  test('rejects negative and out-of-range metrics and malformed event IDs', () {
    expect(
      () => PlaybackDiagnosticsEvent(
        eventId: 'not-a-uuid',
        eventType: PlaybackDiagnosticsEventType.playbackEnd,
        mediaType: PlaybackDiagnosticsMediaType.movie,
        surface: PlaybackDiagnosticsSurface.mobile,
        providerKey: PlaybackDiagnosticsProvider.unknown,
        outcome: PlaybackDiagnosticsOutcome.exited,
        reasonCode: PlaybackDiagnosticsReasonCode.userExit,
        watchedMs: -1,
        bufferingMs: 0,
        bufferCount: 0,
        errorCount: 0,
        sourceSwitchCount: 0,
      ),
      throwsArgumentError,
    );
    expect(
      () => PlaybackDiagnosticsEvent(
        eventId: '550e8400-e29b-41d4-a716-446655440002',
        eventType: PlaybackDiagnosticsEventType.playbackEnd,
        mediaType: PlaybackDiagnosticsMediaType.movie,
        surface: PlaybackDiagnosticsSurface.mobile,
        providerKey: PlaybackDiagnosticsProvider.unknown,
        outcome: PlaybackDiagnosticsOutcome.exited,
        reasonCode: PlaybackDiagnosticsReasonCode.userExit,
        watchedMs: PlaybackDiagnosticsEvent.maxDurationMs + 1,
        bufferingMs: 0,
        bufferCount: 0,
        errorCount: 0,
        sourceSwitchCount: 0,
      ),
      throwsRangeError,
    );
  });

  test('batch is bounded to ten unique events and sixteen KiB', () {
    const ids = <String>[
      '550e8400-e29b-41d4-a716-000000000010',
      '550e8400-e29b-41d4-a716-000000000011',
      '550e8400-e29b-41d4-a716-000000000012',
      '550e8400-e29b-41d4-a716-000000000013',
      '550e8400-e29b-41d4-a716-000000000014',
      '550e8400-e29b-41d4-a716-000000000015',
      '550e8400-e29b-41d4-a716-000000000016',
      '550e8400-e29b-41d4-a716-000000000017',
      '550e8400-e29b-41d4-a716-000000000018',
      '550e8400-e29b-41d4-a716-000000000019',
    ];
    final events = ids.map((id) => _event(id: id)).toList(growable: false);
    final batch = PlaybackDiagnosticsBatch(events);
    expect(batch.events, hasLength(10));
    expect(
      Uint8List.fromList(utf8.encode(batch.encode())).length,
      lessThanOrEqualTo(PlaybackDiagnosticsBatch.maxBytes),
    );
    expect(
      () => PlaybackDiagnosticsBatch([
        ...events,
        _event(id: '550e8400-e29b-41d4-a716-000000000020'),
      ]),
      throwsArgumentError,
    );
    expect(
      () => PlaybackDiagnosticsBatch([events.first, events.first]),
      throwsArgumentError,
    );
  });

  test('reporter does not call the writer while consent is OFF', () async {
    var writes = 0;
    final reporter = PlaybackDiagnosticsReporter(
      consentEnabled: () async => false,
      isAuthenticated: () async => true,
      writer: (_, {required CancelToken cancelToken}) async {
        expect(cancelToken.isCancelled, isFalse);
        writes++;
      },
    );
    await reporter.submit(PlaybackDiagnosticsBatch([_event()]));
    expect(writes, 0);
  });

  test('reporter does not call the writer for a logged-out session', () async {
    var writes = 0;
    final reporter = PlaybackDiagnosticsReporter(
      consentEnabled: () async => true,
      isAuthenticated: () async => false,
      writer: (_, {required CancelToken cancelToken}) async {
        writes++;
      },
    );
    await reporter.submit(PlaybackDiagnosticsBatch([_event()]));
    expect(writes, 0);
  });

  test('reporter rechecks consent immediately before submission', () async {
    var consentReads = 0;
    var writes = 0;
    final reporter = PlaybackDiagnosticsReporter(
      consentEnabled: () async => ++consentReads == 1,
      isAuthenticated: () async => true,
      writer: (_, {required CancelToken cancelToken}) async {
        writes++;
      },
    );
    await reporter.submit(PlaybackDiagnosticsBatch([_event()]));
    expect(consentReads, 2);
    expect(writes, 0);
  });

  test('reporter is best-effort when the Backend is unavailable', () async {
    final reporter = PlaybackDiagnosticsReporter(
      consentEnabled: () async => true,
      isAuthenticated: () async => true,
      writer: (_, {required CancelToken cancelToken}) async {
        throw StateError('backend unavailable');
      },
    );
    await expectLater(
      reporter.submit(PlaybackDiagnosticsBatch([_event()])),
      completes,
    );
  });

  test('reporter does nothing until a Backend writer is configured', () async {
    var consentReads = 0;
    final reporter = PlaybackDiagnosticsReporter(
      consentEnabled: () async {
        consentReads++;
        return true;
      },
      isAuthenticated: () async => true,
    );
    await reporter.submit(PlaybackDiagnosticsBatch([_event()]));
    expect(consentReads, 0);
  });
}
