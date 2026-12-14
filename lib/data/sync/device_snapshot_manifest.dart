import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../core/storage/kv_store.dart';
import '../../core/storage/owner_transfer_gate.dart';
import '../playlists/playlist_store.dart';
import 'local_library.dart';

const String _sourceSha =
    String.fromEnvironment('RAVEN23_SOURCE_SHA', defaultValue: 'unknown');
const String _buildVersion =
    String.fromEnvironment('RAVEN23_BUILD_VERSION', defaultValue: 'unknown');

/// A privacy-safe inventory of the local stores participating in owner transfer.
/// It is preflight evidence, not a backup or a record-level data export.
class DeviceSnapshotManifest {
  const DeviceSnapshotManifest._(this._value);

  final Map<String, Object?> _value;

  bool get isReady => _value['status'] == 'READY';

  Map<String, Object?> toJson() => Map<String, Object?>.from(_value);

  static const Map<String, Set<String>> _movieSchema = {
    'movie_bookmark_table': {
      'id', 'title', 'original_title', 'original_language', 'overview',
      'release_date', 'popularity', 'backdrop_path', 'vote_average',
      'vote_count', 'poster_path', 'date_added', 'genre_ids',
    },
  };

  static const Map<String, Set<String>> _tvSchema = {
    'tv_bookmark_table': {
      'id', 'name', 'original_title', 'original_language', 'overview',
      'first_air_date', 'popularity', 'backdrop_path', 'vote_average',
      'vote_count', 'poster_path', 'date_added', 'genre_ids',
    },
  };

  static const Map<String, Set<String>> _recentMovieSchema = {
    'recently_watched_movies_table': {
      'id', 'title', 'poster_path', 'backdrop_path', 'release_year',
      'elapsed', 'remaining', 'date_watched', 'updated_at_utc',
      'deleted_at_utc', 'synced',
    },
  };

  static const Map<String, Set<String>> _recentEpisodeSchema = {
    'recently_watched_tv_shows_table': {
      'id', 'series_id', 'series_name', 'episode_name', 'episode_num',
      'season_num', 'elapsed', 'remaining', 'poster_path', 'backdrop_path',
      'date_added', 'updated_at_utc', 'deleted_at_utc', 'synced', 'is_anime',
    },
  };

  static const Map<String, Set<String>> _playlistSchema = {
    'playlists': {
      'id', 'name', 'description', 'version', 'source_provider',
      'source_id', 'created_at', 'share_code', 'share_url',
    },
    'playlist_items': {
      'playlist_id', 'media_type', 'media_id', 'position', 'title',
      'poster_path', 'backdrop_path', 'vote_average', 'release_date',
      'genre_ids', 'added_at',
    },
    'playlist_operations': {'seq', 'operation_id', 'body'},
    'playlist_meta': {'key', 'value'},
  };

  static const Map<String, Set<String>> _wellnessSchema = {
    'wellness_sessions': {
      'id', 'owner_id', 'device_id', 'media_type', 'source', 'content_id',
      'series_id', 'title', 'subtitle', 'season_number', 'episode_number',
      'started_at_utc', 'ended_at_utc', 'timezone_offset_minutes',
      'watched_ms', 'duration_ms', 'progress_end_ms', 'completed',
      'segments_json', 'poster_path', 'backdrop_path', 'release_year',
      'provider', 'genres_json', 'languages_json', 'countries_json',
      'network_bytes', 'updated_at_utc', 'deleted_at_utc', 'synced',
    },
    'wellness_daily_summaries': {
      'owner_id', 'local_day', 'timezone_offset_minutes', 'watched_ms',
      'movie_ms', 'episode_ms', 'live_ms', 'completed_movies',
      'completed_episodes', 'session_count', 'updated_at_utc',
    },
  };

  static DeviceSnapshotManifest unavailable({
    required List<String> missingSourceStores,
    required int destinationNewStoreCount,
    String sourceSha = _sourceSha,
    String buildVersion = _buildVersion,
    DateTime? nowUtc,
  }) {
    final runId = _newRunId();
    final warnings = <String>[
      if (missingSourceStores.isNotEmpty) 'source_store_missing',
      if (sourceSha == 'unknown') 'application_source_sha_unavailable',
      if (buildVersion == 'unknown') 'application_build_version_unavailable',
    ];
    return DeviceSnapshotManifest._(<String, Object?>{
      'manifest_schema_version': 1,
      'application_source_sha': sourceSha,
      'application_build_version': buildVersion,
      'created_at_utc':
          (nowUtc ?? DateTime.now().toUtc()).toUtc().toIso8601String(),
      'snapshot_run_id': runId,
      'snapshot_epoch': runId,
      'write_barrier_held': OwnerTransferGate.isExclusiveInCurrentZone,
      'delta_strategy': 'repeat_full_snapshot_under_write_barrier',
      'destination_newly_initialized_store_count': destinationNewStoreCount,
      'missing_source_store_count': missingSourceStores.length,
      'missing_source_store_classes': missingSourceStores.toSet().toList()..sort(),
      'logical_stores': <String, Object?>{},
      'preference_journals': <String, Object?>{},
      'wellness_rebuild_validation': 'not_started',
      'status': 'NOT_READY',
      'readiness_warnings': warnings,
    });
  }

  static Future<DeviceSnapshotManifest> capture({
    required String sourceOwner,
    required String destinationOwner,
    required LocalLibrary sourceLibrary,
    required LocalLibrary destinationLibrary,
    required PlaylistStore sourcePlaylists,
    required PlaylistStore destinationPlaylists,
    required Database wellnessDatabase,
    required KvStore preferences,
    int destinationNewStoreCount = 0,
    String sourceSha = _sourceSha,
    String buildVersion = _buildVersion,
    DateTime? nowUtc,
  }) async {
    if (!OwnerTransferGate.isExclusiveInCurrentZone) {
      throw StateError(
        'Device snapshot capture requires the exclusive owner-transfer barrier.',
      );
    }

    final capturedAt = (nowUtc ?? DateTime.now().toUtc()).toUtc();
    final nowMs = capturedAt.millisecondsSinceEpoch;
    final runId = _newRunId();
    final warnings = <String>[];
    var ready = true;

    final sourceScope = sourceOwner == 'guest' ? 'guest' : 'legacy_user';
    if (sourceOwner != 'guest' && !sourceOwner.startsWith('user:')) {
      ready = false;
      warnings.add('source_owner_scope_unresolved');
    }
    if (!destinationOwner.startsWith('user:')) {
      ready = false;
      warnings.add('destination_owner_scope_unresolved');
    }
    if (sourceSha == 'unknown') {
      ready = false;
      warnings.add('application_source_sha_unavailable');
    }
    if (buildVersion == 'unknown') {
      ready = false;
      warnings.add('application_build_version_unavailable');
    }

    Future<Map<String, Object?>> libraryPair({
      required Database source,
      required Database destination,
      required int version,
      required Map<String, Set<String>> schema,
      required String table,
      required bool tracksSync,
    }) async {
      final sourceStatus = await _inspectDatabase(source, version, schema);
      final destinationStatus =
          await _inspectDatabase(destination, version, schema);
      if (sourceStatus['status'] != 'READY' ||
          destinationStatus['status'] != 'READY') {
        ready = false;
        warnings.add('local_store_schema_or_integrity_not_ready');
      }
      return <String, Object?>{
        'source': <String, Object?>{
          'schema': sourceStatus,
          'counts': sourceStatus['status'] == 'READY'
              ? await _localCounts(source, table,
                  tracksSync: tracksSync, nowMs: nowMs)
              : <String, Object?>{'available': false},
        },
        'destination': <String, Object?>{
          'schema': destinationStatus,
          'counts': destinationStatus['status'] == 'READY'
              ? await _localCounts(destination, table,
                  tracksSync: tracksSync, nowMs: nowMs)
              : <String, Object?>{'available': false},
        },
      };
    }

    final stores = <String, Object?>{
      'movie_bookmarks': await libraryPair(
        source: sourceLibrary.movies,
        destination: destinationLibrary.movies,
        version: 2,
        schema: _movieSchema,
        table: 'movie_bookmark_table',
        tracksSync: false,
      ),
      'tv_bookmarks': await libraryPair(
        source: sourceLibrary.tv,
        destination: destinationLibrary.tv,
        version: 2,
        schema: _tvSchema,
        table: 'tv_bookmark_table',
        tracksSync: false,
      ),
      'recent_movies': await libraryPair(
        source: sourceLibrary.recentMovies,
        destination: destinationLibrary.recentMovies,
        version: 2,
        schema: _recentMovieSchema,
        table: 'recently_watched_movies_table',
        tracksSync: true,
      ),
      'recent_episodes': await libraryPair(
        source: sourceLibrary.recentEpisodes,
        destination: destinationLibrary.recentEpisodes,
        version: 4,
        schema: _recentEpisodeSchema,
        table: 'recently_watched_tv_shows_table',
        tracksSync: true,
      ),
    };

    final playlistSource =
        await _inspectDatabase(sourcePlaylists.database, 2, _playlistSchema);
    final playlistDestination = await _inspectDatabase(
      destinationPlaylists.database,
      2,
      _playlistSchema,
    );
    if (playlistSource['status'] != 'READY' ||
        playlistDestination['status'] != 'READY') {
      ready = false;
      warnings.add('playlist_store_schema_or_integrity_not_ready');
    }
    stores['playlists'] = <String, Object?>{
      'source': <String, Object?>{
        'schema': playlistSource,
        'counts': playlistSource['status'] == 'READY'
            ? await _playlistCounts(sourcePlaylists.database)
            : <String, Object?>{'available': false},
      },
      'destination': <String, Object?>{
        'schema': playlistDestination,
        'counts': playlistDestination['status'] == 'READY'
            ? await _playlistCounts(destinationPlaylists.database)
            : <String, Object?>{'available': false},
      },
    };

    final wellnessStatus =
        await _inspectDatabase(wellnessDatabase, 1, _wellnessSchema);
    if (wellnessStatus['status'] != 'READY') {
      ready = false;
      warnings.add('wellness_store_schema_or_integrity_not_ready');
    }
    stores['wellness'] = <String, Object?>{
      'schema': wellnessStatus,
      'source': wellnessStatus['status'] == 'READY'
          ? await _wellnessCounts(wellnessDatabase, sourceOwner, nowMs)
          : <String, Object?>{'available': false},
      'destination': wellnessStatus['status'] == 'READY'
          ? await _wellnessCounts(wellnessDatabase, destinationOwner, nowMs)
          : <String, Object?>{'available': false},
    };

    final sourceJournals =
        _preferenceCounts(preferences, sourceOwner, nowMs);
    final destinationJournals =
        _preferenceCounts(preferences, destinationOwner, nowMs);
    if (sourceJournals['valid'] != true ||
        destinationJournals['valid'] != true) {
      ready = false;
      warnings.add('preference_journal_invalid');
    }
    if (!OwnerTransferGate.isExclusiveInCurrentZone) {
      ready = false;
      warnings.add('write_barrier_lost_during_capture');
    }
    if (!isAggregateOnly(stores) ||
        !isAggregateOnly(sourceJournals) ||
        !isAggregateOnly(destinationJournals)) {
      ready = false;
      warnings.add('aggregate_only_manifest_validation_failed');
    }

    return DeviceSnapshotManifest._(<String, Object?>{
      'manifest_schema_version': 1,
      'application_source_sha': sourceSha,
      'application_build_version': buildVersion,
      'created_at_utc': capturedAt.toIso8601String(),
      'snapshot_run_id': runId,
      'snapshot_epoch': runId,
      'write_barrier_held': OwnerTransferGate.isExclusiveInCurrentZone,
      'delta_strategy': 'repeat_full_snapshot_under_write_barrier',
      'destination_newly_initialized_store_count': destinationNewStoreCount,
      'source_scope': sourceScope,
      'destination_scope': 'authenticated_owner',
      'logical_stores': stores,
      'preference_journals': <String, Object?>{
        'source': sourceJournals,
        'destination': destinationJournals,
      },
      'wellness_rebuild_validation': 'pending_after_owner_move',
      'status': ready ? 'READY' : 'NOT_READY',
      'readiness_warnings': warnings.toSet().toList()..sort(),
    });
  }

  DeviceSnapshotManifest withWellnessValidation({required bool passed}) {
    final updated = Map<String, Object?>.from(_value);
    updated['wellness_rebuild_validation'] = passed ? 'passed' : 'failed';
    if (!passed) {
      updated['status'] = 'NOT_READY';
      final warnings =
          List<String>.from(updated['readiness_warnings'] as List? ?? []);
      if (!warnings.contains('wellness_summary_validation_failed')) {
        warnings.add('wellness_summary_validation_failed');
      }
      updated['readiness_warnings'] = warnings..sort();
    }
    return DeviceSnapshotManifest._(updated);
  }

  static Future<Map<String, Object?>> _inspectDatabase(
    Database database,
    int expectedVersion,
    Map<String, Set<String>> schema,
  ) async {
    try {
      final versionRows = await database.rawQuery('PRAGMA user_version');
      final version = versionRows.isEmpty
          ? -1
          : ((versionRows.first.values.first as num?)?.toInt() ?? -1);
      final integrityRows =
          await database.rawQuery('PRAGMA integrity_check');
      final integrityOkay = integrityRows.length == 1 &&
          integrityRows.first.values.first.toString().toLowerCase() == 'ok';

      final inventoryRows = await database.rawQuery(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
      );
      final inventory = inventoryRows
          .map((row) => row['name'])
          .whereType<String>()
          .toSet();
      final expectedTables = schema.keys.toSet();
      final missingTables = expectedTables.difference(inventory);
      final unknownTables = inventory.difference(expectedTables);
      var missingColumns = 0;
      var unknownColumns = 0;
      final rowCounts = <String, int>{};
      for (final entry in schema.entries) {
        if (!inventory.contains(entry.key)) continue;
        final columnRows =
            await database.rawQuery('PRAGMA table_info(' + entry.key + ')');
        final columns = columnRows
            .map((row) => row['name'])
            .whereType<String>()
            .toSet();
        missingColumns += entry.value.difference(columns).length;
        unknownColumns += columns.difference(entry.value).length;
        rowCounts[entry.key] = await _count(database, entry.key);
      }

      final supported = version == expectedVersion &&
          integrityOkay &&
          missingTables.isEmpty &&
          unknownTables.isEmpty &&
          missingColumns == 0 &&
          unknownColumns == 0;
      return <String, Object?>{
        'status': supported ? 'READY' : 'NOT_READY',
        'schema_version': version,
        'expected_schema_version': expectedVersion,
        'integrity_check': integrityOkay ? 'ok' : 'failed',
        'expected_table_count': expectedTables.length,
        'present_table_count': expectedTables.intersection(inventory).length,
        'missing_table_count': missingTables.length,
        'unknown_table_count': unknownTables.length,
        'missing_column_count': missingColumns,
        'unknown_column_count': unknownColumns,
        'table_row_counts': rowCounts,
      };
    } catch (_) {
      return <String, Object?>{
        'status': 'NOT_READY',
        'schema_version': -1,
        'expected_schema_version': expectedVersion,
        'integrity_check': 'unavailable',
        'expected_table_count': schema.length,
        'present_table_count': 0,
        'missing_table_count': schema.length,
        'unknown_table_count': 0,
        'missing_column_count': 0,
        'unknown_column_count': 0,
        'table_row_counts': <String, int>{},
      };
    }
  }

  static Future<Map<String, Object?>> _localCounts(
    Database database,
    String table, {
    required bool tracksSync,
    required int nowMs,
  }) async {
    final total = await _count(database, table);
    if (!tracksSync) {
      return <String, Object?>{
        'available': true,
        'row_count': total,
        'confirmed_count': total,
        'pending_count': 0,
        'tombstone_count': 0,
        'tombstone_age_buckets': _emptyAgeBuckets(),
      };
    }
    final rows = await database.rawQuery(
      'SELECT deleted_at_utc, synced FROM $table',
    );
    var confirmed = 0;
    var pending = 0;
    final tombstones = <Object?>[];
    for (final row in rows) {
      if (row['deleted_at_utc'] != null) {
        tombstones.add(row['deleted_at_utc']);
      } else if (row['synced'] == 1) {
        confirmed++;
      }
      if (row['synced'] == 0) pending++;
    }
    return <String, Object?>{
      'available': true,
      'row_count': total,
      'confirmed_count': confirmed,
      'pending_count': pending,
      'tombstone_count': tombstones.length,
      'tombstone_age_buckets': _ageBuckets(tombstones, nowMs),
      'last_change_age_bucket':
          await _latestAgeBucket(database, table, 'updated_at_utc', nowMs),
    };
  }

  static Future<Map<String, Object?>> _playlistCounts(
    Database database,
  ) async {
    final rows = await database.rawQuery(
      'SELECT COUNT(*) AS list_count, '
      'COALESCE(SUM(CASE WHEN source_provider IS NOT NULL OR source_id IS NOT NULL '
      'THEN 1 ELSE 0 END), 0) AS source_metadata_count, '
      'COALESCE(SUM(CASE WHEN share_code IS NOT NULL OR share_url IS NOT NULL '
      'THEN 1 ELSE 0 END), 0) AS share_metadata_count FROM playlists',
    );
    final counts = rows.single;
    return <String, Object?>{
      'available': true,
      'confirmed_list_count': (counts['list_count'] as num?)?.toInt() ?? 0,
      'confirmed_item_count': await _count(database, 'playlist_items'),
      'pending_operation_count':
          await _count(database, 'playlist_operations'),
      'source_metadata_presence_count':
          (counts['source_metadata_count'] as num?)?.toInt() ?? 0,
      'share_metadata_presence_count':
          (counts['share_metadata_count'] as num?)?.toInt() ?? 0,
      'unresolved_conflict_count': await _countWhere(
        database,
        'playlist_meta',
        "key LIKE 'transfer.conflict:%'",
      ),
      'pending_transfer_count': await _countWhere(
        database,
        'playlist_meta',
        "key LIKE 'transfer.pending:%'",
      ),
      'rejected_transfer_count': await _countWhere(
        database,
        'playlist_meta',
        "key LIKE 'transfer.rejected:%'",
      ),
      'checkpoint_present':
          await _countWhere(database, 'playlist_meta', "key = 'checkpoint'") > 0,
    };
  }

  static Future<Map<String, Object?>> _wellnessCounts(
    Database database,
    String owner,
    int nowMs,
  ) async {
    final rows = await database.rawQuery(
      'SELECT COUNT(*) AS row_count, '
      'COALESCE(SUM(CASE WHEN deleted_at_utc IS NULL THEN 1 ELSE 0 END), 0) '
      'AS confirmed_count, '
      'COALESCE(SUM(CASE WHEN synced = 0 THEN 1 ELSE 0 END), 0) '
      'AS pending_count, '
      'COALESCE(SUM(CASE WHEN deleted_at_utc IS NOT NULL THEN 1 ELSE 0 END), 0) '
      'AS deleted_count FROM wellness_sessions WHERE owner_id = ?',
      <Object?>[owner],
    );
    final deletedRows = await database.rawQuery(
      'SELECT deleted_at_utc FROM wellness_sessions '
      'WHERE owner_id = ? AND deleted_at_utc IS NOT NULL',
      <Object?>[owner],
    );
    final result = rows.single;
    return <String, Object?>{
      'available': true,
      'session_count': (result['row_count'] as num?)?.toInt() ?? 0,
      'confirmed_session_count':
          (result['confirmed_count'] as num?)?.toInt() ?? 0,
      'pending_session_count':
          (result['pending_count'] as num?)?.toInt() ?? 0,
      'deleted_session_count':
          (result['deleted_count'] as num?)?.toInt() ?? 0,
      'tombstone_age_buckets': _ageBuckets(
        deletedRows.map((row) => row['deleted_at_utc']).toList(),
        nowMs,
      ),
      'daily_summary_count': await _countWhere(
        database,
        'wellness_daily_summaries',
        'owner_id = ?',
        <Object?>[owner],
      ),
    };
  }

  static Map<String, Object?> _preferenceCounts(
    KvStore preferences,
    String owner,
    int nowMs,
  ) {
    var valid = true;
    int journalCount(String kind) {
      final key = 'sync.$owner.bookmarks.$kind';
      final raw = preferences.getString(key);
      if (raw == null) return 0;
      final decoded = preferences.getJson(key);
      if (decoded is! List || decoded.any((value) => value is! String)) {
        valid = false;
        return 0;
      }
      return decoded.length;
    }

    Map<String, Object?> cursor(String kind) {
      final key = 'sync.$owner.$kind.cursor';
      final raw = preferences.getString(key);
      if (raw == null) {
        return <String, Object?>{
          'present': false,
          'last_sync_age_bucket': 'not_available',
          'last_full_sync_age_bucket': 'not_available',
        };
      }
      final decoded = preferences.getJson(key);
      if (decoded is! Map) {
        valid = false;
        return <String, Object?>{
          'present': false,
          'last_sync_age_bucket': 'invalid',
          'last_full_sync_age_bucket': 'invalid',
        };
      }
      return <String, Object?>{
        'present': true,
        'last_sync_age_bucket': _ageBucket(decoded['sync_at'], nowMs),
        'last_full_sync_age_bucket': _ageBucket(decoded['full_at'], nowMs),
      };
    }

    final known = journalCount('known');
    final deleted = journalCount('deleted');
    final recentCursor = cursor('recent');
    final wellnessCursor = cursor('wellness');
    return <String, Object?>{
      'valid': valid,
      'known_bookmark_count': known,
      'pending_bookmark_deletion_count': deleted,
      'bookmark_last_success_age_bucket': _ageBucket(
        preferences.getInt('sync.$owner.bookmarks.last_synced'),
        nowMs,
      ),
      'playlist_last_success_age_bucket': _ageBucket(
        preferences.getInt('sync.$owner.playlists.last_synced'),
        nowMs,
      ),
      'recent_cursor': recentCursor,
      'wellness_cursor': wellnessCursor,
      'owner_rekey_marker_present':
          preferences.getString('sync.$owner.owner_rekey') != null,
    };
  }

  static Future<int> _count(Database database, String table) async {
    final rows = await database.rawQuery(
      'SELECT COUNT(*) AS aggregate_count FROM $table',
    );
    return (rows.first['aggregate_count'] as num?)?.toInt() ?? 0;
  }

  static Future<int> _countWhere(
    Database database,
    String table,
    String where, [
    List<Object?> whereArgs = const <Object?>[],
  ]) async {
    final rows = await database.rawQuery(
      'SELECT COUNT(*) AS aggregate_count FROM $table WHERE $where',
      whereArgs,
    );
    return (rows.first['aggregate_count'] as num?)?.toInt() ?? 0;
  }

  static Future<String> _latestAgeBucket(
    Database database,
    String table,
    String column,
    int nowMs,
  ) async {
    final rows = await database.rawQuery(
      'SELECT MAX($column) AS latest_stamp FROM $table',
    );
    return _ageBucket(rows.first['latest_stamp'], nowMs);
  }

  static Map<String, int> _ageBuckets(
    Iterable<Object?> stamps,
    int nowMs,
  ) {
    final result = _emptyAgeBuckets();
    for (final value in stamps) {
      if (value is! num) continue;
      final age = nowMs - value.toInt();
      if (age < 0) continue;
      if (age <= const Duration(days: 7).inMilliseconds) {
        result['0_7_days'] = result['0_7_days']! + 1;
      } else if (age <= const Duration(days: 30).inMilliseconds) {
        result['8_30_days'] = result['8_30_days']! + 1;
      } else if (age <= const Duration(days: 90).inMilliseconds) {
        result['31_90_days'] = result['31_90_days']! + 1;
      } else {
        result['over_90_days'] = result['over_90_days']! + 1;
      }
    }
    return result;
  }

  static Map<String, int> _emptyAgeBuckets() => <String, int>{
        '0_7_days': 0,
        '8_30_days': 0,
        '31_90_days': 0,
        'over_90_days': 0,
      };

  static String _ageBucket(Object? value, int nowMs) {
    if (value is! num) return 'not_available';
    final age = nowMs - value.toInt();
    if (age < 0) return 'future';
    if (age < const Duration(days: 1).inMilliseconds) return '0_1_day';
    if (age < const Duration(days: 7).inMilliseconds) return '1_7_days';
    if (age < const Duration(days: 30).inMilliseconds) return '8_30_days';
    if (age < const Duration(days: 90).inMilliseconds) return '31_90_days';
    return 'over_90_days';
  }

  static String _newRunId() {
    final random = Random.secure();
    return List<String>.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// Rejects row-level identities, credentials, private URLs and title-like values.
  static bool isAggregateOnly(Object? value) {
    final forbiddenKey = RegExp(
      r'(owner_id|firebase_uid|user_id|device_id|media_id|bookmark_id|title|subtitle|share_code|share_url|operation_id|token|secret|payload|email|phone|raw_record|row_data|uri|url)',
      caseSensitive: false,
    );
    if (value is Map) {
      for (final entry in value.entries) {
        if (forbiddenKey.hasMatch(entry.key.toString())) return false;
        if (!isAggregateOnly(entry.value)) return false;
      }
    } else if (value is Iterable) {
      for (final item in value) {
        if (!isAggregateOnly(item)) return false;
      }
    } else if (value is String) {
      final text = value.toLowerCase();
      if (text.contains('://') ||
          text.contains('@') ||
          text.startsWith('user:') ||
          text.startsWith('guest:')) {
        return false;
      }
    }
    return true;
  }
}
