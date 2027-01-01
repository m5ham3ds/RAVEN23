import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../data/sources/laravel_api.dart';
import '../preferences/setting_preferences.dart';
import 'playback_diagnostics_contract.dart';

/// Bridges installation-local opt-in, authenticated account consent and the
/// privacy-safe playback event writer. Mixpanel is deliberately not involved.
class PlaybackDiagnosticsRuntime {
  PlaybackDiagnosticsRuntime._({
    required LaravelApi api,
    required SettingsPreferences preferences,
    required ChangeNotifier sessionNotifier,
    required bool Function() isAuthenticated,
    required String? Function() accountKey,
    this.syncTimeout = const Duration(seconds: 4),
  }) : _api = api,
       _preferences = preferences,
       _sessionNotifier = sessionNotifier,
       _isAuthenticated = isAuthenticated,
       _accountKey = accountKey {
    _reporter = PlaybackDiagnosticsReporter(
      consentEnabled: () async =>
          await _preferences.getSharePlaybackDiagnostics() &&
          serverConsentActive,
      isAuthenticated: () async => serverConsentActive,
      writer: (payload, {required cancelToken}) async {
        await _api.request(
          'diagnostics/playback',
          method: 'POST',
          data: payload,
          cancelToken: cancelToken,
          raven23VersionHeaders: true,
        );
      },
    );
    _sessionNotifier.addListener(_handleSessionChanged);
    unawaited(onSessionChanged());
  }

  static PlaybackDiagnosticsRuntime? _instance;
  static PlaybackDiagnosticsRuntime? get instance => _instance;

  static PlaybackDiagnosticsRuntime install({
    required LaravelApi api,
    required SettingsPreferences preferences,
    required ChangeNotifier sessionNotifier,
    required bool Function() isAuthenticated,
    required String? Function() accountKey,
  }) {
    _instance?.dispose();
    return _instance = PlaybackDiagnosticsRuntime._(
      api: api,
      preferences: preferences,
      sessionNotifier: sessionNotifier,
      isAuthenticated: isAuthenticated,
      accountKey: accountKey,
    );
  }

  final LaravelApi _api;
  final SettingsPreferences _preferences;
  final ChangeNotifier _sessionNotifier;
  final bool Function() _isAuthenticated;
  final String? Function() _accountKey;
  final Duration syncTimeout;
  late final PlaybackDiagnosticsReporter _reporter;

  bool _disposed = false;
  bool _serverConsentActive = false;
  String? _serverConsentOwner;
  String? _lastSyncedOwner;
  bool? _lastSyncedEnabled;
  Future<void> _syncTail = Future<void>.value();

  bool get serverConsentActive =>
      !_disposed &&
      _serverConsentActive &&
      _serverConsentOwner != null &&
      _serverConsentOwner == _accountKey() &&
      _isAuthenticated();

  void _handleSessionChanged() {
    unawaited(onSessionChanged());
  }

  /// Local opt-out closes the upload gate before the revocation HTTP call.
  void disableImmediately() {
    _serverConsentActive = false;
  }

  Future<void> onLocalConsentChanged(bool enabled) {
    if (!enabled) disableImmediately();
    return _enqueueConsentSync(force: true);
  }

  Future<void> onSessionChanged() => _enqueueConsentSync();

  Future<void> _enqueueConsentSync({bool force = false}) {
    final next = _syncTail.then((_) => _syncConsent(force: force));
    _syncTail = next.catchError((Object _) {});
    return next;
  }

  Future<void> _syncConsent({bool force = false}) async {
    if (_disposed) return;

    final owner = _accountKey();
    if (!_isAuthenticated() || owner == null) {
      _serverConsentActive = false;
      _serverConsentOwner = null;
      _lastSyncedOwner = null;
      _lastSyncedEnabled = null;
      return;
    }

    if (!_preferences.hasSharePlaybackDiagnosticsChoice()) {
      _serverConsentActive = false;
      _serverConsentOwner = null;
      _lastSyncedOwner = null;
      _lastSyncedEnabled = null;
      return;
    }

    final enabled = await _preferences.getSharePlaybackDiagnostics();
    if (!force && _lastSyncedOwner == owner && _lastSyncedEnabled == enabled) {
      return;
    }
    if (!enabled) _serverConsentActive = false;

    final cancelToken = CancelToken();
    try {
      await _api.request(
        'diagnostics/playback/consent',
        method: 'POST',
        data: <String, Object>{
          'enabled': enabled,
          'consent_version': PlaybackDiagnosticsEvent.schemaVersion,
        },
        cancelToken: cancelToken,
        raven23VersionHeaders: true,
      ).timeout(
        syncTimeout,
        onTimeout: () {
          cancelToken.cancel('Playback diagnostics consent sync timed out.');
          throw TimeoutException('Playback diagnostics consent sync timed out.');
        },
      );

      if (_disposed ||
          !_isAuthenticated() ||
          _accountKey() != owner ||
          await _preferences.getSharePlaybackDiagnostics() != enabled) {
        _serverConsentActive = false;
        return;
      }

      _serverConsentOwner = owner;
      _serverConsentActive = enabled;
      _lastSyncedOwner = owner;
      _lastSyncedEnabled = enabled;
    } catch (error) {
      _serverConsentActive = false;
      _serverConsentOwner = null;
      _lastSyncedOwner = null;
      _lastSyncedEnabled = null;
      debugPrint('[PlaybackDiagnostics] consent sync unavailable: ' + error.runtimeType.toString());
    }
  }

  Future<void> submit(PlaybackDiagnosticsEvent event) async {
    if (!serverConsentActive) return;
    await _reporter.submit(PlaybackDiagnosticsBatch(<PlaybackDiagnosticsEvent>[
      event,
    ]));
  }

  Future<void> flushConsentChanges() => _syncTail;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sessionNotifier.removeListener(_handleSessionChanged);
    if (identical(_instance, this)) _instance = null;
    _serverConsentActive = false;
    _serverConsentOwner = null;
  }
}
