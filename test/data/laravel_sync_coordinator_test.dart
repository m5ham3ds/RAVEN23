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
import 'package:raven23/data/sync/laravel_sync_coordinator.dart';
import 'package:raven23/data/sync/library_scope.dart';
import 'package:raven23/data/sync/local_library.dart';
import 'package:raven23/models/movie.dart';
import 'package:raven23/models/wellness.dart';
import 'package:raven23/presentation/session/session_view_model.dart';
import '../support/fakes.dart';
import '../support/fake_dio.dart';
import '../support/session_harness.dart';
import 'wellness_repository_test.dart' show page;
import 'wellness_sync_engine_test.dart' show session;

const login = LoginRequest(email: 'beamlak@example.com', password: 'password');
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
        openPlaylists: openPlaylists);
    cache = HttpCache(MemCacheStore());
    vm = SessionViewModel(
        repository: AuthRepository(LaravelApi(dio)),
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
      ..enqueueJson({
        'success': true,
        'server_revision': 1,
        'server_time_utc': 1000,
        'movies': [
          {'movie_id': 2, 'updated_at_utc': 100}
        ],
        'episodes': []
      })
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
      ..enqueueJson({
        'success': true,
        'server_revision': 1,
        'server_time_utc': 1000,
        'movies': [],
        'episodes': []
      })
      ..enqueueJson(page(2));
    expect(await vm.signIn(login), isA<Ok>());
    final last = adapter.requests.sublist(adapter.requests.length - 3);
    expect(last[0].data['movies'], isEmpty);
    expect(last[1].data['movies'], isEmpty);
    expect(last[2].data['sessions'], isEmpty);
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
      ..enqueueJson({
        'success': true,
        'server_revision': 1,
        'server_time_utc': 1000,
        'movies': [],
        'episodes': []
      })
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
      ..enqueueJson({
        'success': true,
        'server_revision': 1,
        'server_time_utc': 1000,
        'movies': [],
        'episodes': []
      })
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
      ..enqueueJson({
        'success': true,
        'server_revision': 2,
        'server_time_utc': 1000,
        'movies': [
          {'movie_id': 10, 'updated_at_utc': 100}
        ],
        'episodes': []
      })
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
      ..enqueueJson({
        'success': true,
        'server_revision': 1,
        'server_time_utc': 1000,
        'movies': [],
        'episodes': []
      })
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
