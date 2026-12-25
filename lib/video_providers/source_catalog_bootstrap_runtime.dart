import 'dart:async';

import 'package:flutter/material.dart';

import '../mobile/widgets/home_header.dart';

enum SourceCatalogSyncPhase { idle, syncing, success }

/// Coordinates the first complete source-catalog load before playback or
/// download can start, and keeps retrying while the app is foregrounded.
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
  Future<void>? _inFlight;
  Completer<void>? _readyCompleter;
  Timer? _retryTimer;
  Timer? _hideTimer;

  SourceCatalogSyncPhase _phase = SourceCatalogSyncPhase.idle;
  bool _ready = false;
  bool _started = false;
  bool _visible = false;
  String? _lastError;

  SourceCatalogSyncPhase get phase => _phase;
  bool get isReady => _ready;
  bool get isConfigured => _synchronize != null;
  bool get isVisible => _visible;
  String? get lastError => _lastError;

  /// Installs the app-specific startup handshake after session restoration.
  void configure(Future<void> Function() synchronize) {
    _retryTimer?.cancel();
    _hideTimer?.cancel();
    _synchronize = synchronize;
    _readyCompleter = Completer<void>();
    _inFlight = null;
    _phase = SourceCatalogSyncPhase.syncing;
    _ready = false;
    _started = false;
    _visible = true;
    _lastError = null;
    notifyListeners();
  }

  Future<void> start() => _attempt();

  /// Connectivity events call this immediately when a network interface
  /// returns; the request itself still decides whether Internet is reachable.
  Future<void> onNetworkAvailable() => _attempt();

  /// A failed startup handshake is retried again when the app resumes.
  Future<void> onResume() => _attempt();

  /// Optional wait seam for callers that must wait instead of rejecting an
  /// action while the source catalogue is still being initialized.
  Future<void> waitUntilReady() async {
    if (_ready || _synchronize == null) return;
    if (!_started) unawaited(_attempt());
    final completer = _readyCompleter;
    if (completer == null) return;
    await completer.future;
  }

  Future<void> _attempt() {
    final synchronize = _synchronize;
    if (_ready || synchronize == null) return Future<void>.value();
    final active = _inFlight;
    if (active != null) return active;

    _started = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _hideTimer?.cancel();
    _hideTimer = null;
    _phase = SourceCatalogSyncPhase.syncing;
    _visible = true;
    _lastError = null;
    notifyListeners();

    final completed = Completer<void>();
    final request = completed.future;
    _inFlight = request;

    unawaited(() async {
      try {
        await synchronize();
        _ready = true;
        _phase = SourceCatalogSyncPhase.success;
        _visible = true;
        _lastError = null;
        final readyCompleter = _readyCompleter;
        if (readyCompleter != null && !readyCompleter.isCompleted) {
          readyCompleter.complete();
        }
        notifyListeners();
        _hideTimer = Timer(successVisibleDuration, () {
          _visible = false;
          _phase = SourceCatalogSyncPhase.idle;
          notifyListeners();
        });
      } catch (error) {
        _lastError = error.toString();
        _phase = SourceCatalogSyncPhase.syncing;
        _visible = true;
        notifyListeners();
        _retryTimer = Timer(retryDelay, () {
          unawaited(_attempt());
        });
      } finally {
        if (identical(_inFlight, request)) _inFlight = null;
        if (!completed.isCompleted) completed.complete();
      }
    }());

    return request;
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _hideTimer?.cancel();
    super.dispose();
  }
}

/// App-wide status strip. It is overlaid by the root MaterialApp so it remains
/// visible on every page rather than being owned by Viewing Insights.
class SourceCatalogSyncBanner extends StatelessWidget {
  const SourceCatalogSyncBanner({
    this.television = false,
    super.key,
  });

  final bool television;

  @override
  Widget build(BuildContext context) {
    final runtime = SourceCatalogBootstrapRuntime.instance;
    return AnimatedBuilder(
      animation: runtime,
      builder: (context, _) {
        if (!runtime.isVisible) return const SizedBox.shrink();
        final complete = runtime.phase == SourceCatalogSyncPhase.success;
        final color = complete ? Colors.green.shade700 : Colors.red.shade700;
        final top = MediaQuery.of(context).padding.top +
            (television ? 72.0 : HomeHeader.barHeight + 4.0);

        return Positioned(
          top: top,
          left: television ? 28 : 16,
          right: television ? 28 : 16,
          child: IgnorePointer(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: television ? 42 : 36,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(20),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 12,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  if (complete)
                    const Icon(
                      Icons.check_circle_rounded,
                      color: Colors.white,
                      size: 18,
                    )
                  else
                    const SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    ),
                  const SizedBox(width: 9),
                  Text(
                    complete ? 'اكتملت المزامنة' : 'جاري المزامنة',
                    textDirection: TextDirection.rtl,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
