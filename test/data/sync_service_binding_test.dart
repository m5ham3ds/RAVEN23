import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:raven23/core/time/server_clock.dart';
import 'package:raven23/data/repositories/bookmark_repository.dart';
import 'package:raven23/data/repositories/recently_watched_repository.dart';
import 'package:raven23/data/repositories/wellness_repository.dart';
import 'package:raven23/data/sync/laravel_sync_coordinator.dart';
import 'package:raven23/data/sync/library_scope.dart';
import 'package:raven23/data/sync/sync_runtime.dart';
import 'package:raven23/services/bookmark_sync_service.dart';
import 'package:raven23/services/recently_watched_sync_service.dart';
import 'package:raven23/services/wellness_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

class _UploadCountingCoordinator extends LaravelSyncCoordinator {
  _UploadCountingCoordinator({
    required Dio dio,
    required FakeKvStore store,
    required ServerClock clock,
    required String owner,
  })  : _owner = owner,
        super(
          bookmarkRepository: BookmarkRepository(dio, store),
          recentRepository: RecentlyWatchedRepository(dio, store, clock),
          wellnessRepository: WellnessRepository(dio, store, clock),
          store: store,
          clock: clock,
          authenticatedOwner: () => owner,
        );

  final String _owner;
  int uploadCalls = 0;

  @override
  Future<bool> uploadPendingLocalOnly() async {
    uploadCalls++;
    await store.setInt(
      'sync.$_owner.upload_only.last_success_utc',
      clock.nowUtcMs(),
    );
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dio dio;
  late LaravelSyncCoordinator first, second;
  late WellnessSyncService wellness;
  final bookmarks = BookmarkSyncService.instance;
  final recents = RecentlyWatchedSyncService.instance;

  LaravelSyncCoordinator coordinator() {
    final store = FakeKvStore();
    final clock = ServerClock(store);
    return LaravelSyncCoordinator(
      bookmarkRepository: BookmarkRepository(dio, store),
      recentRepository: RecentlyWatchedRepository(dio, store, clock),
      wellnessRepository: WellnessRepository(dio, store, clock),
      store: store,
      clock: clock,
      authenticatedOwner: () => null,
    );
  }

  setUp(() {
    dio = Dio();
    first = coordinator();
    second = coordinator();
    wellness = WellnessSyncService();
    SyncRuntime.configure(first, enabled: true);
  });
  tearDown(() async {
    SyncRuntime.configure(second, enabled: false);
    await bookmarks.init();
    await recents.init();
    wellness.bind();
    wellness.dispose();
    first.dispose();
    second.dispose();
    dio.close();
    SyncRuntime.coordinator = null;
    LibraryScope.clock = null;
    LibraryScope.store = null;
    LibraryScope.activate(null);
  });

  test('signed-out and guest sessions do not start foreground cloud polling',
      () async {
    expect(SyncRuntime.isForegroundPolling, isFalse);
    SyncRuntime.sessionChanged();
    expect(SyncRuntime.isForegroundPolling, isFalse);
  });

  test('guests keep local libraries without initializing a Firebase account',
      () async {
    expect(bookmarks.canSync, isFalse);
    expect(recents.canSync, isFalse);
    expect(wellness.canSync, isFalse);
    expect(await bookmarks.syncNow(), isFalse);
    expect(await recents.syncNow(), isFalse);
    expect(await wellness.syncNow(), isFalse);
    expect(LibraryScope.owner, 'guest');
  });

  testWidgets(
    'automatic upload runs once initially and again only after twelve hours',
    (tester) async {
      var now = DateTime.utc(2026, 12, 26);
      final store = FakeKvStore();
      final clock = ServerClock(store, now: () => now);
      final scheduled = _UploadCountingCoordinator(
        dio: dio,
        store: store,
        clock: clock,
        owner: 'user:42',
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      SyncRuntime.configure(scheduled, enabled: true);
      await tester.pump();

      expect(scheduled.uploadCalls, 1);
      expect(
        store.getInt('sync.user:42.upload_only.last_success_utc'),
        now.millisecondsSinceEpoch,
      );

      // Repeated startup/owner notifications do not create another upload.
      SyncRuntime.sessionChanged();
      await tester.pump();
      expect(scheduled.uploadCalls, 1);

      now = now.add(const Duration(hours: 11));
      await tester.pump(const Duration(hours: 11));
      expect(scheduled.uploadCalls, 1);

      // No work runs in the background, even after the due time passes.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      now = now.add(const Duration(hours: 2));
      await tester.pump(const Duration(hours: 2));
      expect(scheduled.uploadCalls, 1);

      // Android's background-to-foreground lifecycle passes through hidden
      // and inactive before the app is resumed again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(scheduled.uploadCalls, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(scheduled.uploadCalls, 2);

      SyncRuntime.configure(second, enabled: false);
      scheduled.dispose();
    },
  );

  test('replacing the coordinator detaches old status and timestamp listeners',
      () async {
    await bookmarks.init();
    await recents.init();
    wellness.bind();
    final stamp = DateTime.utc(2026, 10, 18);
    first.bookmarks.status.value = 'syncing';
    first.recents.lastSynced.value = stamp;
    first.wellnessSync.status.value = 'success';
    expect(bookmarks.statusNotifier.value, SyncStatus.syncing);
    expect(recents.lastSyncedNotifier.value, stamp);
    expect(wellness.status.value, WellnessSyncStatus.success);

    SyncRuntime.configure(second, enabled: true);
    await bookmarks.init();
    await recents.init();
    wellness.bind();
    first.bookmarks.status.value = 'error';
    first.recents.lastSynced.value = stamp.add(const Duration(days: 1));
    first.wellnessSync.status.value = 'error';
    expect(bookmarks.statusNotifier.value, SyncStatus.idle);
    expect(recents.lastSyncedNotifier.value, isNull);
    expect(wellness.status.value, WellnessSyncStatus.idle);
    second.recents.status.value = 'syncing';
    expect(recents.statusNotifier.value, RecentSyncStatus.syncing);
  });
}
