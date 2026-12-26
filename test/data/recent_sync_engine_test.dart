import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:raven23/controllers/recently_watched_database_controller.dart';
import 'package:raven23/core/time/server_clock.dart';
import 'package:raven23/data/repositories/recently_watched_repository.dart';
import 'package:raven23/data/sync/recent_sync_engine.dart';
import '../support/fakes.dart';
import '../support/fake_dio.dart';

Map<String, dynamic> _page({
  required int revision,
  int serverTime = 1000,
  List<Map<String, dynamic>> movies = const [],
  List<Map<String, dynamic>> episodes = const [],
  List<Map<String, dynamic>> uploadedMovies = const [],
  List<Map<String, dynamic>> uploadedEpisodes = const [],
  bool full = false,
  bool requiresFullSync = false,
  bool hasMore = false,
  String? nextCursor,
  String snapshotId = 'snapshot-1',
}) =>
    <String, dynamic>{
      'success': true,
      'sync_contract_version': 2,
      'server_revision': revision,
      'snapshot_revision': revision,
      'server_time_utc': serverTime,
      'movies': movies,
      'episodes': episodes,
      'uploads': {
        'movies': uploadedMovies,
        'episodes': uploadedEpisodes,
      },
      'full': full,
      'requires_full_sync': requiresFullSync,
      'minimum_retained_revision': 0,
      'ack_required': true,
      'snapshot_id': snapshotId,
      'page_limit': 200,
      'has_more': hasMore,
      'next_cursor': nextCursor,
    };

Map<String, dynamic> _movie(int id, int stamp, {int? deletedAt}) =>
    <String, dynamic>{
      'id': id,
      'movie_id': id,
      'title': 'Movie',
      'elapsed': 100,
      'remaining': 200,
      'updated_at_utc': stamp,
      'deleted_at_utc': deletedAt,
    };

Map<String, dynamic> _ack(int revision) => <String, dynamic>{
      'success': true,
      'sync_contract_version': 2,
      'acknowledged_revision': revision,
    };

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('recently-watched v2 reads every page before acknowledging the snapshot',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('recent-v2-pages-');
    final store = FakeKvStore();
    final clock = ServerClock(
      store,
      now: () => DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
    );
    final adapter = FakeDioAdapter()
      ..enqueueJson(_page(
        revision: 7,
        full: true,
        requiresFullSync: true,
        hasMore: true,
        nextCursor: 'cursor-page-2',
        movies: [_movie(1, 10)],
      ))
      ..enqueueJson(_page(
        revision: 7,
        full: true,
        requiresFullSync: true,
        movies: [_movie(2, 20)],
      ))
      ..enqueueJson(_ack(7));
    final dio = Dio(
      BaseOptions(baseUrl: 'https://backend.test/api/v1/'),
    )..httpClientAdapter = adapter;
    final repository = RecentlyWatchedRepository(dio, store, clock);

    final result = await repository.sync('user:1');

    expect(result.full, isTrue);
    expect(result.data['movies'], hasLength(2));
    expect((result.data['movies'] as List)[0]['movie_id'], 1);
    expect((result.data['movies'] as List)[1]['movie_id'], 2);
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests[0].data['sync_contract_version'], 2);
    expect(adapter.requests[1].data['cursor'], 'cursor-page-2');
    expect(adapter.requests[1].data.containsKey('movies'), isFalse);
    expect(adapter.requests[1].data.containsKey('episodes'), isFalse);
    expect(store.getJson('sync.user:1.recent.cursor'), isNull);

    await result.saveCursor();

    expect(adapter.requests, hasLength(3));
    expect(adapter.requests[2].path, endsWith('sync/recently-watched/ack'));
    expect(adapter.requests[2].data, {
      'sync_contract_version': 2,
      'snapshot_revision': 7,
    });
    expect(store.getJson('sync.user:1.recent.cursor'), {
      'revision': 7,
      'server_time': 1000,
      'sync_at': 1000,
      'full_at': 1000,
    });

    dio.close();
    await directory.delete(recursive: true);
  });

  test('device identity rejection never downgrades to the legacy v1 contract',
      () async {
    final store = FakeKvStore();
    final clock = ServerClock(
      store,
      now: () => DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
    );
    final adapter = FakeDioAdapter()
      ..enqueueJson(
        {
          'success': false,
          'code': 'device_identity_required',
          'message': 'A device-bound session is required.',
        },
        statusCode: 422,
      );
    final dio = Dio(
      BaseOptions(baseUrl: 'https://backend.test/api/v1/'),
    )..httpClientAdapter = adapter;
    final repository = RecentlyWatchedRepository(dio, store, clock);

    await expectLater(
      repository.sync('user:1'),
      throwsA(isA<DioException>()),
    );

    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.data['sync_contract_version'], 2);
    expect(store.getJson('sync.user:1.recent.cursor'), isNull);
    dio.close();
  });

  test('an in-flight playback edit stays pending; a newer remote tombstone wins',
      () async {
    final dir = await Directory.systemTemp.createTemp('f5-recent-');
    final movies = await RecentlyWatchedMoviesController()
        .initializeDatabase(directoryPath: '${dir.path}/');
    final episodes = await RecentlyWatchedEpisodeController()
        .initializeDatabase(directoryPath: '${dir.path}/');
    final store = FakeKvStore();
    final clock = ServerClock(
      store,
      now: () => DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
    );
    final adapter = FakeDioAdapter()
      ..enqueueJson(_page(
        revision: 5,
        full: true,
        requiresFullSync: true,
        movies: [_movie(1, 5), _movie(2, 20, deletedAt: 20)],
      ))
      ..enqueueJson(_ack(5))
      ..enqueueJson(_page(
        revision: 6,
        movies: [_movie(1, 10), _movie(2, 20, deletedAt: 20)],
        uploadedMovies: [_movie(1, 10)],
      ))
      ..enqueueJson(_ack(6));
    final dio = Dio(
      BaseOptions(baseUrl: 'https://backend.test/api/v1/'),
    )..httpClientAdapter = adapter;
    await movies.insert('recently_watched_movies_table', {
      'id': 1,
      'updated_at_utc': 10,
      'elapsed': 10,
      'synced': 0,
    });
    await movies.insert('recently_watched_movies_table', {
      'id': 2,
      'updated_at_utc': 10,
      'elapsed': 20,
      'synced': 1,
    });
    dio.interceptors.add(
      InterceptorsWrapper(onRequest: (options, handler) async {
        await movies.update(
          'recently_watched_movies_table',
          {'updated_at_utc': 30, 'elapsed': 99, 'synced': 0},
          where: 'id = ?',
          whereArgs: [1],
        );
        handler.next(options);
      }),
    );

    await RecentSyncEngine(
      RecentlyWatchedRepository(dio, store, clock),
      clock,
    ).sync('user:1', movies, episodes);

    final rows =
        await movies.query('recently_watched_movies_table', orderBy: 'id');
    expect(rows[0]['elapsed'], 99);
    expect(rows[0]['updated_at_utc'], 30);
    expect(rows[0]['synced'], 0);
    expect(rows[1]['deleted_at_utc'], 20);
    expect(rows[1]['synced'], 1);
    expect(adapter.requests, hasLength(4));
    expect(adapter.requests[0].data['sync_contract_version'], 2);
    expect(adapter.requests[0].data['movies'], isEmpty);
    expect(adapter.requests[2].data['movies'], hasLength(1));

    movies.close();
    episodes.close();
    dio.close();
    await dir.delete(recursive: true);
  });

  test('server tombstone wins when effective timestamps are equal', () async {
    final dir = await Directory.systemTemp.createTemp('f5-recent-tie-');
    final movies = await RecentlyWatchedMoviesController()
        .initializeDatabase(directoryPath: '${dir.path}/');
    final episodes = await RecentlyWatchedEpisodeController()
        .initializeDatabase(directoryPath: '${dir.path}/');
    final store = FakeKvStore();
    final clock = ServerClock(
      store,
      now: () => DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
    );
    final adapter = FakeDioAdapter()
      ..enqueueJson(_page(
        revision: 5,
        full: true,
        requiresFullSync: true,
        movies: [_movie(9, 10, deletedAt: 10)],
      ))
      ..enqueueJson(_ack(5))
      ..enqueueJson(_page(
        revision: 5,
        movies: [_movie(9, 10, deletedAt: 10)],
        uploadedMovies: [_movie(9, 10)],
      ))
      ..enqueueJson(_ack(5));
    final dio = Dio(
      BaseOptions(baseUrl: 'https://backend.test/api/v1/'),
    )..httpClientAdapter = adapter;
    await movies.insert('recently_watched_movies_table', {
      'id': 9,
      'updated_at_utc': 10,
      'deleted_at_utc': null,
      'elapsed': 5,
      'synced': 0,
    });

    await RecentSyncEngine(
      RecentlyWatchedRepository(dio, store, clock),
      clock,
    ).sync('user:1', movies, episodes);

    final row = (await movies.query(
      'recently_watched_movies_table',
      where: 'id = ?',
      whereArgs: [9],
    )).single;
    expect(row['deleted_at_utc'], 10);
    expect(row['synced'], 1);
    expect(adapter.requests.where(
      (request) => request.path.endsWith('sync/recently-watched/ack'),
    ), hasLength(2));

    movies.close();
    episodes.close();
    dio.close();
    await dir.delete(recursive: true);
  });

  test('451 future-dated rows use 450-row batches after the initial v2 snapshot',
      () async {
    final dir = await Directory.systemTemp.createTemp('f5-batches-');
    final movies = await RecentlyWatchedMoviesController()
        .initializeDatabase(directoryPath: '${dir.path}/');
    final episodes = await RecentlyWatchedEpisodeController()
        .initializeDatabase(directoryPath: '${dir.path}/');
    await movies.transaction((txn) async {
      for (var id = 1; id <= 451; id++) {
        await txn.insert('recently_watched_movies_table', {
          'id': id,
          'updated_at_utc': 90001000,
          'synced': 0,
        });
      }
    });
    final store = FakeKvStore();
    final clock = ServerClock(
      store,
      now: () => DateTime.fromMillisecondsSinceEpoch(90001000, isUtc: true),
    );
    final firstBatch = List.generate(450, (index) => _movie(index + 1, 1000));
    final secondBatch = [_movie(451, 1000)];
    final adapter = FakeDioAdapter()
      ..enqueueJson(_page(
        revision: 0,
        full: true,
        requiresFullSync: true,
      ))
      ..enqueueJson(_ack(0))
      ..enqueueJson(_page(
        revision: 450,
        full: true,
        uploadedMovies: firstBatch,
        movies: firstBatch,
      ))
      ..enqueueJson(_ack(450))
      ..enqueueJson(_page(
        revision: 451,
        uploadedMovies: secondBatch,
        movies: secondBatch,
      ))
      ..enqueueJson(_ack(451));
    final dio = Dio(
      BaseOptions(baseUrl: 'https://backend.test/api/v1/'),
    )..httpClientAdapter = adapter;

    await RecentSyncEngine(
      RecentlyWatchedRepository(dio, store, clock),
      clock,
    ).sync('user:1', movies, episodes);

    final syncRequests = adapter.requests
        .where((request) => request.path.endsWith('sync/recently-watched'))
        .toList();
    expect(syncRequests, hasLength(3));
    expect(syncRequests[0].data['movies'], isEmpty);
    expect(syncRequests[1].data['movies'], hasLength(450));
    expect(syncRequests[1].data['sync_contract_version'], 2);
    expect(syncRequests[2].data['movies'], hasLength(1));
    expect(syncRequests[2].data['movies'][0]['updated_at_utc'], 1000);
    expect(
      await movies.query(
        'recently_watched_movies_table',
        where: 'synced = 0',
      ),
      isEmpty,
    );
    expect(await movies.query('recently_watched_movies_table'), hasLength(451));

    movies.close();
    episodes.close();
    dio.close();
    await dir.delete(recursive: true);
  });

  test('upload-only recent progress sends no cursor and does not acknowledge a pull snapshot',
      () async {
    final store = FakeKvStore();
    final clock = ServerClock(
      store,
      now: () => DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
    );
    final adapter = FakeDioAdapter()
      ..enqueueJson({
        'success': true,
        'upload_only': true,
        'sync_contract_version': 2,
        'server_revision': 4,
        'server_time_utc': 1000,
        'uploads': {
          'movies': [_movie(7, 700)],
          'episodes': [],
        },
      });
    final dio = Dio(
      BaseOptions(baseUrl: 'https://backend.test/api/v1/'),
    )..httpClientAdapter = adapter;
    final repository = RecentlyWatchedRepository(dio, store, clock);

    final result = await repository.uploadOnly(
      'user:1',
      movies: [_movie(7, 700)],
    );

    expect(result['movies'], hasLength(1));
    expect(result['episodes'], isEmpty);
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.data['upload_only'], true);
    expect(adapter.requests.single.data['sync_contract_version'], 2);
    expect(adapter.requests.single.data.containsKey('since_revision'), isFalse);
    expect(adapter.requests.single.data.containsKey('cursor'), isFalse);
    expect(store.getJson('sync.user:1.recent.cursor'), isNull);
    dio.close();
  });

}
