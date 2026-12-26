import 'package:sqflite/sqflite.dart';
import '../../core/time/server_clock.dart';
import '../../models/recently_watched.dart';
import '../repositories/recently_watched_repository.dart';
import '../../core/storage/owner_transfer_gate.dart';

/// Captured database handles keep an in-flight sync in its original account.
class RecentSyncEngine {
  RecentSyncEngine(this.repository, this.clock);
  final RecentlyWatchedRepository repository;
  final ServerClock clock;

  Future<void> sync(String owner, Database movies, Database episodes,
      {bool Function()? isCurrent}) => OwnerTransferGate.write(() async {
    const movieTable = 'recently_watched_movies_table';
    const episodeTable = 'recently_watched_tv_shows_table';
    final movieRows = await movies.query(movieTable, where: 'synced = 0');
    final episodeRows = await episodes.query(episodeTable, where: 'synced = 0');
    final operations = [
      for (final row in movieRows) (movie: true, row: row),
      for (final row in episodeRows) (movie: false, row: row),
    ];

    // A new device or an expired server checkpoint must first apply and ACK a
    // complete snapshot. Pending local writes are replayed only afterwards.
    for (var start = 0; start < operations.length || start == 0; start += 450) {
      if (isCurrent != null && !isCurrent()) return;
      final chunk = operations.skip(start).take(450).toList();
      final sentMovies =
          chunk.where((op) => op.movie).map((op) => op.row).toList();
      final sentEpisodes =
          chunk.where((op) => !op.movie).map((op) => op.row).toList();

      var replayAfterFullSnapshot = false;
      while (true) {
        final result = await repository.sync(
          owner,
          movies: sentMovies
              .map((row) => RecentMovie.fromMapObject(row).toLaravelMap())
              .toList(),
          episodes: sentEpisodes
              .map((row) => RecentEpisode.fromMapObject(row).toLaravelMap())
              .toList(),
        );
        if (isCurrent != null && !isCurrent()) return;

        final acknowledgedMovies = result.uploads['movies'] as List;
        final acknowledgedEpisodes = result.uploads['episodes'] as List;
        await _apply(
          movies,
          movieTable,
          sentMovies,
          acknowledgedMovies,
          (result.data['movies'] as List)
              .map((row) =>
                  RecentMovie.fromLaravelMap(Map<String, dynamic>.from(row))
                      .toMap())
              .toList(),
          full: result.full,
        );
        await _apply(
          episodes,
          episodeTable,
          sentEpisodes,
          acknowledgedEpisodes,
          (result.data['episodes'] as List)
              .map((row) =>
                  RecentEpisode.fromLaravelMap(Map<String, dynamic>.from(row))
                      .toMap())
              .toList(),
          full: result.full,
        );

        // This sends ACK only after every page has been applied to both local
        // stores. Recheck the account owner before confirming that snapshot.
        if (isCurrent != null && !isCurrent()) return;
        await result.saveCursor();

        final acknowledged = _acknowledgedCount(sentMovies, acknowledgedMovies) +
            _acknowledgedCount(sentEpisodes, acknowledgedEpisodes);
        final submitted = sentMovies.length + sentEpisodes.length;
        if (submitted == 0 || acknowledged >= submitted) break;

        // First v2 request for a device is intentionally read-only. Replay the
        // same captured batch after the full snapshot has been applied and ACKed.
        if (result.full && acknowledged == 0 && !replayAfterFullSnapshot) {
          replayAfterFullSnapshot = true;
          continue;
        }

        // Keep unacknowledged writes pending; a later sync retries them.
        break;
      }

      if (operations.isEmpty) break;
    }

    final cutoff = clock.nowUtcMs() - const Duration(days: 90).inMilliseconds;
    for (final target in [(movies, movieTable), (episodes, episodeTable)]) {
      await target.$1.delete(target.$2,
          where: 'deleted_at_utc < ? AND synced = 1', whereArgs: [cutoff]);
    }
  });

  Future<void> uploadOnly(
      String owner, Database movies, Database episodes,
      {bool Function()? isCurrent}) => OwnerTransferGate.write(() async {
    const movieTable = 'recently_watched_movies_table';
    const episodeTable = 'recently_watched_tv_shows_table';
    final movieRows = await movies.query(movieTable, where: 'synced = 0');
    final episodeRows = await episodes.query(episodeTable, where: 'synced = 0');
    final operations = <({bool movie, Map<String, dynamic> row})>[
      for (final row in movieRows) (movie: true, row: row),
      for (final row in episodeRows) (movie: false, row: row),
    ];

    for (var start = 0; start < operations.length; start += 450) {
      if (isCurrent != null && !isCurrent()) return;
      final chunk = operations.skip(start).take(450).toList();
      final sentMovies =
          chunk.where((op) => op.movie).map((op) => op.row).toList();
      final sentEpisodes =
          chunk.where((op) => !op.movie).map((op) => op.row).toList();
      final acknowledgements = await repository.uploadOnly(
        owner,
        movies: sentMovies
            .map((row) => RecentMovie.fromMapObject(row).toLaravelMap())
            .toList(),
        episodes: sentEpisodes
            .map((row) => RecentEpisode.fromMapObject(row).toLaravelMap())
            .toList(),
      );
      if (isCurrent != null && !isCurrent()) return;
      await _acknowledgeOnly(
          movies, movieTable, sentMovies, acknowledgements['movies'] as List);
      await _acknowledgeOnly(episodes, episodeTable, sentEpisodes,
          acknowledgements['episodes'] as List);
    }
  });

  static Future<void> _acknowledgeOnly(
    Database db,
    String table,
    List<Map<String, dynamic>> originals,
    List corrected,
  ) async {
    final acknowledgements = <int, Map<String, dynamic>>{};
    for (final value in corrected) {
      if (value is! Map) continue;
      final row = Map<String, dynamic>.from(value);
      final id = row['movie_id'] ?? row['episode_id'] ?? row['id'];
      if (id is int) acknowledgements[id] = row;
    }
    await db.transaction((txn) async {
      for (final original in originals) {
        final id = original['id'];
        if (id is! int) continue;
        final accepted = acknowledgements[id];
        if (accepted == null) continue;
        await txn.update(
          table,
          <String, Object?>{
            'synced': 1,
            'updated_at_utc': accepted['updated_at_utc'],
            'deleted_at_utc': accepted['deleted_at_utc'],
          },
          where: 'id = ? AND updated_at_utc = ? AND synced = 0',
          whereArgs: <Object?>[id, original['updated_at_utc']],
        );
      }
    });
  }


  static int _acknowledgedCount(
    List<Map<String, dynamic>> originals,
    List acknowledged,
  ) {
    final ids = acknowledged
        .whereType<Map>()
        .map((row) => row['movie_id'] ?? row['episode_id'] ?? row['id'])
        .whereType<int>()
        .toSet();
    return originals
        .where((row) => row['id'] is int && ids.contains(row['id']))
        .length;
  }

  static int _effectiveStamp(Map<String, dynamic> row) {
    final updated = (row['updated_at_utc'] as num?)?.toInt() ?? 0;
    final deleted = (row['deleted_at_utc'] as num?)?.toInt() ?? 0;
    return updated > deleted ? updated : deleted;
  }

  static Future<void> _apply(
    Database db,
    String table,
    List<Map<String, dynamic>> original,
    List corrected,
    List<Map<String, dynamic>> remote, {
    required bool full,
  }) async {
    await db.transaction((txn) async {
      final acknowledgements = <int, Map<String, dynamic>>{};
      for (final value in corrected) {
        if (value is! Map) continue;
        final row = Map<String, dynamic>.from(value);
        final id = row['movie_id'] ?? row['episode_id'] ?? row['id'];
        if (id is int) acknowledgements[id] = row;
      }

      for (final row in original) {
        final id = row['id'];
        if (id is! int) continue;
        final acknowledgement = acknowledgements[id];
        if (acknowledgement == null) continue;

        // Only acknowledge the exact version sent. Playback may have advanced
        // while the network request or a paginated pull was in flight.
        await txn.update(
          table,
          {
            'synced': 1,
            'updated_at_utc': acknowledgement['updated_at_utc'],
            'deleted_at_utc': acknowledgement['deleted_at_utc'],
          },
          where: 'id = ? AND updated_at_utc = ? AND synced = 0',
          whereArgs: [id, row['updated_at_utc']],
        );
      }

      if (full) {
        final ids = remote.map((row) => row['id']).toSet();
        for (final row in await txn.query(table, where: 'synced = 1')) {
          if (!ids.contains(row['id'])) {
            await txn.delete(table, where: 'id = ?', whereArgs: [row['id']]);
          }
        }
      }

      for (final row in remote) {
        final existing = await txn.query(
          table,
          where: 'id = ?',
          whereArgs: [row['id']],
          limit: 1,
        );
        if (existing.isNotEmpty &&
            _effectiveStamp(existing.first) > _effectiveStamp(row)) {
          // Laravel wins equal effective timestamps. In particular, a remote
          // tombstone must replace a local live row with the same timestamp.
          continue;
        }
        if (existing.isEmpty && row['deleted_at_utc'] != null) continue;
        await txn.insert(
          table,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }
}
