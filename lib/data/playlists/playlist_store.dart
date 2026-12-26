import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../sync/library_scope.dart';
import 'playlist.dart';
import 'playlist_replay.dart';
import '../../core/storage/owner_transfer_gate.dart';

/// One account's custom lists on this device, in their own database file
/// beside the bookmark ones, so My List's tables are never touched.
///
/// It keeps three things apart: the lists as Laravel last confirmed them,
/// the edits made since that it has not answered yet, and the revision the
/// confirmed copy is at. A sync replaces the first and third together and
/// drops the answered edits in the same transaction, so a crash can never
/// leave an edit both applied and still queued, or the checkpoint ahead of
/// the rows it describes.
class PlaylistStore {
  PlaylistStore(this.database, {this.owner = 'legacy'});

  final Database database;
  final String owner;

  static final Map<String, Future<PlaylistStore>> _stores = {};

  static const _lists = 'playlists';
  static const _items = 'playlist_items';
  static const _queue = 'playlist_operations';
  static const _meta = 'playlist_meta';
  static const _checkpointKey = 'checkpoint';
  static const _transferPendingPrefix = 'transfer.pending:';
  static const _transferRejectedPrefix = 'transfer.rejected:';
  static const _transferConflictPrefix = 'transfer.conflict:';
  static const _transferSnapshotPrefix = 'transfer.snapshot:';
  static const _transferNamespace = '72f03e2a-4c86-5db1-9b42-12d391e8a670';

  /// Checks whether the owner-scoped playlist database already exists.
  static Future<bool> databaseFileExists(String owner) async {
    final directory = await getApplicationDocumentsDirectory();
    final path =
        LibraryScope.filename('${directory.path}playlists.db', owner);
    return File(path).exists();
  }

  /// The store for [owner], opened once per run.
  static Future<PlaylistStore> forOwner(String owner) {
    final key = LibraryScope.enabled ? owner : 'legacy';
    return _stores.putIfAbsent(key, () => open(owner: owner));
  }

  static Future<PlaylistStore> open(
      {required String owner, String? directoryPath}) async {
    final directory = directoryPath == null
        ? await getApplicationDocumentsDirectory()
        : Directory(directoryPath);
    final path = LibraryScope.filename('${directory.path}playlists.db', owner);
    final database = await OwnerTransferGate.write(
      () => openDatabase(path, version: 2, onCreate: _create, onUpgrade: _upgrade),
    );
    return PlaylistStore(database, owner: owner);
  }

  /// Version 2 keeps each list's share link. Lists confirmed before it have
  /// none, so the checkpoint goes and the next sync reads every list again.
  static Future<void> _upgrade(Database db, int from, int to) async {
    if (from < 2) {
      await db.execute('ALTER TABLE $_lists ADD COLUMN share_code TEXT');
      await db.execute('ALTER TABLE $_lists ADD COLUMN share_url TEXT');
      await db.delete(_meta,
          where: 'key = ?', whereArgs: <Object?>[_checkpointKey]);
    }
  }

  static Future<void> _create(Database db, int version) async {
    await db.execute('CREATE TABLE $_lists(id TEXT PRIMARY KEY, name TEXT, '
        'description TEXT, version INTEGER, source_provider TEXT, '
        'source_id TEXT, created_at TEXT, share_code TEXT, share_url TEXT)');
    await db.execute('CREATE TABLE $_items(playlist_id TEXT, media_type TEXT, '
        'media_id INTEGER, position INTEGER, title TEXT, poster_path TEXT, '
        'backdrop_path TEXT, vote_average REAL, release_date TEXT, '
        'genre_ids TEXT, added_at TEXT, '
        'PRIMARY KEY(playlist_id, media_type, media_id))');
    await db.execute('CREATE TABLE $_queue(seq INTEGER PRIMARY KEY '
        'AUTOINCREMENT, operation_id TEXT UNIQUE, body TEXT)');
    await db.execute('CREATE TABLE $_meta(key TEXT PRIMARY KEY, value TEXT)');
  }


  static List<int> _uuidBytes(String value) {
    final compact = value.replaceAll('-', '');
    if (compact.length != 32) {
      throw ArgumentError.value(value, 'value', 'Expected a UUID.');
    }
    return <int>[
      for (var index = 0; index < compact.length; index += 2)
        int.parse(compact.substring(index, index + 2), radix: 16),
    ];
  }

  String _transferUuid(String targetOwner, String playlistId, String purpose) {
    final name =
        'raven23-playlist-transfer-v1|$owner|$targetOwner|$playlistId|$purpose';
    final bytes = sha1
        .convert(<int>[
          ..._uuidBytes(_transferNamespace),
          ...utf8.encode(name),
        ])
        .bytes
        .take(16)
        .toList();
    bytes[6] = (bytes[6] & 0x0f) | 0x50;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    return hex.substring(0, 8) + '-' + hex.substring(8, 12) + '-' +
        hex.substring(12, 16) + '-' + hex.substring(16, 20) + '-' +
        hex.substring(20, 32);
  }

  static Object? _canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return <String, Object?>{
        for (final key in keys) key: _canonical(value[key]),
      };
    }
    if (value is List) return value.map(_canonical).toList();
    return value;
  }

  static String _fingerprint({
    required List<Map<String, Object?>> lists,
    required List<Map<String, Object?>> items,
    required List<Map<String, Object?>> operations,
  }) {
    final canonicalLists = lists.map(_canonical).toList()
      ..sort((left, right) {
        final leftId = ((left as Map)['id'] ?? '').toString();
        final rightId = ((right as Map)['id'] ?? '').toString();
        return leftId.compareTo(rightId);
      });
    final canonicalItems = items.map(_canonical).toList()
      ..sort((left, right) {
        final a = left as Map;
        final b = right as Map;
        final aKey = [
          a['playlist_id'],
          a['media_type'],
          a['media_id'],
          a['position'],
        ].join('|');
        final bKey = [
          b['playlist_id'],
          b['media_type'],
          b['media_id'],
          b['position'],
        ].join('|');
        return aKey.compareTo(bKey);
      });
    return sha256
        .convert(utf8.encode(jsonEncode(<String, Object?>{
          'lists': canonicalLists,
          'items': canonicalItems,
          'operations': operations.map(_canonical).toList(),
        })))
        .toString();
  }

  Future<String> _currentFingerprint({DatabaseExecutor? executor}) async {
    final db = executor ?? database;
    final lists = (await db.query(_lists, orderBy: 'id'))
        .map(Map<String, Object?>.from)
        .toList();
    final items = (await db.query(
      _items,
      orderBy: 'playlist_id, position, media_type, media_id',
    )).map(Map<String, Object?>.from).toList();
    final queueRows = await db.query(_queue, orderBy: 'seq');
    final operations = queueRows
        .map((row) => <String, Object?>{
              'operation_id': row['operation_id'],
              'body': row['body'],
            })
        .toList();
    return _fingerprint(lists: lists, items: items, operations: operations);
  }

  static List<int> _genreIds(Object? value) {
    try {
      final decoded = value is String ? jsonDecode(value) : value;
      if (decoded is List) {
        return <int>[
          for (final item in decoded)
            if (item is num && item.toInt() > 0) item.toInt(),
        ];
      }
    } catch (_) {
      // A malformed legacy genre cache must not corrupt a transfer.
    }
    return const <int>[];
  }

  Future<void> _saveTransferConflict(
    PlaylistStore account,
    String key,
    Map<String, Object?> details,
  ) =>
      account.database.insert(
        _meta,
        <String, Object?>{
          'key': _transferConflictPrefix + key,
          'value': jsonEncode(details),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  static bool _entryRowsMatch(
    List<Map<String, Object?>> left,
    List<Map<String, Object?>> right,
  ) {
    if (left.length != right.length) return false;
    final unmatched = List<Map<String, Object?>>.from(right);
    for (final row in left) {
      final index = unmatched.indexWhere((candidate) {
        for (final key in const <String>[
          'playlist_id',
          'media_type',
          'media_id',
          'position',
          'title',
          'poster_path',
          'backdrop_path',
          'vote_average',
          'release_date',
          'genre_ids',
        ]) {
          final a = row[key];
          final b = candidate[key];
          if (a is num && b is num) {
            if (a.toDouble() != b.toDouble()) return false;
          } else if (a != b) {
            return false;
          }
        }
        return true;
      });
      if (index < 0) return false;
      unmatched.removeAt(index);
    }
    return unmatched.isEmpty;
  }

  /// The lists as they should look now.
  Future<List<Playlist>> read() async {
    final lists = await database.query(_lists);
    final items = await database.query(_items);
    return replayPlaylists(
      lists.map(PlaylistRecord.fromRow),
      items.map(PlaylistEntry.fromRow),
      await pending(),
    );
  }

  /// Saves [operation] before the screen shows it, so an edit survives the
  /// app closing before it reaches Laravel.
  Future<void> enqueue(PlaylistOperation operation) =>
      OwnerTransferGate.write(() async {
        await database.insert(
          _queue,
          <String, Object?>{
            'operation_id': operation.id,
            'body': operation.encode()
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      });

  /// Saves [operations] together, as one edit that made many.
  Future<void> enqueueAll(List<PlaylistOperation> operations) =>
      OwnerTransferGate.write(() async {
        await database.transaction((txn) async {
          for (final operation in operations) {
            await txn.insert(
              _queue,
              <String, Object?>{
                'operation_id': operation.id,
                'body': operation.encode()
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        });
      });

  /// Waiting edits, oldest first.
  Future<List<PlaylistOperation>> pending({int? limit}) async {
    final rows = await database.query(_queue, orderBy: 'seq', limit: limit);
    return rows
        .map((row) => PlaylistOperation.decode(row['body'] as String))
        .toList(growable: false);
  }

  Future<int> pendingCount() async =>
      Sqflite.firstIntValue(
          await database.rawQuery('SELECT COUNT(*) FROM $_queue')) ??
      0;

  /// True when this store contains data that requires an acknowledged
  /// playlist transfer. A missing API adapter must never permit source cleanup
  /// while lists, items, queued operations, or unresolved transfer conflicts
  /// remain.
  Future<bool> hasUnacceptedTransferData() async {
    final counts = await database.rawQuery('''
      SELECT
        (SELECT COUNT(*) FROM $_lists) AS lists,
        (SELECT COUNT(*) FROM $_items) AS items,
        (SELECT COUNT(*) FROM $_queue) AS operations,
        (SELECT COUNT(*) FROM $_meta WHERE key LIKE ?) AS conflicts,
        (SELECT COUNT(*) FROM $_meta WHERE key LIKE ?) AS pending_transfers
    ''', <Object?>[
      '$_transferConflictPrefix%',
      '$_transferPendingPrefix%',
    ]);
    if (counts.isEmpty) return true;
    final row = counts.single;
    return <String>[
      'lists',
      'items',
      'operations',
      'conflicts',
      'pending_transfers',
    ].any((key) => (row[key] as num? ?? 0) > 0);
  }

  /// The revision the confirmed copy is at; null before the first sync.
  Future<int?> checkpoint() async {
    final rows = await database.query(_meta,
        where: 'key = ?', whereArgs: <Object?>[_checkpointKey], limit: 1);
    return rows.isEmpty ? null : int.tryParse('${rows.first['value']}');
  }

  /// Applies one complete answer from Laravel: every page of it.
  ///
  /// A [full] answer is the whole confirmed state, so it replaces what is
  /// here; otherwise only the lists and titles it names change, a deleted
  /// list taking its titles with it. [answered] are the edits Laravel took or
  /// refused, which stop being replayed either way.
  Future<void> apply({
    required bool full,
    required int revision,
    required List<PlaylistRecordChange> lists,
    required List<PlaylistEntryChange> items,
    required Iterable<String> answered,
    Map<String, String> operationStatuses = const <String, String>{},
  }) => OwnerTransferGate.write(() async {
    await database.transaction((txn) async {
      final localRows = <String, Map<String, Object?>>{};
      if (full) {
        for (final row in await txn.query(_lists)) {
          localRows[row['id'] as String] = Map<String, Object?>.from(row);
        }
        await txn.delete(_lists);
        await txn.delete(_items);
      }
      for (final change in lists) {
        if (change.deleted) {
          await txn.delete(_lists,
              where: 'id = ?', whereArgs: <Object?>[change.record.id]);
          await txn.delete(_items,
              where: 'playlist_id = ?', whereArgs: <Object?>[change.record.id]);
        } else {
          final id = change.record.id;
          final oldRows = await txn.query(
            _lists,
            where: 'id = ?',
            whereArgs: <Object?>[id],
            limit: 1,
          );
          final old = localRows[id] ??
              (oldRows.isEmpty ? null : Map<String, Object?>.from(oldRows.single));
          final row = change.record.toRow();
          if (old != null) {
            for (final key in const <String>['source_provider', 'source_id']) {
              if (row[key] == null && old[key] != null) row[key] = old[key];
            }
            if (row['share_code'] == null && old['share_code'] != null) {
              row['share_code'] = old['share_code'];
              row['share_url'] = old['share_url'];
            }
          }
          await txn.insert(_lists, row,
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      for (final change in items) {
        final entry = change.entry;
        if (change.deleted) {
          await txn.delete(_items,
              where: 'playlist_id = ? AND media_type = ? AND media_id = ?',
              whereArgs: <Object?>[
                entry.playlistId,
                entry.mediaType,
                entry.mediaId
              ]);
        } else {
          await txn.insert(_items, entry.toRow(),
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      for (final entry in operationStatuses.entries) {
        final pendingKey = _transferPendingPrefix + entry.key;
        final pending = await txn.query(
          _meta,
          where: 'key = ?',
          whereArgs: <Object?>[pendingKey],
          limit: 1,
        );
        if (pending.isEmpty) continue;
        if (entry.value == 'applied') {
          await txn.delete(
            _meta,
            where: 'key = ?',
            whereArgs: <Object?>[pendingKey],
          );
        } else if (entry.value == 'rejected') {
          await txn.insert(
            _meta,
            <String, Object?>{
              'key': _transferRejectedPrefix + entry.key,
              'value': 'rejected',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          await txn.delete(
            _meta,
            where: 'key = ?',
            whereArgs: <Object?>[pendingKey],
          );
        }
      }
      for (final id in answered) {
        await txn.delete(_queue,
            where: 'operation_id = ?', whereArgs: <Object?>[id]);
      }
      await txn.insert(
        _meta,
        <String, Object?>{'key': _checkpointKey, 'value': '$revision'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  
  });

  /// Acknowledges upload-only operations without reading or replacing the
  /// confirmed playlist snapshot or advancing its pull checkpoint.
  Future<void> acknowledgeOperations({
    required Iterable<String> answered,
    Map<String, String> operationStatuses = const <String, String>{},
  }) => OwnerTransferGate.write(() async {
    await database.transaction((txn) async {
      for (final entry in operationStatuses.entries) {
        final pendingKey = _transferPendingPrefix + entry.key;
        final pending = await txn.query(
          _meta,
          where: 'key = ?',
          whereArgs: <Object?>[pendingKey],
          limit: 1,
        );
        if (pending.isEmpty) continue;
        if (entry.value == 'applied') {
          await txn.delete(_meta,
              where: 'key = ?', whereArgs: <Object?>[pendingKey]);
        } else if (entry.value == 'rejected') {
          await txn.insert(
            _meta,
            <String, Object?>{
              'key': _transferRejectedPrefix + entry.key,
              'value': 'rejected',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          await txn.delete(_meta,
              where: 'key = ?', whereArgs: <Object?>[pendingKey]);
        }
      }
      for (final id in answered) {
        await txn.delete(_queue,
            where: 'operation_id = ?', whereArgs: <Object?>[id]);
      }
    });
  });


  /// Records what Laravel said about a list's sharing straight away, ahead
  /// of the sync that would bring it, so the link can be shown at once.
  Future<void> saveRecord(PlaylistRecord record) =>
      OwnerTransferGate.write(() async {
        await database.update(
          _lists,
          <String, Object?>{
            'share_code': record.shareCode,
            'share_url': record.shareUrl,
          },
          where: 'id = ?',
          whereArgs: <Object?>[record.id],
        );
      });

  /// Forgets the checkpoint, so the next sync asks for everything.
  Future<void> resetCheckpoint() => OwnerTransferGate.write(() async {
        await database
            .delete(_meta, where: 'key = ?', whereArgs: <Object?>[_checkpointKey]);
      });

  /// Copies confirmed rows and queued operations without destroying the source.
  /// The result contains only aggregate identifiers and a content fingerprint;
  /// the caller persists it until the destination acknowledges every operation.
  Future<Map<String, Object?>> moveInto(PlaylistStore account) => OwnerTransferGate.write(() async {
    if (identical(database, account.database)) {
      return <String, Object?>{
        'fingerprint': await _currentFingerprint(),
        'list_ids': <String>[],
        'transfer_operation_ids': <String>[],
        'source_counts': <String, int>{'lists': 0, 'items': 0, 'operations': 0},
      };
    }

    final sourceLists = (await database.query(_lists, orderBy: 'id'))
        .map(Map<String, Object?>.from)
        .toList();
    final sourceItems = (await database.query(
      _items,
      orderBy: 'playlist_id, position, media_type, media_id',
    )).map(Map<String, Object?>.from).toList();
    final queueRows = await database.query(_queue, orderBy: 'seq');
    final sourceQueue = queueRows
        .map((row) => <String, Object?>{
              'operation_id': row['operation_id'],
              'body': row['body'],
            })
        .toList();
    final sourceOperations = queueRows
        .map((row) => PlaylistOperation.decode(row['body'] as String))
        .toList(growable: false);
    final sourceIds = sourceLists.map((row) => row['id'] as String).toSet();
    final sourceVisibleById = <String, Playlist>{
      for (final list in await read()) list.id: list,
    };
    final targetVisibleById = <String, Playlist>{
      for (final list in await account.read()) list.id: list,
    };

    if (sourceItems.any((row) =>
        !sourceIds.contains(row['playlist_id'] as String?))) {
      throw StateError('Playlist transfer source contains an orphan item.');
    }

    final fingerprint =
        _fingerprint(lists: sourceLists, items: sourceItems, operations: sourceQueue);
    final targetLists = await account.database.query(_lists);
    final targetItems = await account.database.query(_items);
    final targetQueueRows = await account.database.query(_queue);
    final targetById = <String, Map<String, Object?>>{
      for (final row in targetLists)
        row['id'] as String: Map<String, Object?>.from(row),
    };
    final targetItemsByList = <String, List<Map<String, Object?>>>{};
    for (final row in targetItems.map(Map<String, Object?>.from)) {
      (targetItemsByList[row['playlist_id'] as String] ??= <Map<String, Object?>>[])
          .add(row);
    }
    final targetQueueById = <String, String>{
      for (final row in targetQueueRows)
        row['operation_id'] as String: row['body'] as String,
    };
    final previousSnapshotRows = await account.database.query(
      _meta,
      where: 'key = ?',
      whereArgs: <Object?>[_transferSnapshotPrefix + owner],
      limit: 1,
    );
    final previousTransferIds = <String>{};
    if (previousSnapshotRows.isNotEmpty) {
      try {
        final previous = jsonDecode(
          previousSnapshotRows.single['value'] as String,
        );
        if (previous is Map && previous['transfer_operation_ids'] is List) {
          previousTransferIds.addAll(
            (previous['transfer_operation_ids'] as List).whereType<String>(),
          );
        }
      } catch (_) {
        throw StateError('Stored playlist transfer snapshot is corrupt.');
      }
    }

    final generatedBefore = <PlaylistOperation>[];
    final generatedAfter = <PlaylistOperation>[];
    final queuedAddKeys = <String>{
      for (final operation in sourceOperations)
        if (operation.action == PlaylistOperation.add)
          operation.playlistId + '|' + operation.fields['media_type'].toString() +
              '|' + operation.fields['media_id'].toString(),
    };
    final queuedRemoveKeys = <String>{
      for (final operation in sourceOperations)
        if (operation.action == PlaylistOperation.remove)
          operation.playlistId + '|' + operation.fields['media_type'].toString() +
              '|' + operation.fields['media_id'].toString(),
    };
    final uuidPattern = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    );

    for (final source in sourceLists) {
      final id = source['id'] as String;
      if (!uuidPattern.hasMatch(id)) {
        await _saveTransferConflict(
          account,
          'playlist:' + id,
          <String, Object?>{
            'type': 'playlist_id_is_not_a_uuid',
            'playlist_id': id,
          },
        );
        throw PlaylistTransferConflictException(id);
      }
      final sourceForList =
          sourceItems.where((row) => row['playlist_id'] == id).toList();
      final existing = targetById[id];
      final waiting =
          sourceOperations.where((operation) => operation.playlistId == id).toList();
      final hasCreate =
          waiting.any((operation) => operation.action == PlaylistOperation.create);
      final hasDelete =
          waiting.any((operation) => operation.action == PlaylistOperation.delete);

      if (existing != null) {
        final destinationItems =
            targetItemsByList[id] ?? <Map<String, Object?>>[];
        final sourceVisible = sourceVisibleById[id];
        final targetVisible = targetVisibleById[id];
        final coreMatches = sourceVisible != null &&
            targetVisible != null &&
            sourceVisible.name == targetVisible.name &&
            sourceVisible.description == targetVisible.description &&
            _entryRowsMatch(
              sourceVisible.entries.map((entry) => entry.toRow()).toList(),
              targetVisible.entries.map((entry) => entry.toRow()).toList(),
            );
        final metadataConflict = const <String>[
          'source_provider',
          'source_id',
          'share_code',
          'share_url',
        ].any((key) =>
            source[key] != null &&
            existing[key] != null &&
            source[key] != existing[key]);
        if (!coreMatches || metadataConflict) {
          await _saveTransferConflict(
            account,
            'playlist:' + id,
            <String, Object?>{
              'type': 'playlist_id_content_conflict',
              'playlist_id': id,
              'source': source,
              'destination': existing,
              'source_items': sourceForList,
              'destination_items': destinationItems,
            },
          );
          throw PlaylistTransferConflictException(id);
        }
      } else if (!hasCreate && !hasDelete) {
        final incompatible = waiting.where((operation) {
          if (operation.action != PlaylistOperation.update &&
              operation.action != PlaylistOperation.reorder) {
            return false;
          }
          final base = (operation.fields['base_version'] as num?)?.toInt();
          return base != 1;
        }).toList();
        if (incompatible.isNotEmpty) {
          await _saveTransferConflict(
            account,
            'playlist:' + id,
            <String, Object?>{
              'type': 'playlist_transfer_requires_version_decision',
              'playlist_id': id,
              'source_version': source['version'],
              'operations': <String>[for (final op in incompatible) op.id],
            },
          );
          throw PlaylistTransferConflictException(id);
        }
        generatedBefore.add(PlaylistOperation(
          id: _transferUuid(account.owner, id, 'playlist.create'),
          action: PlaylistOperation.create,
          playlistId: id,
          fields: <String, Object?>{
            'name': source['name'],
            if (source['description'] != null)
              'description': source['description'],
          },
          createdAt: source['created_at'] as String?,
        ));
      }

      if (!hasDelete) {
        for (final item in sourceForList) {
          final mediaType = item['media_type'] as String;
          final mediaId = (item['media_id'] as num).toInt();
          final key = id + '|' + mediaType + '|' + mediaId.toString();
          if (queuedAddKeys.contains(key) || queuedRemoveKeys.contains(key)) {
            continue;
          }
          final targetHasItem = (targetItemsByList[id] ?? const [])
              .any((candidate) =>
                  candidate['media_type'] == mediaType &&
                  (candidate['media_id'] as num).toInt() == mediaId);
          if (existing != null && targetHasItem) continue;
          final operation = PlaylistOperation(
            id: _transferUuid(
                account.owner, id, 'item.add:' + mediaType + ':' + mediaId.toString()),
            action: PlaylistOperation.add,
            playlistId: id,
            fields: <String, Object?>{
              'media_type': mediaType,
              'media_id': mediaId,
              'title': item['title'],
              'poster_path': item['poster_path'],
              'backdrop_path': item['backdrop_path'],
              'vote_average': item['vote_average'],
              'release_date': item['release_date'],
              'genre_ids': _genreIds(item['genre_ids']),
            },
            createdAt: item['added_at'] as String?,
          );
          if (hasCreate || existing != null) {
            generatedAfter.add(operation);
          } else {
            generatedBefore.add(operation);
          }
        }
      }
    }

    for (final row in sourceQueue) {
      final id = row['operation_id'] as String;
      final body = row['body'] as String;
      final existingBody = targetQueueById[id];
      final operation = sourceOperations.firstWhere(
        (candidate) => candidate.id == id,
      );
      if (!uuidPattern.hasMatch(id) ||
          !uuidPattern.hasMatch(operation.playlistId) ||
          existingBody != null && existingBody != body) {
        await _saveTransferConflict(
          account,
          'operation:' + id,
          <String, Object?>{
            'type': 'playlist_operation_id_reused',
            'operation_id': id,
          },
        );
        throw PlaylistTransferConflictException(id);
      }
    }

    final allOperations = <PlaylistOperation>[
      ...generatedBefore,
      ...sourceOperations,
      ...generatedAfter,
    ];
    final transferIds = <String>{
      ...previousTransferIds,
      for (final operation in allOperations) operation.id,
    };
    final listIds = <String>{
      ...sourceIds,
      for (final operation in sourceOperations) operation.playlistId,
    }.toList()
      ..sort();
    final snapshot = <String, Object?>{
      'fingerprint': fingerprint,
      'list_ids': listIds,
      'transfer_operation_ids': transferIds.toList()..sort(),
      'source_counts': <String, int>{
        'lists': sourceLists.length,
        'items': sourceItems.length,
        'operations': sourceOperations.length,
      },
    };

    for (final operation in allOperations) {
      final existingBody = targetQueueById[operation.id];
      if (!uuidPattern.hasMatch(operation.id) ||
          !uuidPattern.hasMatch(operation.playlistId) ||
          existingBody != null && existingBody != operation.encode()) {
        await _saveTransferConflict(
          account,
          'operation:' + operation.id,
          <String, Object?>{
            'type': 'playlist_transfer_operation_conflict',
            'operation_id': operation.id,
          },
        );
        throw PlaylistTransferConflictException(operation.id);
      }
    }

    await account.database.transaction((txn) async {
      for (final source in sourceLists) {
        final id = source['id'] as String;
        final rows = await txn.query(
          _lists,
          where: 'id = ?',
          whereArgs: <Object?>[id],
          limit: 1,
        );
        if (rows.isEmpty) {
          await txn.insert(_lists, source,
              conflictAlgorithm: ConflictAlgorithm.ignore);
        } else {
          final merged = Map<String, Object?>.from(rows.single);
          var changed = false;
          for (final key in const <String>[
            'source_provider',
            'source_id',
            'share_code',
            'share_url',
          ]) {
            if (merged[key] == null && source[key] != null) {
              merged[key] = source[key];
              changed = true;
            }
          }
          if (changed) {
            await txn.insert(_lists, merged,
                conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
      }
      for (final item in sourceItems) {
        await txn.insert(_items, item,
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final operation in allOperations) {
        final body = operation.encode();
        final rows = await txn.query(
          _queue,
          where: 'operation_id = ?',
          whereArgs: <Object?>[operation.id],
          limit: 1,
        );
        if (rows.isNotEmpty && rows.single['body'] != body) {
          throw PlaylistTransferConflictException(operation.id);
        }
        await txn.insert(
          _queue,
          <String, Object?>{
            'operation_id': operation.id,
            'body': body,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        await txn.insert(
          _meta,
          <String, Object?>{
            'key': _transferPendingPrefix + operation.id,
            'value': 'pending',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await txn.insert(
        _meta,
        <String, Object?>{
          'key': _transferSnapshotPrefix + owner,
          'value': jsonEncode(snapshot),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });

    return snapshot;
  
  });

  /// Deletes the source only when it is unchanged, every transferred
  /// operation was acknowledged, and the destination shows the same lists.
  Future<bool> clearCopied(
    Map<String, Object?> snapshot,
    PlaylistStore account,
  ) => OwnerTransferGate.write(() async {
    final expectedFingerprint = snapshot['fingerprint'];
    if (expectedFingerprint is! String) return false;
    final currentFingerprint = await _currentFingerprint();
    if (currentFingerprint != expectedFingerprint) {
      final rowCounts = await database.rawQuery(
        'SELECT '
        '(SELECT COUNT(*) FROM $_lists) AS lists, '
        '(SELECT COUNT(*) FROM $_items) AS items, '
        '(SELECT COUNT(*) FROM $_queue) AS operations, '
        '(SELECT COUNT(*) FROM $_meta) AS metadata',
      );
      final sourceEmpty = rowCounts.isNotEmpty &&
          rowCounts.single.values.every((value) => (value as num).toInt() == 0);
      if (!sourceEmpty) return false;

      // The source transaction may have committed immediately before process
      // death. The destination retains the exact transfer snapshot as a durable
      // completion receipt until this retry acknowledges final cleanup.
      final receipt = await account.database.query(
        _meta,
        where: 'key = ?',
        whereArgs: <Object?>[_transferSnapshotPrefix + owner],
        limit: 1,
      );
      if (receipt.isEmpty) return false;
      final recorded = jsonDecode(receipt.single['value'] as String);
      if (recorded is! Map || recorded['fingerprint'] != expectedFingerprint) {
        return false;
      }
      final transferIds = (snapshot['transfer_operation_ids'] as List? ??
              const <Object>[])
          .whereType<String>();
      for (final id in transferIds) {
        final pending = await account.database.query(
          _meta,
          where: 'key = ?',
          whereArgs: <Object?>[_transferPendingPrefix + id],
          limit: 1,
        );
        final rejected = await account.database.query(
          _meta,
          where: 'key = ?',
          whereArgs: <Object?>[_transferRejectedPrefix + id],
          limit: 1,
        );
        final queued = await account.database.query(
          _queue,
          where: 'operation_id = ?',
          whereArgs: <Object?>[id],
          limit: 1,
        );
        if (pending.isNotEmpty || rejected.isNotEmpty || queued.isNotEmpty) {
          return false;
        }
      }
      // Keep the receipt until the coordinator has cleared all other source
      // stores and can durably remove the preference-level transfer marker.
      return true;
    }

    final transferIds = (snapshot['transfer_operation_ids'] as List? ??
            const <Object>[])
        .whereType<String>()
        .toSet();
    for (final id in transferIds) {
      final pending = await account.database.query(
        _meta,
        where: 'key = ?',
        whereArgs: <Object?>[_transferPendingPrefix + id],
        limit: 1,
      );
      final rejected = await account.database.query(
        _meta,
        where: 'key = ?',
        whereArgs: <Object?>[_transferRejectedPrefix + id],
        limit: 1,
      );
      final queued = await account.database.query(
        _queue,
        where: 'operation_id = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (pending.isNotEmpty || rejected.isNotEmpty || queued.isNotEmpty) {
        return false;
      }
    }

    final counts = snapshot['source_counts'] as Map?;
    if (transferIds.isEmpty &&
        (counts?['lists'] as num? ?? 0) > 0 &&
        await account.checkpoint() == null) {
      return false;
    }

    final sourceVisible = await read();
    final destinationVisible = await account.read();
    final ids = (snapshot['list_ids'] as List? ?? const <Object>[])
        .whereType<String>()
        .toSet();
    final sourceById = <String, Playlist>{
      for (final list in sourceVisible) list.id: list,
    };
    final destinationById = <String, Playlist>{
      for (final list in destinationVisible) list.id: list,
    };
    for (final id in ids) {
      final source = sourceById[id];
      final destination = destinationById[id];
      if (source == null || destination == null) {
        if (source != null || destination != null) return false;
        continue;
      }
      if (source.name != destination.name ||
          source.description != destination.description ||
          source.record.sourceProvider != destination.record.sourceProvider ||
          source.record.sourceId != destination.record.sourceId ||
          source.record.shareCode != destination.record.shareCode ||
          source.record.shareUrl != destination.record.shareUrl ||
          !_entryRowsMatch(
            source.entries.map((entry) => entry.toRow()).toList(),
            destination.entries.map((entry) => entry.toRow()).toList(),
          )) {
        return false;
      }
    }

    final cleared = await database.transaction((txn) async {
      if (await _currentFingerprint(executor: txn) != expectedFingerprint) {
        return false;
      }
      for (final table in <String>[_lists, _items, _queue, _meta]) {
        await txn.delete(table);
      }
      return true;
    });
    if (!cleared) return false;
    // Keep the receipt until every source store and journal has completed.
    return true;
  
  });

  Future<void> finalizeTransferReceipt(String sourceOwner) =>
      OwnerTransferGate.write(() async {
        await database.delete(
          _meta,
          where: 'key = ?',
          whereArgs: <Object?>[_transferSnapshotPrefix + sourceOwner],
        );
      });

  Future<void> clear() => OwnerTransferGate.write(() async {
    await database.transaction((txn) async {
      for (final table in <String>[_lists, _items, _queue, _meta]) {
        await txn.delete(table);
      }
    });
  
  });
}

class PlaylistTransferConflictException implements Exception {
  const PlaylistTransferConflictException(this.conflictKey);

  final String conflictKey;

  @override
  String toString() => 'PlaylistTransferConflictException';
}

class PlaylistRecordChange {
  const PlaylistRecordChange(this.record, {this.deleted = false});

  final PlaylistRecord record;
  final bool deleted;
}

class PlaylistEntryChange {
  const PlaylistEntryChange(this.entry, {this.deleted = false});

  final PlaylistEntry entry;
  final bool deleted;
}
