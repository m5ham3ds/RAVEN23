import 'dart:async';

import 'package:flutter/widgets.dart';

import 'laravel_sync_coordinator.dart';
import 'library_scope.dart';

/// Compatibility seam for existing providers and player lifecycle callbacks.
/// Cloud sync is polled only while a verified user account owns this session.
class SyncRuntime {
  static LaravelSyncCoordinator? coordinator;
  static AppLifecycleListener? _lifecycleListener;
  static Timer? _foregroundPoll;
  static bool _enabled = false;

  static const Duration _pollInterval = Duration(minutes: 1);

  static bool get enabled => _enabled && LibraryScope.enabled;

  @visibleForTesting
  static bool get isForegroundPolling => _foregroundPoll != null;

  static void accountStateChanged() {
    if (enabled) coordinator?.accountState.changed();
  }

  /// Re-evaluates the authenticated owner after login, logout, or account
  /// replacement. Guest and signed-out sessions keep their data local.
  static void sessionChanged() {
    _startForegroundPolling();
  }

  static void configure(
    LaravelSyncCoordinator value, {
    required bool enabled,
  }) {
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    _foregroundPoll?.cancel();
    _foregroundPoll = null;

    coordinator = value;
    _enabled = enabled;
    LibraryScope.enabled = enabled;
    LibraryScope.clock = value.clock;
    LibraryScope.store = value.store;
    LibraryScope.activate(value.authenticatedOwner());

    if (!enabled) return;

    _lifecycleListener = AppLifecycleListener(
      onStateChange: _onLifecycleChanged,
    );

    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    if (lifecycleState == null || lifecycleState == AppLifecycleState.resumed) {
      _startForegroundPolling();
    }
  }

  static void _onLifecycleChanged(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startForegroundPolling();
    } else {
      _foregroundPoll?.cancel();
      _foregroundPoll = null;
    }
  }

  static void _startForegroundPolling() {
    _foregroundPoll?.cancel();
    _foregroundPoll = null;

    final active = coordinator;
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    if (!enabled ||
        active == null ||
        !active.canSync ||
        (lifecycleState != null &&
            lifecycleState != AppLifecycleState.resumed)) {
      return;
    }

    _runAutomaticSync();
    _foregroundPoll = Timer.periodic(_pollInterval, (_) {
      _runAutomaticSync();
    });
  }

  static void _runAutomaticSync() {
    final active = coordinator;
    if (!enabled || active == null || !active.canSync) return;

    unawaited(
      active.autoSyncAll().then<void>(
        (_) {},
        onError: (Object _, StackTrace __) {},
      ),
    );
  }
}
