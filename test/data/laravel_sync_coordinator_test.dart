import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:raven23/controllers/bookmark_database_controller.dart';
import 'package:raven23/controllers/recently_watched_database_controller.dart';
import 'package:raven23/controllers/wellness_database_controller.dart';
import 'package:raven23/core/cache/http_cache.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/core/network/interceptors/auth_interceptor.dart';
import 'package:raven23/core/time/server_clock.dart';
import 'package:raven23/data/models/auth_requests.dart';
import 'package:raven23/data/playlists/playlist.dart';
import 'package:raven23/data/playlists/playlist_store.dart';
import 'package:raven23/data/repositories/auth_repository.dart';
import 'package:raven23/data/repositories/bookmark_repository.dart';
import 'package:raven23/data/repositories/recently_watched_repository.dart';
import 'package:raven23/data/repositories/wellness_repository.dart';
import 'package:raven23/data/sources/laravel_api.dart';
import 'package:raven23/data/sources/device_identity.dart';
import 'package:raven23/data/sync/device_snapshot_manifest.dart';
import 'package:raven23/data/sync/laravel_sync_coordinator.dart';
import 'package:raven23/data/sync/library_scope.dart';
import 'package:raven23/data/sync/local_library.dart';
import 'package:raven23/core/storage/owner_transfer_gate.dart';
import 'package:raven23/models/movie.dart';
import 'package:raven23/models/wellness.dart';
import 'package:raven23/presentation/session/session_view_model.dart';
import '../support/fakes.dart';
import '../support/fake_dio.dart';
import '../support/session_harness.dart';
import 'wellness_repository_test.dart' show page;
import 'wellness_sync_engine_test.dart' show session;

const login = LoginRequest(email: 'beamlak@example.com', password: 'password');

Map<String, dynamic> _recentPage({
  required int revision,
  required bool full,
  List<Map<String, dynamic>> movies = const [],
  List<Map<String, dynamic>> episodes = const [],
  List<Map<String, dynamic>> uploadedMovies = const [],
  List<Map<String, dynamic>> uploadedEpisodes = const [],
}) =>
    <String, dynamic>{
      'success': true,
      'sync_contract_version': 2,
      'server_revision': revision,
      'snapshot_revision': revision,
      'server_time_utc': 1000,
      'movies': movies,
      'episodes': episodes,
      'uploads': {
        'movies': uploadedMovies,
        'episodes': uploadedEpisodes,
      },
      'full': full,
      'requires_full_sync': full,
      'minimum_retained_revision': 0,
      'ack_required': true,
      'snapshot_id': 'coordinator-snapshot-$revision',
      'page_limit': 200,
      'has_more': false,
      'next_cursor': null,
    };

Map<String, dynamic> _recentAck(int revision) => <String, dynamic>{
      'success': true,
      'sync_contract_version': 2,
      'acknowledged_revision': revision,
    };

Map<String, dynamic> _recentMovie(
  int id,
  int updatedAtUtc, {
  String title = 'Recent title',
}) =>
    <String, dynamic>{
      'id': id,
      'movie_id': id,
      'title': title,
      'elapsed': 100,
      'remaining': 200,
      'updated_at_utc': updatedAtUtc,
      'deleted_at_utc': null,
    };
void main() {
  late Directory dir;
  late FakeKvStore store;
  late FakeDioAdapter adapter;
  late Dio dio;
  late ServerClock clock;
  late WellnessDatabaseController wellness;
  late LaravelSyncCoordinator coordinator;
  late SessionViewModel vm;
  late HttpCache cache;
  final libraries = <String, LocalLibrary>{};
  final playlistStores = <String, PlaylistStore>{};
  Future<PlaylistStore> openPlaylists(String owner) async {
    if (playlistStores[owner] case final existing?) return existing;
    final folder = Directory(
        '${dir.path}/playlists/${Uri.encodeComponent(owner)}');
    await folder.create(recursive: true);
    return playlistStores[owner] = await PlaylistStore.open(
      owner: owner,
      directoryPath: '${folder.path}/',
    );
  }

  Future<LocalLibrary> library(String owner) async {
    if (libraries[owner] case final existing?) return existing;
    return libraries[owner] = LocalLibrary(
        await MovieDatabaseController()
            .initializeDatabase(owner: owner, directoryPath: '${dir.path}/'),
        await TVDatabaseController()
            .initializeDatabase(owner: owner, directoryPath: '${dir.path}/'),
        await RecentlyWatchedMoviesController()
            .initializeDatabase(owner: owner, directoryPath: '${dir.path}/'),
        await RecentlyWatchedEpisodeController()
            .initializeDatabase(owner: owner, directoryPath: '${dir.path}/'));
  }

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    LibraryScope.enabled = true;
    LibraryScope.activate(null);
    dir = await Directory.systemTemp.createTemp('f5-account-');
    store = FakeKvStore();
    clock = ServerClock(store,
        now: () => DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true));
    LibraryScope.clock = clock;
    adapter = FakeDioAdapter();
    dio = Dio(BaseOptions(baseUrl: 'http://backend.test/api/v1/'))
      ..httpClientAdapter = adapter;
    wellness = WellnessDatabaseController.forDatabase(
        await WellnessDatabaseController.instance
            .initializeDatabase(databasePath: '${dir.path}/wellness.db'));
    coordinator = LaravelSyncCoordinator(
        bookmarkRepository: BookmarkRepository(dio, store),
        recentRepository: RecentlyWatchedRepository(dio, store, clock),
        wellnessRepository: WellnessRepository(dio, store, clock),
        store: store,
        clock: clock,
        authenticatedOwner: () => vm.token == null ? null : vm.ownerId.value,
        wellness: wellness,
        openLibrary: library,
        openPlaylists: openPlaylists,
        snapshotSourceSha: 'synthetic-test-source-sha',
        snapshotBuildVersion: '4.4.0+12');
    cache = HttpCache(MemCacheStore());
    vm = SessionViewModel(
        repository: AuthRepository(
           LaravelApi(dio),
           deviceFields: DeviceIdentity(
             store,
             deviceName: () async => 'RAVEN23 test device',
           ).fields,
         ),
        tokens: MemoryTokens(),
        preferences: store,
        cache: cache,
        google: FakeGoogleIdentity(),
        onOwnerChanged: coordinator.activateOwner,
        mergeGuestData: (user) => coordinator.mergeGuest('user:${user.id}'),
        deleteLocalData: coordinator.deleteLocal);
    dio.interceptors.add(AuthInterceptor(vm, dio.options.baseUrl));
  });
  tearDown(() async {
    coordinator.dispose();
    vm.dispose();
    dio.close();
    await cache.close();
    for (final library in libraries.values) {
      for (final table in library.tables) {
        await table.$1.close();
      }
    }
    for (final playlistStore in playlistStores.values) {
      await playlistStore.database.close();
    }
    playlistStores.clear();
    libraries.clear();
    await (await wellness.database).close();
    await dir.delete(recursive: true);
    LibraryScope.enabled = false;
    LibraryScope.clock = null;
    LibraryScope.activate(null);
  });

  Future<DeviceSnapshotManifest> captureDeviceManifest({
    String sourceOwner = 'guest',
    String destinationOwner = 'user:7',
    String sourceSha = 'synthetic-source-sha',
    String buildVersion = '4.4.0+12',
  }) async {
    final source = await library(sourceOwner);
    final destination = await library(destinationOwner);
    final sourcePlaylists = await openPlaylists(sourceOwner);
    final destinationPlaylists = await openPlaylists(destinationOwner);
    final wellnessDatabase = await wellness.database;
    return OwnerTransferGate.exclusive(
      () => DeviceSnapshotManifest.capture(
        sourceOwner: sourceOwner,
        destinationOwner: destinationOwner,
        sourceLibrary: source,
        destinationLibrary: destination,
        sourcePlaylists: sourcePlaylists,
        destinationPlaylists: destinationPlaylists,
        wellnessDatabase: wellnessDatabase,
        preferences: store,
        sourceSha: sourceSha,
        buildVersion: buildVersion,
      ),
    );
  }

  test('D5 manifest captures six stores under one barrier and exposes aggregates only', () async {
    final source = await library('guest');
    final sourcePlaylists = await openPlaylists('guest');
    await OwnerTransferGate.exclusive(() async {
      await source.movies.insert(
        'movie_bookmark_table',
        Movie(id: 903, title: 'private manifest movie title').toMap(),
      );
      const playlistId = '66666666-6666-4666-8666-666666666666';
      await sourcePlaylists.database.insert('playlists', <String, Object?>{
        'id': playlistId,
        'name': 'private manifest playlist name',
        'description': null,
        'version': 1,
        'source_provider': 'private-provider',
        'source_id': 'private-source-id',
        'created_at': '2026-12-14T00:00:00.000000Z',
        'share_code': 'private-share-code',
        'share_url': 'https://private.example/share',
      });
      await sourcePlaylists.database.insert('playlist_items', <String, Object?>{
        'playlist_id': playlistId,
        'media_type': 'movie',
        'media_id': 903,
        'position': 0,
        'title': 'private manifest item title',
        'added_at': '2026-12-14T00:00:00.000000Z',
      });
      await wellness.upsertSession(WellnessViewingSession.fromMap({
        ...session('private-wellness-session', 100),
        'owner_id': 'guest',
        'title': 'private wellness title',
      }));
      await store.setJson('sync.guest.bookmarks.known', ['movie:903']);
      await store.setJson('sync.guest.bookmarks.deleted', ['tv:904']);
    });

    final manifest = await captureDeviceManifest();
    final value = manifest.toJson();
    final stores = value['logical_stores'] as Map;
    expect(manifest.isReady, isTrue);
    expect(stores.keys.toSet(), {
      'movie_bookmarks',
      'tv_bookmarks',
      'recent_movies',
      'recent_episodes',
      'playlists',
      'wellness',
    });
    expect(value['write_barrier_held'], isTrue);
    expect(value['snapshot_epoch'], value['snapshot_run_id']);
    expect(value['delta_strategy'],
        'repeat_full_snapshot_under_write_barrier');
    expect(DeviceSnapshotManifest.isAggregateOnly(value), isTrue);
    final encoded = jsonEncode(value);
    for (final privateValue in [
      'user:7',
      'private manifest movie title',
      'private manifest playlist name',
      'private manifest item title',
      'private-share-code',
      'https://private.example/share',
      'private wellness title',
      'private-wellness-session',
    ]) {
      expect(encoded, isNot(contains(privateValue)));
    }
    final movieStore = stores['movie_bookmarks'] as Map;
    final sourceCounts = (movieStore['source'] as Map)['counts'] as Map;
    expect(sourceCounts['row_count'], 1);
    expect(await wellness.validateDailySummaries('guest'), isTrue);
  });

  test('D5 manifest requires source SHA and application build version', () async {
    final missingSourceSha = await captureDeviceManifest(sourceSha: 'unknown');
    expect(missingSourceSha.isReady, isFalse);
    expect(missingSourceSha.toJson()['readiness_warnings'],
        contains('application_source_sha_unavailable'));

    final missingBuildVersion =
        await captureDeviceManifest(buildVersion: 'unknown');
    expect(missingBuildVersion.isReady, isFalse);
    expect(missingBuildVersion.toJson()['readiness_warnings'],
        contains('application_build_version_unavailable'));
  });

  test('bookmark journal cleanup resumes after one key was already removed', () async {
    const owner = 'user:7';
    final knownKey = 'sync.$owner.bookmarks.known';
    final deletedKey = 'sync.$owner.bookmarks.deleted';
    await store.setJson(knownKey, ['movie:903']);
    await store.setJson(deletedKey, ['tv:904']);
    final snapshot = <String, Object?>{
      'known': ['movie:903'],
      'deleted': ['tv:904'],
    };

    await store.remove(knownKey);
    expect(
      await coordinator.clearBookmarkJournalsForTesting(owner, snapshot),
      isTrue,
    );
    expect(store.getString(knownKey), isNull);
    expect(store.getString(deletedKey), isNull);
  });

  test('bookmark journal cleanup refuses to remove a changed remaining journal', () async {
    const owner = 'user:7';
    final knownKey = 'sync.$owner.bookmarks.known';
    final deletedKey = 'sync.$owner.bookmarks.deleted';
    await store.setJson(knownKey, ['movie:903']);
    await store.setJson(deletedKey, ['tv:904']);
    final snapshot = <String, Object?>{
      'known': ['movie:903'],
      'deleted': ['tv:904'],
    };

    await store.remove(knownKey);
    await store.setJson(deletedKey, ['tv:904', 'tv:905']);
    expect(
      await coordinator.clearBookmarkJournalsForTesting(owner, snapshot),
      isFalse,
    );
    expect(store.getJson(deletedKey), ['tv:904', 'tv:905']);
  });

  test('D5 manifest refuses capture outside the global write barrier', () async {
    final source = await library('guest');
    final destination = await library('user:7');
    final sourcePlaylists = await openPlaylists('guest');
    final destinationPlaylists = await openPlaylists('user:7');
    final wellnessDatabase = await wellness.database;
    await expectLater(
      DeviceSnapshotManifest.capture(
        sourceOwner: 'guest',
        destinationOwner: 'user:7',
        sourceLibrary: source,
        destinationLibrary: destination,
        sourcePlaylists: sourcePlaylists,
        destinationPlaylists: destinationPlaylists,
        wellnessDatabase: wellnessDatabase,
        preferences: store,
        sourceSha: 'synthetic-source-sha',
        buildVersion: '4.4.0+12',
      ),
      throwsStateError,
    );
  });

  test('D5 manifest marks an incomplete local store NOT_READY', () async {
    final source = await library('guest');
    await source.recentMovies.execute(
      'DROP TABLE recently_watched_movies_table',
    );
    final manifest = await captureDeviceManifest();
    expect(manifest.isReady, isFalse);
    expect(manifest.toJson()['readiness_warnings'],
        contains('local_store_schema_or_integrity_not_ready'));
  });

  test('D5 manifest rejects malformed owner preference journals', () async {
    await store.setString('sync.guest.bookmarks.known', '{not-json');
    final manifest = await captureDeviceManifest();
    expect(manifest.isReady, isFalse);
    expect(manifest.toJson()['readiness_warnings'],
        contains('preference_journal_invalid'));
  });

  test('playlist source-clear receipt survives a process-death retry', () async {
    final source = await openPlaylists('guest');
    final destination = await openPlaylists('user:7');
    const listId = '77777777-7777-4777-8777-777777777777';
    await OwnerTransferGate.exclusive(() async {
      await source.database.insert('playlists', <String, Object?>{
        'id': listId,
        'name': 'Retry receipt',
        'description': null,
        'version': 1,
        'source_provider': null,
        'source_id': null,
        'created_at': '2026-12-14T00:00:00.000000Z',
        'share_code': null,
        'share_url': null,
      });
    });
    final snapshot = await OwnerTransferGate.exclusive(
      () => source.moveInto(destination),
    );
    final transferIds =
        (snapshot['transfer_operation_ids'] as List).cast<String>();
    await OwnerTransferGate.exclusive(() async {
      for (final id in transferIds) {
        await destination.database.delete(
          'playlist_operations',
          where: 'operation_id = ?',
          whereArgs: <Object?>[id],
        );
        await destination.database.delete(
          'playlist_meta',
          where: 'key = ?',
          whereArgs: <Object?>['transfer.pending:$id'],
        );
      }
      await destination.database.insert('playlist_meta', <String, Object?>{
        'key': 'checkpoint',
        'value': '2',
      });
    });

    expect(await source.clearCopied(snapshot, destination), isTrue);
    // Simulate a process stop after the source transaction committed but
    // before the coordinator removed its durable transfer markers.
    expect(await source.clearCopied(snapshot, destination), isTrue);
    final receipt = await destination.database.query(
      'playlist_meta',
      where: 'key = ?',
      whereArgs: <Object?>['transfer.snapshot:guest'],
    );
    expect(receipt, hasLength(1));
    await destination.finalizeTransferReceipt('guest');
    expect(
      await destination.database.query(
        'playlist_meta',
        where: 'key = ?',
        whereArgs: <Object?>['transfer.snapshot:guest'],
      ),
      isEmpty,
    );
  });

  test(
      'login remaps and syncs guest rows, clears the copied guest data, and isolates deletion from another account',
      () async {
    final guest = await library('guest');
    await guest.movies
        .insert('movie_bookmark_table', Movie(id: 1, title: 'Guest').toMap());
    await guest.recentMovies.insert('recently_watched_movies_table',
        {'id': 2, 'updated_at_utc': 100, 'synced': 0});
    await store.setJson('sync.guest.bookmarks.known', ['movie:1', 'tv:9']);
    await store.setJson('sync.guest.bookmarks.deleted', ['tv:9']);
    await store.setJson('sync.user:7.bookmarks.known', ['movie:8']);
    await store.setJson('sync.user:7.bookmarks.deleted', ['movie:8']);
    await wellness.upsertSession(WellnessViewingSession.fromMap(
        {...session('guest-session', 100), 'owner_id': 'guest'}));
    adapter
      ..enqueueJson(authFixture())
      ..enqueueJson({
        'success': true,
        'movies': [
          {'id': 1, 'title': 'Guest'}
        ],
        'tvShows': []
      })
      ..enqueueJson(_recentPage(revision: 1, full: true))
      ..enqueueJson(_recentAck(1))
      ..enqueueJson(_recentPage(
        revision: 2,
        full: false,
        movies: [_recentMovie(2, 100, title: 'Guest')],
        uploadedMovies: [_recentMovie(2, 100, title: 'Guest')],
      ))
      ..enqueueJson(_recentAck(2))
      ..enqueueJson(page(2))
      ..enqueueJson(page(3, sessions: [session('guest-session', 1000)]));
    expect(await vm.signIn(login), isA<Ok>());
    expect(vm.ownerId.value, 'user:7');
    final account = await library('user:7');
    expect(await guest.movies.query('movie_bookmark_table'), isEmpty);
    expect(await guest.recentMovies.query('recently_watched_movies_table'),
        isEmpty);
    expect(await account.movies.query('movie_bookmark_table'), hasLength(1));
    expect(
        (await account.recentMovies.query('recently_watched_movies_table'))
            .single['synced'],
        1);
    expect(
        (await wellness.sessionsForOwner('user:7')).single.networkBytes, 1024);
    expect(await wellness.sessionsForOwner('guest'), isEmpty);
    expect(store.getString('sync.guest.claimed_by'), isNull);
    final bookmarkRequest =
        adapter.requests.firstWhere((request) => request.path == 'sync/bookmarks');
    expect(
      bookmarkRequest.data['deleted_media'],
      containsAll(<Map<String, Object>>[
        {'media_type': 'tv', 'media_id': 9},
        {'media_type': 'movie', 'media_id': 8},
      ]),
    );
    expect(store.getJson('sync.guest.bookmarks.known'), isNull);
    expect(store.getJson('sync.guest.bookmarks.deleted'), isNull);
    expect(store.getJson('sync.guest.bookmarks.copied'), isNull);
    final other = await library('user:8');
    await other.movies.insert(
        'movie_bookmark_table', Movie(id: 8, title: 'Other account').toMap());
    await store.setJson('sync.user:7.up_next', [
      {'seriesId': 2}
    ]);
    adapter.enqueueJson({'success': true});
    expect(await vm.deleteAccount(), isA<Ok>());
    expect(adapter.requests.last.method, 'DELETE');
    expect(adapter.requests.last.uri.path, '/api/v1/user/account');
    expect(await account.movies.query('movie_bookmark_table'), isEmpty);
    expect(await wellness.sessionsForOwner('user:7'), isEmpty);
    expect(await other.movies.query('movie_bookmark_table'), hasLength(1));
    expect(store.getJson('sync.user:7.recent.cursor'), isNull);
    expect(LibraryScope.owner, 'guest');
    expect(store.getJson('sync.user:7.up_next'), isNull);
    // Reusing the captured owner in the fixture proves no local row or ledger
    // can be uploaded again after the server cascade and local wipe.
    adapter
      ..enqueueJson(authFixture())
      ..enqueueJson({'success': true, 'movies': [], 'tvShows': []})
      ..enqueueJson(_recentPage(revision: 1, full: true))
      ..enqueueJson(_recentAck(1))
      ..enqueueJson(page(2));
    expect(await vm.signIn(login), isA<Ok>());
    final last = adapter.requests.sublist(adapter.requests.length - 4);
    expect(last[0].data['movies'], isEmpty);
    expect(last[1].data['sync_contract_version'], 2);
    expect(last[2].path, endsWith('sync/recently-watched/ack'));
    expect(last[3].data['sessions'], isEmpty);
    expect(await account.movies.query('movie_bookmark_table'), isEmpty);
    expect(await wellness.sessionsForOwner('user:7'), isEmpty);
  });
  test('LocalLibrary keeps a source row edited after its transfer snapshot', () async {
    final guest = await library('guest');
    final account = await library('user:41');
    await guest.movies.insert(
      'movie_bookmark_table',
      Movie(id: 41, title: 'Before snapshot').toMap(),
    );
    final snapshot = await guest.copyInto(account);

    await guest.movies.update(
      'movie_bookmark_table',
      <String, Object?>{'title': 'Edited after snapshot'},
      where: 'id = ?',
      whereArgs: <Object?>[41],
    );

    expect(await guest.clearCopied(snapshot), isFalse);
    final remaining = await guest.movies.query('movie_bookmark_table');
    expect(remaining.single['title'], 'Edited after snapshot');
    expect(
      (await account.movies.query('movie_bookmark_table')).single['title'],
      'Before snapshot',
    );
  });

  test('playlist data blocks transfer completion when the playlist API is unavailable', () async {
    final guestPlaylists = await openPlaylists('guest');
    await guestPlaylists.database.insert('playlists', <String, Object?>{
      'id': '66666666-6666-4666-8666-666666666666',
      'name': 'Guest list',
      'description': null,
      'version': 1,
      'source_provider': null,
      'source_id': null,
      'created_at': '2026-12-01T00:00:00.000000Z',
      'share_code': null,
      'share_url': null,
    });

    final accountPlaylists = await openPlaylists('user:7');
    expect(await accountPlaylists.hasUnacceptedTransferData(), isFalse);
    await guestPlaylists.moveInto(accountPlaylists);
    expect(await accountPlaylists.hasUnacceptedTransferData(), isTrue);
    expect(await guestPlaylists.read(), hasLength(1));
  });

  test(
      'offline first login stays authenticated with durable pending rows and a retry clears the guest copy',
      () async {
    final guest = await library('guest');
    await guest.movies.insert(
        'movie_bookmark_table', Movie(id: 1, title: 'Offline guest').toMap());
    adapter
      ..enqueueJson(authFixture())
      ..enqueueError()
      ..enqueueError()
      ..enqueueError();
    expect(await vm.signIn(login), isA<Ok>());
    expect(vm.user?.id, 7);
    expect(store.getString('sync.guest.claimed_by'), 'user:7');
    expect(await (await library('user:7')).movies.query('movie_bookmark_table'),
        hasLength(1));
    expect(await guest.movies.query('movie_bookmark_table'), hasLength(1));
    adapter
      ..enqueueJson(authFixture())
      ..enqueueJson({
        'success': true,
        'movies': [
          {'id': 1, 'title': 'Offline guest'}
        ],
        'tvShows': []
      })
      ..enqueueJson(_recentPage(revision: 1, full: true))
      ..enqueueJson(_recentAck(1))
      ..enqueueJson(page(2));
    expect(await vm.signIn(login), isA<Ok>());
    expect(await guest.movies.query('movie_bookmark_table'), isEmpty);
    expect(store.getString('sync.guest.claimed_by'), isNull);
  });
  test(
      'Firebase owner re-key keeps the old source until playlist operations are acknowledged',
      () async {
    adapter
      ..enqueueJson(authFixture())
      ..enqueueJson({'success': true, 'movies': [], 'tvShows': []})
      ..enqueueJson(_recentPage(revision: 1, full: true))
      ..enqueueJson(_recentAck(1))
      ..enqueueJson(page(2));
    expect(await vm.signIn(login), isA<Ok>());

    const oldOwner = 'user:fb-uid';
    const newOwner = 'user:7';
    final source = await library(oldOwner);
    await source.movies.insert(
      'movie_bookmark_table',
      Movie(id: 99, title: 'Firebase local bookmark').toMap(),
    );
    await source.recentMovies.insert(
      'recently_watched_movies_table',
      {'id': 10, 'title': 'Firebase recent', 'updated_at_utc': 100, 'synced': 0},
    );
    await wellness.upsertSession(WellnessViewingSession.fromMap({
      ...session('firebase-session', 100),
      'owner_id': oldOwner,
    }));
    await store.setJson('sync.$oldOwner.bookmarks.known', ['movie:99']);
    await store.setJson('sync.$oldOwner.bookmarks.deleted', ['movie:7']);
    await store.setJson('sync.$newOwner.bookmarks.known', ['movie:88']);
    await store.setJson('sync.$newOwner.bookmarks.deleted', ['movie:6']);

    final sourcePlaylists = await openPlaylists(oldOwner);
    await sourcePlaylists.database.insert('playlists', <String, Object?>{
      'id': '66666666-6666-4666-8666-666666666666',
      'name': 'Firebase list',
      'description': 'Migrated list',
      'version': 3,
      'source_provider': 'tmdb',
      'source_id': 'movie-99',
      'created_at': '2026-10-25T08:00:00.000000Z',
      'share_code': 'firebase-share',
      'share_url': 'https://backend.test/shared/firebase-share',
    });
    await sourcePlaylists.database.insert('playlist_items', <String, Object?>{
      'playlist_id': '66666666-6666-4666-8666-666666666666',
      'media_type': 'movie',
      'media_id': 99,
      'position': 0,
      'title': 'Firebase title',
      'poster_path': '/firebase.jpg',
      'backdrop_path': null,
      'vote_average': 7.5,
      'release_date': null,
      'genre_ids': '[]',
      'added_at': '2026-10-25T08:00:00.000000Z',
    });
    await sourcePlaylists.enqueue(const PlaylistOperation(
      id: 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
      action: PlaylistOperation.add,
      playlistId: '66666666-6666-4666-8666-666666666666',
      fields: <String, Object?>{
        'media_type': 'movie',
        'media_id': 100,
        'title': 'Pending Firebase title',
      },
    ));

    adapter
      ..enqueueJson({
        'success': true,
        'movies': [
          {'id': 99, 'title': 'Firebase local bookmark'}
        ],
        'tvShows': []
      })
      ..enqueueJson(_recentPage(revision: 2, full: true))
      ..enqueueJson(_recentAck(2))
      ..enqueueJson(_recentPage(
        revision: 3,
        full: false,
        movies: [_recentMovie(10, 100, title: 'Firebase recent')],
        uploadedMovies: [_recentMovie(10, 100, title: 'Firebase recent')],
      ))
      ..enqueueJson(_recentAck(3))
      ..enqueueJson(page(3))
      ..enqueueJson(page(4, sessions: [session('firebase-session', 1000)]));

    expect(await coordinator.rekeyLocalOwner(oldOwner, newOwner), isFalse,
        reason: 'No playlist repository is configured in this fixture, so no transfer ACK is possible.');

    final destination = await library(newOwner);
    expect(await source.movies.query('movie_bookmark_table'), hasLength(1));
    expect(await source.recentMovies.query('recently_watched_movies_table'),
        hasLength(1));
    expect(await destination.movies.query('movie_bookmark_table'),
        hasLength(1));
    expect(await destination.recentMovies.query('recently_watched_movies_table'),
        hasLength(1));
    expect(await wellness.sessionsForOwner(oldOwner), isEmpty);
    expect((await wellness.sessionsForOwner(newOwner)).single.id,
        'firebase-session');

    final destinationPlaylists = await openPlaylists(newOwner);
    final lists = await destinationPlaylists.read();
    expect(lists.single.record.shareCode, 'firebase-share');
    expect(lists.single.record.shareUrl,
        'https://backend.test/shared/firebase-share');
    expect(lists.single.entries.map((entry) => entry.mediaId),
        containsAll(<int>[99, 100]));
    final destinationPending = await destinationPlaylists.pending();
    expect(destinationPending, hasLength(3));
    expect(
      destinationPending.map((operation) => operation.id),
      contains('dddddddd-dddd-4ddd-8ddd-dddddddddddd'),
    );
    expect((await sourcePlaylists.read()).single.entries,
        hasLength(2));
    expect(await sourcePlaylists.pendingCount(), 1);

    final bookmarkRequest = adapter.requests.firstWhere(
      (request) {
        if (request.path != 'sync/bookmarks' ||
            request.data['deleted_media'] is! List) {
          return false;
        }
        final deleted = request.data['deleted_media'] as List;
        return deleted.any((row) =>
                row is Map &&
                row['media_type'] == 'movie' &&
                row['media_id'] == 6) &&
            deleted.any((row) =>
                row is Map &&
                row['media_type'] == 'movie' &&
                row['media_id'] == 7);
      },
      orElse: () => throw StateError('Expected owner-rekey bookmark sync'),
    );
    final deletedMedia = bookmarkRequest.data['deleted_media'] as List;
    expect(
      deletedMedia.any((row) =>
          row is Map && row['media_type'] == 'movie' && row['media_id'] == 6),
      isTrue,
    );
    expect(
      deletedMedia.any((row) =>
          row is Map && row['media_type'] == 'movie' && row['media_id'] == 7),
      isTrue,
    );
    expect(store.getJson('sync.$oldOwner.bookmarks.known'), isNotNull);
    expect(store.getJson('sync.$oldOwner.bookmarks.deleted'), isNotNull);
    expect(store.getJson('sync.$newOwner.owner_rekey'), isA<Map>());
  });

  test(
      'an old account payload is rejected before it can receive a new account token',
      () async {
    adapter
      ..enqueueJson(authFixture(id: 8))
      ..enqueueJson({'success': true, 'movies': [], 'tvShows': []})
      ..enqueueJson(_recentPage(revision: 1, full: true))
      ..enqueueJson(_recentAck(1))
      ..enqueueJson(page(2));
    await vm.signIn(login);
    final before = adapter.requests.length;
    await expectLater(
        dio.post('sync/bookmarks',
            data: {'movies': []},
            options: Options(extra: {'syncOwner': 'user:7'})),
        throwsA(isA<DioException>()));
    expect(adapter.requests.length, before);
  });
}
