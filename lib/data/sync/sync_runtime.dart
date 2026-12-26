import 'dart:async';

import 'package:flutter/widgets.dart';

import 'laravel_sync_coordinator.dart';
import 'library_scope.dart';

/// Compatibility seam for existing providers and player lifecycle callbacks.
/// Scheduled cloud work is upload-only and is rate-limited per account/device.
class SyncRuntime {
  static LaravelSyncCoordinator? coordinator;
  static AppLifecycleListener? _lifecycleListener;
  static Timer? _foregroundTimer;
  static bool _enabled = false;
  static bool _uploadInFlight = false;
  static String? _uploadOwner;
  static int? _lastAttemptAtUtc;

  static const Duration uploadInterval = Duration(hours: 12);
  static const Duration retryDelay = Duration(minutes: 15);

  static bool get enabled => _enabled && LibraryScope.enabled;

  @visibleForTesting
  static bool get isForegroundPolling => _foregroundTimer != null;

  static void accountStateChanged() {
    // Account-owned edits stay local until the next 12-hour upload window.
    // Explicit/manual reconciliation remains available through syncAll().
    if (enabled) coordinator?.accountState.changed();
  }

  /// Re-evaluates the authenticated owner after login, logout, or replacement.
  /// A persistent per-owner success timestamp prevents duplicate uploads.
  static void sessionChanged() => _scheduleForegroundUpload();

  static void configure(
    LaravelSyncCoordinator value, {
    required bool enabled,
  }) {
    _lifecycleListener?.dispose();
    _lifecycleListener = null;
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
    _uploadInFlight = false;
    _uploadOwner = null;
    _lastAttemptAtUtc = null;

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
      _scheduleForegroundUpload();
    }
  }

  static void _onLifecycleChanged(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _scheduleForegroundUpload();
    } else {
      _foregroundTimer?.cancel();
      _foregroundTimer = null;
    }
  }

  static bool _isForeground() {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  static void _scheduleForegroundUpload() {
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
    final active = coordinator;
    final owner = active?.authenticatedOwner();
    if (!enabled || active == null || owner == null || !active.canSync ||
        !_isForeground()) {
      return;
    }
    _runIfDue(active, owner);
    _scheduleNext(active, owner);
  }

  static void _scheduleNext(LaravelSyncCoordinator active, String owner) {
    _foregroundTimer?.cancel();
    if (!enabled || !_isForeground() ||
        active.authenticatedOwner() != owner || !active.canSync) {
      _foregroundTimer = null;
      return;
    }

    final now = active.clock.nowUtcMs();
    final lastSuccess =
        active.store.getInt('sync.$owner.upload_only.last_success_utc');
    final remaining = lastSuccess == null
        ? Duration.zero
        : Duration(
            milliseconds: (uploadInterval.inMilliseconds - (now - lastSuccess))
                .clamp(0, uploadInterval.inMilliseconds)
                .toInt(),
          );
    final lastAttempt = _lastAttemptAtUtc;
    final retryRemaining = lastAttempt == null
        ? Duration.zero
        : Duration(
            milliseconds: (retryDelay.inMilliseconds - (now - lastAttempt))
                .clamp(0, retryDelay.inMilliseconds)
                .toInt(),
          );
    final delay = remaining > Duration.zero
        ? remaining
        : (lastSuccess == null && lastAttempt == null
            ? Duration.zero
            : retryRemaining > Duration.zero
                ? retryRemaining
                : uploadInterval);

    _foregroundTimer = Timer(delay, () {
      _foregroundTimer = null;
      if (!enabled || !_isForeground()) return;
      _runIfDue(active, owner);
      _scheduleNext(active, owner);
    });
  }

  static void _runIfDue(LaravelSyncCoordinator active, String owner) {
    if (!enabled || !active.canSync ||
        active.authenticatedOwner() != owner || !_isForeground() ||
        _uploadInFlight) {
      return;
    }
    final now = active.clock.nowUtcMs();
    final lastSuccess =
        active.store.getInt('sync.$owner.upload_only.last_success_utc');
    if (lastSuccess != null &&
        now - lastSuccess < uploadInterval.inMilliseconds) {
      return;
    }
    if (_lastAttemptAtUtc != null &&
        now - _lastAttemptAtUtc! < retryDelay.inMilliseconds) {
      return;
    }

    _uploadInFlight = true;
    _uploadOwner = owner;
    _lastAttemptAtUtc = now;
    unawaited(active.uploadPendingLocalOnly().then<void>(
      (success) {
        if (!success) {
          // Start the retry window after the failed request has completed,
          // even when the upload itself took longer than 15 minutes.
          _lastAttemptAtUtc = active.clock.nowUtcMs();
        } else {
          _lastAttemptAtUtc = null;
        }
      },
      onError: (Object _, StackTrace __) {
        _lastAttemptAtUtc = active.clock.nowUtcMs();
      },
    ).whenComplete(() {
      if (_uploadOwner == owner) {
        _uploadInFlight = false;
        _uploadOwner = null;
      }
      if (enabled && _isForeground()) {
        final current = coordinator;
        final currentOwner = current?.authenticatedOwner();
        if (current != null && currentOwner != null) {
          _scheduleNext(current, currentOwner);
        }
      }
    }));
  }
}
