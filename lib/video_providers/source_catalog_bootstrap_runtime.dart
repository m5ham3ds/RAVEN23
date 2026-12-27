import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

enum SourceCatalogSyncPhase { idle, syncing, success }

/// Coordinates the first complete source-catalog load before playback or
/// download can start. It remains dormant until a person chooses an account
/// or explicitly enters guest browsing.
class SourceCatalogBootstrapRuntime extends ChangeNotifier {
  SourceCatalogBootstrapRuntime({
    this.retryDelay = const Duration(seconds: 15),
    this.successVisibleDuration = const Duration(milliseconds: 1600),
  });

  static final SourceCatalogBootstrapRuntime instance =
      SourceCatalogBootstrapRuntime();

  final Duration retryDelay;
  final Duration successVisibleDuration;

  Future<void> Function()? _synchronize;
  Future<bool> Function()? _hasVerifiedLocalCatalog;
  Future<void>? _inFlight;
  Completer<void>? _readyCompleter;
  Timer? _retryTimer;
  Timer? _hideTimer;

  SourceCatalogSyncPhase _phase = SourceCatalogSyncPhase.idle;
  bool _ready = false;
  bool _started = false;
  bool _visible = false;
  bool _browsingEnabled = false;
  int _sessionGeneration = 0;
  String? _lastError;

  SourceCatalogSyncPhase get phase => _phase;
  bool get isReady => _ready;
  bool get isConfigured => _synchronize != null;
  bool get isVisible => _visible;
  bool get isBrowsingEnabled => _browsingEnabled;
  String? get lastError => _lastError;

  /// Installs the app-specific startup handshake without starting network work.
  /// [setBrowsingEnabled] is the only way to activate it.
  void configure(
    Future<void> Function() synchronize, {
    Future<bool> Function()? hasVerifiedLocalCatalog,
  }) {
    _sessionGeneration++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _hideTimer?.cancel();
    _hideTimer = null;
    final previousCompleter = _readyCompleter;
    if (previousCompleter != null && !previousCompleter.isCompleted) {
      previousCompleter.complete();
    }
    _synchronize = synchronize;
    _hasVerifiedLocalCatalog = hasVerifiedLocalCatalog;
    _readyCompleter = Completer<void>();
    _phase = SourceCatalogSyncPhase.idle;
    _ready = false;
    _started = false;
    _visible = false;
    _browsingEnabled = false;
    _lastError = null;
    notifyListeners();
  }

  /// A signed-in account or an explicitly browsing guest may initialize the
  /// shared catalog. Returning to the sign-in gate hides the status and stops
  /// all scheduled retries until browsing is enabled again.
  Future<void> setBrowsingEnabled(bool enabled) async {
    if (_browsingEnabled == enabled) return;

    _browsingEnabled = enabled;
    _sessionGeneration++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _hideTimer?.cancel();
    _hideTimer = null;

    if (!enabled) {
      _started = false;
      _phase = SourceCatalogSyncPhase.idle;
      _visible = false;
      _lastError = null;
      final completer = _readyCompleter;
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
      notifyListeners();
      return;
    }

    if (_readyCompleter?.isCompleted ?? false) {
      _readyCompleter = Completer<void>();
    }
    if (_ready) {
      _phase = SourceCatalogSyncPhase.idle;
      _visible = false;
      _lastError = null;
      notifyListeners();
      return;
    }
    await _attempt();
  }

  Future<void> start() => _attempt();

  /// Connectivity events are retry hints, but may not bypass the session gate.
  Future<void> onNetworkAvailable() => _attempt();

  /// Resume retries only while the user is inside the browsing experience.
  Future<void> onResume() => _attempt();

  /// Optional wait seam for callers that must wait instead of rejecting an
  /// action while the source catalogue is still being initialized.
  Future<void> waitUntilReady() async {
    if (_ready || !_browsingEnabled || _synchronize == null) return;
    if (!_started) unawaited(_attempt());
    final completer = _readyCompleter;
    if (completer == null) return;
    await completer.future;
  }

  Future<void> _attempt() {
    final synchronize = _synchronize;
    if (!_browsingEnabled || _ready || synchronize == null) {
      return Future<void>.value();
    }
    final active = _inFlight;
    if (active != null) return active;

    final sessionGeneration = _sessionGeneration;
    final hasVerifiedLocalCatalog = _hasVerifiedLocalCatalog;
    _started = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _hideTimer?.cancel();
    _hideTimer = null;

    final completed = Completer<void>();
    final request = completed.future;
    _inFlight = request;

    unawaited(() async {
      var showNotice = true;
      try {
        // A valid on-disk catalogue is the normal app-start path. Check it
        // before showing a banner; this callback must never perform network I/O.
        if (hasVerifiedLocalCatalog != null) {
          showNotice = !(await hasVerifiedLocalCatalog());
        }
      } catch (_) {
        // Fail open: if local readiness cannot be established, show progress
        // while the normal bootstrap path attempts to recover the catalogue.
        showNotice = true;
      }

      if (!_browsingEnabled || sessionGeneration != _sessionGeneration) {
        return;
      }
      _phase = showNotice ? SourceCatalogSyncPhase.syncing : SourceCatalogSyncPhase.idle;
      _visible = showNotice;
      _lastError = null;
      if (showNotice) notifyListeners();

      try {
        await synchronize();
        if (!_browsingEnabled || sessionGeneration != _sessionGeneration) {
          return;
        }
        _ready = true;
        _phase = showNotice ? SourceCatalogSyncPhase.success : SourceCatalogSyncPhase.idle;
        _visible = showNotice;
        _lastError = null;
        final readyCompleter = _readyCompleter;
        if (readyCompleter != null && !readyCompleter.isCompleted) {
          readyCompleter.complete();
        }
        notifyListeners();
        if (showNotice) {
          _hideTimer = Timer(successVisibleDuration, () {
            if (!_browsingEnabled ||
                sessionGeneration != _sessionGeneration) {
              return;
            }
            _visible = false;
            _phase = SourceCatalogSyncPhase.idle;
            notifyListeners();
          });
        }
      } catch (error) {
        if (!_browsingEnabled || sessionGeneration != _sessionGeneration) {
          return;
        }
        _lastError = error.toString();
        _phase = SourceCatalogSyncPhase.syncing;
        _visible = true;
        notifyListeners();
        _retryTimer = Timer(retryDelay, () {
          _retryTimer = null;
          unawaited(_attempt());
        });
      } finally {
        if (identical(_inFlight, request)) {
          _inFlight = null;
          // If the session changed while an old request was in flight and a
          // new browsing session is already active, run a fresh handshake for
          // that session rather than accepting stale completion.
          if (_browsingEnabled &&
              !_ready &&
              sessionGeneration != _sessionGeneration) {
            scheduleMicrotask(() => unawaited(_attempt()));
          }
        }
        if (!completed.isCompleted) completed.complete();
      }
    }());

    return request;
  }

  @override
  void dispose() {
    _sessionGeneration++;
    _retryTimer?.cancel();
    _hideTimer?.cancel();
    final completer = _readyCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    super.dispose();
  }
}

/// Presents source-catalog activity through ScaffoldMessenger rather than an
/// absolute-position overlay. MaterialBanner reserves layout space and follows
/// the active route without covering buttons, app bars, or navigation controls.
class SourceCatalogSyncNotice extends StatefulWidget {
  const SourceCatalogSyncNotice({
    required this.child,
    required this.identity,
    super.key,
  });

  final Widget child;
  final ValueListenable<String?> identity;

  @override
  State<SourceCatalogSyncNotice> createState() =>
      _SourceCatalogSyncNoticeState();
}

class _SourceCatalogSyncNoticeState extends State<SourceCatalogSyncNotice> {
  final SourceCatalogBootstrapRuntime _runtime =
      SourceCatalogBootstrapRuntime.instance;
  ScaffoldMessengerState? _messenger;
  Timer? _identityRefreshTimer;
  bool _bannerShown = false;

  @override
  void initState() {
    super.initState();
    widget.identity.addListener(_onIdentityChanged);
    _runtime.addListener(_schedulePresentationUpdate);
  }

  @override
  void didUpdateWidget(SourceCatalogSyncNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identity != widget.identity) {
      oldWidget.identity.removeListener(_onIdentityChanged);
      widget.identity.addListener(_onIdentityChanged);
      _onIdentityChanged();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
    _schedulePresentationUpdate();
  }

  /// SessionGate clears all banners when identity changes to protect private
  /// account messages. Re-present only the public source-setup notice on the
  /// following frame, after that cleanup has completed.
  void _onIdentityChanged() {
    _identityRefreshTimer?.cancel();
    _identityRefreshTimer = null;
    _bannerShown = false;

    if (widget.identity.value == null) {
      // Returning to the sign-in gate must not leave a source notice or any
      // account-scoped material message visible.
      _messenger?.clearMaterialBanners();
      _messenger?.removeCurrentMaterialBanner();
      return;
    }

    // SessionGate clears private banners in its next-frame callback. Delay
    // the public source notice until that cleanup has left the messenger.
    _identityRefreshTimer = Timer(const Duration(milliseconds: 80), () {
      if (!mounted) return;
      _schedulePresentationUpdate();
    });
  }

  void _schedulePresentationUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _presentNotice();
    });
  }

  void _presentNotice() {
    final messenger = ScaffoldMessenger.maybeOf(context) ?? _messenger;
    if (messenger == null) return;
    _messenger = messenger;

    final shouldShow = _runtime.isBrowsingEnabled &&
        _runtime.isVisible &&
        _runtime.phase == SourceCatalogSyncPhase.syncing;
    if (shouldShow && !_bannerShown) {
      final theme = Theme.of(context);
      messenger.showMaterialBanner(
        MaterialBanner(
          backgroundColor: theme.colorScheme.surfaceContainerLow,
          surfaceTintColor: theme.colorScheme.surfaceTint,
          dividerColor: theme.colorScheme.outlineVariant,
          elevation: 1,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
          leadingPadding: const EdgeInsetsDirectional.only(end: 12),
          leading: SizedBox(
            width: 18,
            height: 18,
            child: _runtime.lastError == null
                ? CircularProgressIndicator(
                    strokeWidth: 2,
                    color: theme.colorScheme.primary,
                  )
                : Icon(
                    Icons.cloud_sync_outlined,
                    size: 19,
                    color: theme.colorScheme.primary,
                  ),
          ),
          content: Text(
            _runtime.lastError == null
                ? 'جارٍ تحديث مصادر التشغيل'
                : 'تعذّر تحديث المصادر؛ ستتم إعادة المحاولة تلقائيًا',
            style: theme.textTheme.bodyMedium,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () {
                messenger.hideCurrentMaterialBanner();
                _bannerShown = false;
              },
              child: const Text('إخفاء'),
            ),
          ],
        ),
      );
      _bannerShown = true;
    } else if (!shouldShow && _bannerShown) {
      messenger.hideCurrentMaterialBanner();
      _bannerShown = false;
    }
  }

  @override
  void dispose() {
    _identityRefreshTimer?.cancel();
    widget.identity.removeListener(_onIdentityChanged);
    _runtime.removeListener(_schedulePresentationUpdate);
    if (_bannerShown) _messenger?.hideCurrentMaterialBanner();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
