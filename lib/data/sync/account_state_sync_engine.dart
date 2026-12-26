import 'dart:convert';
import 'dart:math';

import '../../core/storage/kv_store.dart';
import '../sources/laravel_api.dart';
import 'account_state_local_store.dart';

/// Reconciles device-local account state with Laravel using optimistic
/// revisions. It never lets an older device replace a newer remote snapshot.
class AccountStateSyncEngine {
  AccountStateSyncEngine({
    required this.api,
    required this.store,
    required this.localStore,
  });

  final LaravelApi api;
  final KvStore store;
  final AccountStateLocalStore localStore;

  static const List<String> collections = <String>[
    'search_history',
    'manga_state',
    'account_preferences',
  ];

  String _revisionKey(String owner, String collection) =>
      'sync.$owner.account_state.$collection.revision';

  String _baseKey(String owner, String collection) =>
      'sync.$owner.account_state.$collection.base';

  String _newOperationId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  dynamic _canonicalize(dynamic value) {
    if (value is List) return value.map(_canonicalize).toList(growable: false);
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return <String, dynamic>{
        for (final key in keys) key: _canonicalize(value[key]),
      };
    }
    return value;
  }

  bool _same(Map<String, dynamic> left, Map<String, dynamic> right) =>
      jsonEncode(_canonicalize(left)) == jsonEncode(_canonicalize(right));

  Map<String, dynamic> _payload(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  /// Pulls each account collection, merges it with the current device snapshot
  /// and uploads only when the merged snapshot differs from the server.
  Future<void> sync(String owner, bool Function() current) async {
    if (owner.startsWith('user:') == false || current() == false) return;

    for (final collection in collections) {
      if (current() == false) return;

      final local = await localStore.load(owner, collection);
      if (current() == false) return;

      final baseRaw = store.getJson(_baseKey(owner, collection));
      final lastSynced = baseRaw is Map
          ? Map<String, dynamic>.from(baseRaw)
          : null;

      final pull = await api.request(
        '/sync/account-state',
        method: 'POST',
        data: <String, dynamic>{
          'collection': collection,
          'since_revision': 0,
        },
      );
      if (current() == false) return;

      var serverRevision = (pull['server_revision'] as num?)?.toInt() ?? 0;
      var remote = _payload(pull['payload']);
      var merged = localStore.merge(collection, local, remote, lastSynced);

      var converged = false;
      for (var attempt = 0; attempt < 4; attempt++) {
        if (current() == false) return;
        if (_same(merged, remote)) {
          converged = true;
          break;
        }

        final push = await api.request(
          '/sync/account-state',
          method: 'POST',
          data: <String, dynamic>{
            'collection': collection,
            'base_revision': serverRevision,
            'operation_id': _newOperationId(),
            'payload': merged,
          },
        );
        if (current() == false) return;

        if (push['conflict'] == true) {
          serverRevision = (push['server_revision'] as num?)?.toInt() ?? serverRevision;
          remote = _payload(push['payload']);
          merged = localStore.merge(collection, local, remote, lastSynced);
          continue;
        }

        serverRevision = (push['server_revision'] as num?)?.toInt() ?? serverRevision;
        remote = _payload(push['payload']);
        merged = localStore.merge(collection, merged, remote, merged);
        converged = true;
        break;
      }

      // A final optimistic-lock conflict is not a successful sync. Do not
      // advance local base/revision markers or apply an unaccepted snapshot.
      if (!converged && _same(merged, remote)) converged = true;
      if (!converged) {
        throw StateError(
          'Account-state sync did not converge for $collection after 4 attempts.',
        );
      }
      if (current() == false) return;
      await localStore.apply(owner, collection, merged);
      await store.setInt(_revisionKey(owner, collection), serverRevision);
      await store.setJson(_baseKey(owner, collection), merged);
      await store.setInt(
        'sync.$owner.account_state.$collection.last_synced',
        DateTime.now().toUtc().millisecondsSinceEpoch,
      );
    }
  }

  Future<void> uploadOnly(String owner, bool Function() current) async {
    if (!owner.startsWith('user:') || !current()) return;

    for (final collection in collections) {
      if (!current()) return;
      final local = await localStore.load(owner, collection);
      if (!current()) return;
      final baseRaw = store.getJson(_baseKey(owner, collection));
      final base = baseRaw is Map
          ? Map<String, dynamic>.from(baseRaw)
          : <String, dynamic>{};
      if (_same(local, base)) continue;

      final revision = store.getInt(_revisionKey(owner, collection)) ?? 0;
      final result = await api.request(
        '/sync/account-state',
        method: 'POST',
        data: <String, dynamic>{
          'collection': collection,
          'base_revision': revision,
          'operation_id': _newOperationId(),
          'base_payload': base,
          'payload': local,
          'upload_only': true,
        },
      );
      if (!current()) return;
      if (result['success'] != true ||
          result['upload_only'] != true ||
          result['server_revision'] is! num ||
          result['payload'] != null) {
        throw FormatException('Invalid upload-only account-state response for $collection.');
      }

      await store.setInt(
          _revisionKey(owner, collection),
          (result['server_revision'] as num).toInt());
      await store.setJson(_baseKey(owner, collection), local);
      await store.setInt(
        'sync.$owner.account_state.$collection.last_synced',
        DateTime.now().toUtc().millisecondsSinceEpoch,
      );
    }
  }


  Future<void> clearLocal(String owner) async {
    await store.removePrefix('sync.$owner.account_state.');
  }
}
