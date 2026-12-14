import 'dart:async';

/// Coordinates writes to owner-scoped local stores during account transfer.
///
/// Regular mutations may run concurrently. An exclusive operation pauses new
/// mutations, waits for already-started mutations to finish, and then runs
/// without external writes until it completes. Nested mutations from the
/// exclusive operation are allowed so the transfer can use the same stores.
class OwnerTransferGate {
  OwnerTransferGate._();

  static final Object _writeZoneKey = Object();
  static final Object _exclusiveZoneKey = Object();

  static bool get isExclusiveInCurrentZone =>
      Zone.current[_exclusiveZoneKey] == true;

  static bool _exclusive = false;
  static int _activeWrites = 0;
  static Completer<void>? _exclusiveReleased;
  static Completer<void>? _activeWritesDrained;

  /// Runs a local mutation while participating in the owner-transfer barrier.
  static Future<T> write<T>(Future<T> Function() mutation) async {
    if (Zone.current[_writeZoneKey] == true ||
        Zone.current[_exclusiveZoneKey] == true) {
      return await mutation();
    }

    while (_exclusive) {
      final released = _exclusiveReleased!;
      await released.future;
    }

    _activeWrites++;
    try {
      return await runZoned<Future<T>>(
        mutation,
        zoneValues: <Object, Object?>{_writeZoneKey: true},
      );
    } finally {
      _activeWrites--;
      if (_activeWrites == 0) {
        _activeWritesDrained?.complete();
        _activeWritesDrained = null;
      }
    }
  }

  /// Pauses external writes and waits for in-flight mutations to drain.
  ///
  /// Do not acquire this barrier from inside [write]; doing so would attempt
  /// to upgrade an active mutation and could deadlock. Nested exclusive calls
  /// from the current exclusive operation are re-entrant.
  static Future<T> exclusive<T>(Future<T> Function() operation) async {
    if (Zone.current[_exclusiveZoneKey] == true) {
      return await operation();
    }
    if (Zone.current[_writeZoneKey] == true) {
      throw StateError(
        'Cannot acquire the owner-transfer barrier from inside a mutation.',
      );
    }

    while (_exclusive) {
      final released = _exclusiveReleased!;
      await released.future;
    }

    _exclusive = true;
    final released = Completer<void>();
    _exclusiveReleased = released;

    if (_activeWrites > 0) {
      final drained = Completer<void>();
      _activeWritesDrained = drained;
      await drained.future;
    }

    try {
      return await runZoned<Future<T>>(
        operation,
        zoneValues: <Object, Object?>{
          _writeZoneKey: true,
          _exclusiveZoneKey: true,
        },
      );
    } finally {
      _exclusive = false;
      _activeWritesDrained = null;
      _exclusiveReleased = null;
      released.complete();
    }
  }
}
