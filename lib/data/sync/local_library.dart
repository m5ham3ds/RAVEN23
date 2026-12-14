import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'library_scope.dart';
import '../../core/storage/owner_transfer_gate.dart';
import '../../controllers/bookmark_database_controller.dart';
import '../../controllers/recently_watched_database_controller.dart';

class LocalLibrary {
  const LocalLibrary(
      this.movies, this.tv, this.recentMovies, this.recentEpisodes);
  final Database movies, tv, recentMovies, recentEpisodes;
  /// Checks source DB files before openDatabase can create empty replacements.
  static Future<List<String>> missingDatabaseNames(String owner) async {
    final directory = await getApplicationDocumentsDirectory();
    final definitions = <(String, String)>[
      ('movie_bookmarks', '\${directory.path}movies.db'),
      ('tv_bookmarks', '\${directory.path}tv.db'),
      ('recent_movies', '\${directory.path}recent_movies.db'),
      ('recent_episodes', '\${directory.path}recent_episodes_v2.db'),
    ];
    final missing = <String>[];
    for (final entry in definitions) {
      final path = LibraryScope.filename(entry.$2, owner);
      if (!await File(path).exists()) missing.add(entry.$1);
    }
    return missing;
  }

  static Future<LocalLibrary> open(String owner) async => LocalLibrary(
      await MovieDatabaseController().databaseForOwner(owner),
      await TVDatabaseController().databaseForOwner(owner),
      await RecentlyWatchedMoviesController().databaseForOwner(owner),
      await RecentlyWatchedEpisodeController().databaseForOwner(owner));
  List<(Database, String)> get tables => [
        (movies, 'movie_bookmark_table'),
        (tv, 'tv_bookmark_table'),
        (recentMovies, 'recently_watched_movies_table'),
        (recentEpisodes, 'recently_watched_tv_shows_table')
      ];
  Future<void> clear() => OwnerTransferGate.write(() async {
    for (final target in tables) {
      await target.$1.delete(target.$2);
    }
  
  });

  /// Returns the copied snapshot. Guest rows are removed only after successful
  /// synchronization, and only if they have not changed since they were copied.
  Future<List<List<Map<String, dynamic>>>> copyInto(
      LocalLibrary account) => OwnerTransferGate.write(() async {
    final snapshots = <List<Map<String, dynamic>>>[];
    for (var i = 0; i < tables.length; i++) {
      final source = tables[i];
      final target = account.tables[i];
      final rows = await source.$1.query(source.$2);
      snapshots.add(rows);
      await target.$1.transaction((txn) async {
        for (final row in rows) {
          if (i < 2) {
            await txn.insert(target.$2, row,
                conflictAlgorithm: ConflictAlgorithm.ignore);
          } else {
            final local = await txn.query(target.$2,
                where: 'id = ?', whereArgs: [row['id']], limit: 1);
            if (local.isNotEmpty &&
                (local.first['updated_at_utc'] as int? ?? 0) >=
                    (row['updated_at_utc'] as int? ?? 0)) {
              continue;
            }
            await txn.insert(target.$2, {...row, 'synced': 0},
                conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
      });
    }
    return snapshots;
  
  });

  /// Clears only rows that still match the copied snapshot. Rows edited
  /// after the snapshot and rows added since then remain in the source. Missing
  /// rows are treated as already cleared by an earlier successful retry.
  Future<bool> clearCopied(List<List<Map<String, dynamic>>> snapshots) => OwnerTransferGate.write(() async {
    if (snapshots.length != tables.length) return false;
    var unchanged = true;
    for (var i = 0; i < tables.length; i++) {
      final target = tables[i];
      await target.$1.transaction((txn) async {
        final currentRows = await txn.query(target.$2);
        final snapshotIds = <Object?>{
          for (final row in snapshots[i]) row['id'],
        };
        for (final row in snapshots[i]) {
          final current = currentRows.where((item) => item['id'] == row['id']);
          if (current.isEmpty) continue;
          final value = current.first;
          if (row.entries.every((entry) => value[entry.key] == entry.value)) {
            await txn.delete(
              target.$2,
              where: 'id = ?',
              whereArgs: <Object?>[row['id']],
            );
          } else {
            unchanged = false;
          }
        }
        if (currentRows.any((row) => !snapshotIds.contains(row['id']))) {
          unchanged = false;
        }
      });
    }
    return unchanged;
  
  });
}
