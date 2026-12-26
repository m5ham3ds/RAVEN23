import 'package:flutter/foundation.dart';

import 'sync_cursor.dart';
import 'device_snapshot_manifest.dart';
import '../../controllers/wellness_database_controller.dart';
import '../../core/storage/kv_store.dart';
import '../../core/time/server_clock.dart';
import '../playlists/playlist_store.dart';
import '../repositories/bookmark_repository.dart';
import '../repositories/playlist_repository.dart';
import '../repositories/recently_watched_repository.dart';
import '../repositories/wellness_repository.dart';
import 'bookmark_sync_engine.dart';
import 'library_scope.dart';
import 'local_library.dart';
import 'playlist_sync_engine.dart';
import 'recent_sync_engine.dart';
import 'sync_runner.dart';
import 'wellness_sync_engine.dart';
import 'account_state_sync_engine.dart';
import '../../core/storage/owner_transfer_gate.dart';

class LaravelSyncCoordinator {
  LaravelSyncCoordinator(
      {required this.bookmarkRepository,
      required this.recentRepository,
      required this.wellnessRepository,
      required this.store,
      required this.clock,
      required this.authenticatedOwner,
      this.playlistRepository,
      this.accountStateEngine,
      this.onAccountStateSynchronized,
      WellnessDatabaseController? wellness,
      Future<LocalLibrary> Function(String)? openLibrary,
      Future<PlaylistStore> Function(String)? openPlaylists,
      String snapshotSourceSha = const String.fromEnvironment(
        'RAVEN23_SOURCE_SHA',
        defaultValue: 'unknown',
      ),
      String snapshotBuildVersion = const String.fromEnvironment(
        'RAVEN23_BUILD_VERSION',
        defaultValue: 'unknown',
      )})
      : wellness = wellness ?? WellnessDatabaseController.instance,
        _openLibrary = openLibrary ?? LocalLibrary.open,
        _openPlaylists = openPlaylists ?? PlaylistStore.forOwner,
        _usesDefaultStoragePaths = openLibrary == null && openPlaylists == null,
        _snapshotSourceSha = snapshotSourceSha,
        _snapshotBuildVersion = snapshotBuildVersion {
    bookmarks = SyncRunner(
        canSync: () => canSync,
        autoInterval: const Duration(minutes: 2),
        debounce: const Duration(seconds: 3),
        run: (owner, current) async {
          final db = await _openLibrary(owner);
          await BookmarkSyncEngine(bookmarkRepository)
              .sync(owner, db.movies, db.tv, isCurrent: current);
          if (current()) {
            await store.setInt(
                'sync.$owner.bookmarks.last_synced', clock.nowUtcMs());
          }
        });
    recents = SyncRunner(
        canSync: () => canSync,
        autoInterval: const Duration(minutes: 2),
        debounce: const Duration(seconds: 5),
        run: (owner, current) async {
          final db = await _openLibrary(owner);
          await RecentSyncEngine(recentRepository, clock).sync(
              owner, db.recentMovies, db.recentEpisodes,
              isCurrent: current);
        });
    playlists = SyncRunner(
        canSync: () => canSync && playlistRepository != null,
        autoInterval: const Duration(minutes: 2),
        debounce: const Duration(seconds: 2),
        run: (owner, current) async {
          final more = await PlaylistSyncEngine(playlistRepository!)
              .sync(owner, await _openPlaylists(owner), isCurrent: current);
          if (current()) {
            await store.setInt(
                'sync.$owner.playlists.last_synced', clock.nowUtcMs());
            if (more) {
              playlists.changed();
            } else {
              await _clearGuestCopy(owner);
            }
          }
        });
    accountState = SyncRunner(
        canSync: () => canSync && accountStateEngine != null,
        autoInterval: const Duration(minutes: 2),
        debounce: const Duration(seconds: 4),
        run: (owner, current) => accountStateEngine!.sync(owner, current));
    wellnessSync = SyncRunner(
        canSync: () => canSync,
        autoInterval: const Duration(minutes: 2),
        debounce: const Duration(seconds: 5),
        run: (owner, current) =>
            WellnessSyncEngine(wellnessRepository, this.wellness, clock)
                .sync(owner, isCurrent: current));

    for (final runner in <SyncRunner>[
      bookmarks,
      recents,
      wellnessSync,
      playlists,
      accountState,
    ]) {
      runner.status.addListener(_onRunnerStatusChanged);
    }
  }
  final BookmarkRepository bookmarkRepository;

  /// Null where the app is built without custom-list sync (some tests).
  final PlaylistRepository? playlistRepository;
  final AccountStateSyncEngine? accountStateEngine;
  final Future<void> Function(String owner)? onAccountStateSynchronized;
  final RecentlyWatchedRepository recentRepository;
  final WellnessRepository wellnessRepository;
  final KvStore store;
  final ServerClock clock;
  final String? Function() authenticatedOwner;
  final WellnessDatabaseController wellness;
  final Future<LocalLibrary> Function(String) _openLibrary;
  final Future<PlaylistStore> Function(String) _openPlaylists;
  final bool _usesDefaultStoragePaths;
  final String _snapshotSourceSha;
  final String _snapshotBuildVersion;
  late final SyncRunner bookmarks, recents, wellnessSync, playlists, accountState;

  final ValueNotifier<String> overallStatus =
      ValueNotifier<String>('idle');
  final ValueNotifier<DateTime?> lastFullSyncAt =
      ValueNotifier<DateTime?>(null);
  int _syncBatchDepth = 0;
  bool _syncBatchFailed = false;
  Future<bool>? _manualSyncInFlight;
  Future<bool>? _automaticSyncInFlight;

  void _beginSyncBatch() {
    _syncBatchDepth++;
    overallStatus.value = 'syncing';
  }

  void _finishSyncBatch(bool success) {
    if (!success) _syncBatchFailed = true;
    if (_syncBatchDepth > 0) _syncBatchDepth--;
    if (_syncBatchDepth == 0) {
      overallStatus.value = _syncBatchFailed ? 'error' : 'success';
      _syncBatchFailed = false;
    }
  }

  void _onRunnerStatusChanged() {
    if (_syncBatchDepth > 0) return;

    final statuses = <String>[
      bookmarks.status.value,
      recents.status.value,
      wellnessSync.status.value,
      playlists.status.value,
      accountState.status.value,
    ];
    if (statuses.contains('syncing')) {
      overallStatus.value = 'syncing';
    } else if (statuses.contains('error')) {
      overallStatus.value = 'error';
    } else if (statuses.contains('success')) {
      overallStatus.value = 'success';
    } else {
      overallStatus.value = 'idle';
    }
  }

  /// [owner]'s custom lists on this device.
  Future<PlaylistStore> openPlaylists(String owner) => _openPlaylists(owner);
  bool get canSync =>
      LibraryScope.enabled &&
      authenticatedOwner() == LibraryScope.owner &&
      LibraryScope.owner.startsWith('user:');

  void activateOwner(String? owner) {
    if (LibraryScope.owner != (owner ?? 'guest')) {
      lastFullSyncAt.value = null;
      overallStatus.value = 'idle';
      bookmarks.ownerChanged();
      playlists.ownerChanged();
      recents.ownerChanged();
      wellnessSync.ownerChanged();
      accountState.ownerChanged();
    }
    LibraryScope.activate(owner);
    if (owner != null) {
      final stamp = store.getInt('sync.$owner.bookmarks.last_synced');
      bookmarks.lastSynced.value = stamp == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true);
      final listsStamp = store.getInt('sync.$owner.playlists.last_synced');
      playlists.lastSynced.value = listsStamp == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(listsStamp, isUtc: true);
      recents.lastSynced.value =
          SyncCursor.load(store, owner, 'recent').lastSyncAt;
      wellnessSync.lastSynced.value =
          SyncCursor.load(store, owner, 'wellness').lastSyncAt;
      final accountStateStamp = store.getInt('sync.$owner.account_state.last_synced');
      accountState.lastSynced.value = accountStateStamp == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(accountStateStamp, isUtc: true);
    }
  }

  Future<DeviceSnapshotManifest> _captureDeviceSnapshot(
    String sourceOwner,
    String destinationOwner,
  ) async {
    if (!OwnerTransferGate.isExclusiveInCurrentZone) {
      throw StateError('Snapshot preflight requires the exclusive write barrier.');
    }

    var destinationNewStoreCount = 0;
    if (_usesDefaultStoragePaths) {
      final missing = await LocalLibrary.missingDatabaseNames(sourceOwner);
      if (!await PlaylistStore.databaseFileExists(sourceOwner)) {
        missing.add('playlists');
      }
      if (!await WellnessDatabaseController.databaseFileExists()) {
        missing.add('wellness');
      }

      destinationNewStoreCount +=
          (await LocalLibrary.missingDatabaseNames(destinationOwner)).length;
      if (!await PlaylistStore.databaseFileExists(destinationOwner)) {
        destinationNewStoreCount++;
      }

      if (missing.isNotEmpty) {
        return DeviceSnapshotManifest.unavailable(
          missingSourceStores: missing,
          destinationNewStoreCount: destinationNewStoreCount,
        );
      }
    }

    final sourceLibrary = await _openLibrary(sourceOwner);
    final destinationLibrary = await _openLibrary(destinationOwner);
    final sourcePlaylists = await _openPlaylists(sourceOwner);
    final destinationPlaylists = await _openPlaylists(destinationOwner);
    return DeviceSnapshotManifest.capture(
      sourceOwner: sourceOwner,
      destinationOwner: destinationOwner,
      sourceLibrary: sourceLibrary,
      destinationLibrary: destinationLibrary,
      sourcePlaylists: sourcePlaylists,
      destinationPlaylists: destinationPlaylists,
      wellnessDatabase: await wellness.database,
      preferences: store,
      destinationNewStoreCount: destinationNewStoreCount,
      sourceSha: _snapshotSourceSha,
      buildVersion: _snapshotBuildVersion,
    );
  }

  /// Invalidates owner-bound cursors before the first full reconciliation
  /// after a merge/re-key. The source namespace is invalidated after cleanup.
  Future<void> _invalidateSyncState(
    String owner, {
    bool resetRunnerState = true,
  }) async {
    await store.remove('sync.$owner.recent.cursor');
    await store.remove('sync.$owner.wellness.cursor');
    await store.remove('sync.$owner.bookmarks.last_synced');
    await store.remove('sync.$owner.playlists.last_synced');
    await (await _openPlaylists(owner)).resetCheckpoint();
    if (resetRunnerState && LibraryScope.owner == owner) {
      bookmarks.lastSynced.value = null;
      recents.lastSynced.value = null;
      wellnessSync.lastSynced.value = null;
      playlists.lastSynced.value = null;
    }
  }

  Set<String> _bookmarkJournal(String key) {
    final raw = store.getJson(key);
    if (raw == null) return <String>{};
    if (raw is! List || raw.any((value) => value is! String)) {
      throw FormatException('Invalid bookmark journal: $key');
    }
    return raw.cast<String>().toSet();
  }

  Future<Map<String, Object?>> _mergeBookmarkJournals(
    String fromOwner,
    String toOwner,
  ) async {
    if (fromOwner == toOwner) {
      return <String, Object?>{
        'known': <String>[],
        'deleted': <String>[],
      };
    }
    final sourceKnown = _bookmarkJournal('sync.$fromOwner.bookmarks.known');
    final sourceDeleted = _bookmarkJournal('sync.$fromOwner.bookmarks.deleted');
    final known = <String>{
      ...sourceKnown,
      ..._bookmarkJournal('sync.$toOwner.bookmarks.known'),
    };
    final deleted = <String>{
      ...sourceDeleted,
      ..._bookmarkJournal('sync.$toOwner.bookmarks.deleted'),
    };
    await store.setJson(
      'sync.$toOwner.bookmarks.known',
      known.toList()..sort(),
    );
    await store.setJson(
      'sync.$toOwner.bookmarks.deleted',
      deleted.toList()..sort(),
    );
    return <String, Object?>{
      'known': sourceKnown.toList()..sort(),
      'deleted': sourceDeleted.toList()..sort(),
    };
  }

  bool _sameJournal(Set<String> current, Object? snapshot) {
    if (snapshot is! List || snapshot.any((value) => value is! String)) {
      return false;
    }
    final expected = snapshot.cast<String>().toSet();
    return current.length == expected.length && current.containsAll(expected);
  }

  Future<bool> _clearBookmarkJournals(
    String owner,
    Map<String, Object?> snapshot,
  ) async {
    final knownKey = 'sync.$owner.bookmarks.known';
    final deletedKey = 'sync.$owner.bookmarks.deleted';
    final knownExists = store.getString(knownKey) != null;
    final deletedExists = store.getString(deletedKey) != null;

    // Preference removals are individually durable. If the process died after
    // removing the first key, accept it as already cleared while still checking
    // the remaining key against the original copied snapshot.
    if (knownExists &&
        !_sameJournal(_bookmarkJournal(knownKey), snapshot['known'])) {
      return false;
    }
    if (deletedExists &&
        !_sameJournal(_bookmarkJournal(deletedKey), snapshot['deleted'])) {
      return false;
    }
    if (knownExists) await store.remove(knownKey);
    if (deletedExists) await store.remove(deletedKey);
    return true;
  }

  @visibleForTesting
  Future<bool> clearBookmarkJournalsForTesting(
    String owner,
    Map<String, Object?> snapshot,
  ) =>
      OwnerTransferGate.exclusive(
        () => _clearBookmarkJournals(owner, snapshot),
      );

  /// Completes transfer sync without awaiting a SyncRunner that may be in
  /// retry backoff outside the transfer zone. The domain engines are invoked
  /// directly while the exclusive gate is held, then retain their normal API,
  /// revision, ACK and cursor behavior.
  Future<bool> _syncAllForOwnerTransfer(String owner) async {
    bool current() =>
        canSync && authenticatedOwner() == owner && LibraryScope.owner == owner;

    Future<void> retryTransient(Future<void> Function() operation) async {
      for (var attempt = 1; attempt <= 3; attempt++) {
        try {
          await operation();
          return;
        } catch (error) {
          if (attempt >= 3 || !SyncRunner.isTransientFailure(error)) rethrow;
          await Future<void>.delayed(Duration(seconds: attempt));
        }
      }
    }

    if (!current()) return false;
    final local = await _openLibrary(owner);

    await retryTransient(() => BookmarkSyncEngine(bookmarkRepository)
        .sync(owner, local.movies, local.tv, isCurrent: current));
    if (!current()) return false;
    await store.setInt('sync.$owner.bookmarks.last_synced', clock.nowUtcMs());

    await retryTransient(() => RecentSyncEngine(recentRepository, clock).sync(
          owner,
          local.recentMovies,
          local.recentEpisodes,
          isCurrent: current,
        ));
    if (!current()) return false;

    await retryTransient(() => WellnessSyncEngine(wellnessRepository, wellness, clock)
        .sync(owner, isCurrent: current));
    if (!current()) return false;

    // A transfer is not acknowledged until destination playlists and all
    // pending playlist operations have been accepted by Laravel. When playlist
    // sync is not configured, it is safe to proceed only if this account has no
    // playlist rows, items, queued operations, or unresolved transfer conflicts.
    final localPlaylists = await _openPlaylists(owner);
    final playlistSync = playlistRepository;
    if (playlistSync == null) {
      return !(await localPlaylists.hasUnacceptedTransferData());
    }
    for (var batch = 0; batch < 100; batch++) {
      var more = false;
      await retryTransient(() async {
        more = await PlaylistSyncEngine(playlistSync).sync(
          owner,
          localPlaylists,
          isCurrent: current,
        );
      });
      if (!current()) return false;
      if (!more) {
        await store.setInt('sync.$owner.playlists.last_synced', clock.nowUtcMs());
        return true;
      }
    }
    return false;
  }

  /// A transient remote failure leaves the durable copy markers and source
  /// stores untouched. It must not turn a successful login into a cache error;
  /// the next resume/login can retry the same owner transfer.
  Future<bool> _syncAllForOwnerTransferSafely(String owner) async {
    try {
      return await _syncAllForOwnerTransfer(owner);
    } catch (error) {
      if (SyncRunner.isTransientFailure(error)) return false;
      rethrow;
    }
  }

  /// Full, user-requested reconciliation. If an automatic pass is already
  /// active, wait for it and then force every domain once.
  Future<bool> syncAll() {
    final manual = _manualSyncInFlight;
    if (manual != null) return manual;

    final automatic = _automaticSyncInFlight;
    if (automatic != null) {
      return automatic.then<bool>(
        (_) => syncAll(),
        onError: (Object _, StackTrace __) => syncAll(),
      );
    }

    late final Future<bool> shared;
    shared = _performManualSyncAll().whenComplete(() {
      if (identical(_manualSyncInFlight, shared)) {
        _manualSyncInFlight = null;
      }
    });
    _manualSyncInFlight = shared;
    return shared;
  }

  Future<bool> _performManualSyncAll() async {
    final owner = authenticatedOwner();
    if (owner == null || !canSync) return false;

    _beginSyncBatch();
    var success = false;
    try {
      final bookmarkSuccess = await bookmarks.sync();
      final recentSuccess = await recents.sync();
      final wellnessSuccess = await wellnessSync.sync();
      final accountStateSuccess =
          accountStateEngine == null ? true : await accountState.sync();
      final playlistSuccess =
          playlistRepository == null ? true : await playlists.sync();

      success = bookmarkSuccess &&
          recentSuccess &&
          wellnessSuccess &&
          accountStateSuccess &&
          playlistSuccess;

      if (success && authenticatedOwner() == owner && canSync) {
        await _clearGuestCopy(owner);
        lastFullSyncAt.value = DateTime.now();
        if (accountStateEngine != null) {
          try {
            await onAccountStateSynchronized?.call(owner);
          } catch (_) {
            // UI hydration must not turn accepted server data into a sync error.
          }
        }
      }
      return success;
    } finally {
      _finishSyncBatch(success);
    }
  }

  Future<bool>? _uploadOnlyInFlight;

  Future<bool> uploadPendingLocalOnly() {
    final inFlight = _uploadOnlyInFlight;
    if (inFlight != null) return inFlight;
    late final Future<bool> shared;
    shared = _performUploadPendingLocalOnly().whenComplete(() {
      if (identical(_uploadOnlyInFlight, shared)) {
        _uploadOnlyInFlight = null;
      }
    });
    _uploadOnlyInFlight = shared;
    return shared;
  }

  Future<bool> _performUploadPendingLocalOnly() async {
    final owner = authenticatedOwner();
    if (owner == null || !canSync) return false;

    // Guest claims and owner re-keys use their existing full transfer protocol.
    if (store.getString('sync.guest.claimed_by') == owner ||
        store.getJson('sync.$owner.owner_rekey') != null) {
      // Ownership transfers are explicit one-off transactions. Never turn
      // the periodic upload-only timer into an implicit pull/reconciliation.
      return false;
    }

    final generation = LibraryScope.generation;
    bool current() =>
        canSync &&
        authenticatedOwner() == owner &&
        LibraryScope.owner == owner &&
        LibraryScope.generation == generation;

    Future<void> retryTransient(Future<void> Function() action) async {
      for (var attempt = 1; attempt <= 3; attempt++) {
        try {
          await action();
          return;
        } catch (error) {
          if (attempt >= 3 || !SyncRunner.isTransientFailure(error)) rethrow;
          await Future<void>.delayed(Duration(seconds: attempt));
        }
      }
    }

    final local = await _openLibrary(owner);
    if (!current()) return false;
    await retryTransient(() => BookmarkSyncEngine(bookmarkRepository)
        .uploadOnly(owner, local.movies, local.tv, isCurrent: current));
    if (!current()) return false;

    await retryTransient(() => RecentSyncEngine(recentRepository, clock)
        .uploadOnly(owner, local.recentMovies, local.recentEpisodes,
            isCurrent: current));
    if (!current()) return false;

    await retryTransient(() => WellnessSyncEngine(wellnessRepository, wellness, clock)
        .uploadOnly(owner, isCurrent: current));
    if (!current()) return false;

    if (accountStateEngine != null) {
      await retryTransient(() => accountStateEngine!.uploadOnly(owner, current));
      if (!current()) return false;
    }

    if (playlistRepository != null) {
      final playlistStore = await _openPlaylists(owner);
      if (!current()) return false;
      await retryTransient(() => PlaylistSyncEngine(playlistRepository!)
          .uploadOnly(owner, playlistStore, isCurrent: current));
      if (!current()) return false;
    }

    if (!current()) return false;
    await store.setInt(
      'sync.$owner.upload_only.last_success_utc',
      clock.nowUtcMs(),
    );
    return true;
  }


  /// Periodic foreground pass. Each domain uses its own last-success interval,
  /// while a previous error is retried on the next foreground poll.
  Future<bool> autoSyncAll() {
    final manual = _manualSyncInFlight;
    if (manual != null) return manual;

    final owner = authenticatedOwner();
    // A guest-to-account copy is not complete until every domain is accepted.
    // Never let interval-skipped runners make the local source eligible for
    // cleanup; force a full pass while the durable transfer marker exists.
    if (owner != null && store.getString('sync.guest.claimed_by') == owner) {
      return syncAll();
    }

    final automatic = _automaticSyncInFlight;
    if (automatic != null) return automatic;

    late final Future<bool> shared;
    shared = _performAutomaticSyncAll().whenComplete(() {
      if (identical(_automaticSyncInFlight, shared)) {
        _automaticSyncInFlight = null;
      }
    });
    _automaticSyncInFlight = shared;
    return shared;
  }

  Future<bool> _performAutomaticSyncAll() async {
    final owner = authenticatedOwner();
    if (owner == null || !canSync) return false;

    _beginSyncBatch();
    var success = false;
    try {
      final before = <SyncRunner, DateTime?>{
        bookmarks: bookmarks.lastSynced.value,
        recents: recents.lastSynced.value,
        wellnessSync: wellnessSync.lastSynced.value,
        playlists: playlists.lastSynced.value,
        accountState: accountState.lastSynced.value,
      };
      final accountStateBefore = accountState.lastSynced.value;

      final results = await Future.wait<bool>(<Future<bool>>[
        bookmarks.autoSync(),
        recents.autoSync(),
        wellnessSync.autoSync(),
        if (accountStateEngine != null) accountState.autoSync(),
        if (playlistRepository != null) playlists.autoSync(),
      ]);
      success = results.every((result) => result);

      if (success && authenticatedOwner() == owner && canSync) {
        await _clearGuestCopy(owner);
        final didAnyDomainSync = before.entries.any(
          (entry) => entry.key.lastSynced.value != entry.value,
        );
        if (didAnyDomainSync) lastFullSyncAt.value = DateTime.now();

        if (accountStateEngine != null &&
            accountState.lastSynced.value != accountStateBefore) {
          try {
            await onAccountStateSynchronized?.call(owner);
          } catch (_) {
            // Local UI hydration is separate from server sync acceptance.
          }
        }
      }
      return success;
    } finally {
      _finishSyncBatch(success);
    }
  }

  Future<void> mergeGuest(String owner) => OwnerTransferGate.exclusive(() async {
    final claimed = store.getString('sync.guest.claimed_by');
    // Failed/offline merges remain assigned to the account that claimed them.
    if (claimed != null && claimed != owner) {
      await _syncAllForOwnerTransferSafely(owner);
      return;
    }
    final manifest = await _captureDeviceSnapshot('guest', owner);
    await store.setJson('sync.guest.snapshot_manifest', manifest.toJson());
    if (!manifest.isReady) return;

    await store.setString('sync.guest.claimed_by', owner);
    final guest = await _openLibrary('guest');
    final account = await _openLibrary(owner);
    final copied = await guest.copyInto(account);
    await store.setJson('sync.guest.copied', copied);
    final bookmarkSnapshot = await _mergeBookmarkJournals('guest', owner);
    await store.setJson(
      'sync.guest.bookmarks.copied',
      bookmarkSnapshot,
    );
    final guestPlaylists = await _openPlaylists('guest');
    final accountPlaylists = await _openPlaylists(owner);
    final playlistSnapshot = await guestPlaylists.moveInto(accountPlaylists);
    await store.setJson('sync.guest.playlists.copied', playlistSnapshot);
    await wellness.moveOwner(fromOwnerId: 'guest', toOwnerId: owner);
    final validatedManifest = manifest.withWellnessValidation(
      passed: await wellness.validateDailySummaries(owner),
    );
    await store.setJson(
      'sync.guest.snapshot_manifest',
      validatedManifest.toJson(),
    );
    if (!validatedManifest.isReady) return;

    await _invalidateSyncState(owner);
    final mergeSynced = await _syncAllForOwnerTransferSafely(owner);
        if (mergeSynced) await _clearGuestCopy(owner);
  
  });

  /// Re-keys a legacy Firebase owner's local stores after the Laravel session
  /// has been established. Data remains in the source until the destination
  /// finishes bookmark, recent, and wellness synchronization. A durable
  /// marker lets the Firebase bridge retry this operation after process death.
  Future<bool> rekeyLocalOwner(String fromOwner, String toOwner) => OwnerTransferGate.exclusive(() async {
    if (fromOwner == toOwner) return true;
    if (!fromOwner.startsWith('user:') || !toOwner.startsWith('user:')) {
      throw ArgumentError('Owner re-key requires two user-scoped owners.');
    }
    if (!canSync ||
        authenticatedOwner() != toOwner ||
        LibraryScope.owner != toOwner) {
      return false;
    }

    final markerKey = 'sync.$toOwner.owner_rekey';
    final previous = store.getJson(markerKey);
    if (previous is Map && previous['from'] != null &&
        previous['from'] != fromOwner) {
      throw StateError('A different owner re-key is already pending.');
    }

    final manifest = await _captureDeviceSnapshot(fromOwner, toOwner);
    await store.setJson(markerKey, <String, Object?>{
      'from': fromOwner,
      'stage': 'preflight',
      'manifest': manifest.toJson(),
    });
    if (!manifest.isReady) return false;

    final source = await _openLibrary(fromOwner);
    final destination = await _openLibrary(toOwner);
    final snapshots = await source.copyInto(destination);
    final sourcePlaylists = await _openPlaylists(fromOwner);
    final destinationPlaylists = await _openPlaylists(toOwner);
    final playlistSnapshot =
        await sourcePlaylists.moveInto(destinationPlaylists);
    // A small durable marker is enough to retry: the source DB remains the
    // authoritative snapshot until every target operation is acknowledged.
    final bookmarkSnapshot =
        await _mergeBookmarkJournals(fromOwner, toOwner);
    await store.setJson(markerKey, <String, Object?>{
      'from': fromOwner,
      'stage': 'copied',
      'manifest': manifest.toJson(),
      'playlists': playlistSnapshot,
      'bookmarks': bookmarkSnapshot,
    });

    await wellness.moveOwner(
      fromOwnerId: fromOwner,
      toOwnerId: toOwner,
    );
    final validatedManifest = manifest.withWellnessValidation(
      passed: await wellness.validateDailySummaries(toOwner),
    );
    await store.setJson(markerKey, <String, Object?>{
      'from': fromOwner,
      'stage': 'wellness_validated',
      'manifest': validatedManifest.toJson(),
      'playlists': playlistSnapshot,
      'bookmarks': bookmarkSnapshot,
    });
    if (!validatedManifest.isReady) return false;

    await _invalidateSyncState(toOwner);
    final success = await _syncAllForOwnerTransferSafely(toOwner);
    if (!success ||
        authenticatedOwner() != toOwner ||
        LibraryScope.owner != toOwner) {
      return false;
    }

    final playlistsCleared =
        await sourcePlaylists.clearCopied(playlistSnapshot, destinationPlaylists);
    if (!playlistsCleared) return false;

    final libraryCleared = await source.clearCopied(snapshots);
    if (!libraryCleared) return false;
    final bookmarksCleared =
        await _clearBookmarkJournals(fromOwner, bookmarkSnapshot);
    if (!bookmarksCleared) return false;
    await _invalidateSyncState(fromOwner, resetRunnerState: false);
    await store.remove(markerKey);
    await destinationPlaylists.finalizeTransferReceipt(fromOwner);
    return true;
  
  });

  Future<bool> _clearGuestCopy(String owner) => OwnerTransferGate.exclusive(() async {
    if (store.getString('sync.guest.claimed_by') != owner) return false;
    final manifestRaw = store.getJson('sync.guest.snapshot_manifest');
    if (manifestRaw is! Map ||
        manifestRaw['status'] != 'READY' ||
        manifestRaw['wellness_rebuild_validation'] != 'passed' ||
        !DeviceSnapshotManifest.isAggregateOnly(manifestRaw)) {
      return false;
    }

    final raw = store.getJson('sync.guest.copied');
    if (raw is! List || raw.length != 4) return false;
    final snapshots = raw
        .map((rows) => (rows as List)
            .map((row) => Map<String, dynamic>.from(row))
            .toList())
        .toList();
    final playlistRaw = store.getJson('sync.guest.playlists.copied');
    if (playlistRaw is! Map) return false;
    final guestPlaylists = await _openPlaylists('guest');
    final accountPlaylists = await _openPlaylists(owner);
    final playlistsCleared = await guestPlaylists.clearCopied(
      Map<String, Object?>.from(playlistRaw),
      accountPlaylists,
    );
    if (!playlistsCleared) return false;

    final libraryCleared =
        await (await _openLibrary('guest')).clearCopied(snapshots);
    if (!libraryCleared) return false;
    final bookmarkRaw = store.getJson('sync.guest.bookmarks.copied');
    if (bookmarkRaw is! Map) return false;
    final bookmarksCleared = await _clearBookmarkJournals(
      'guest',
      Map<String, Object?>.from(bookmarkRaw),
    );
    if (!bookmarksCleared) return false;

    // Keep all markers until every source store and journal has passed. Each
    // clear operation is retry-safe if the process dies between stores.
    await _invalidateSyncState('guest', resetRunnerState: false);
    await store.remove('sync.guest.playlists.copied');
    await store.remove('sync.guest.bookmarks.copied');
    await store.remove('sync.guest.copied');
    await store.remove('sync.guest.snapshot_manifest');
    await store.remove('sync.guest.claimed_by');
    await accountPlaylists.finalizeTransferReceipt('guest');
    return true;
  
  });

  Future<void> deleteLocal(String owner) =>
      OwnerTransferGate.exclusive(() async {
        // Invalidate an old request before wiping its captured database handles.
        LibraryScope.generation++;
        await (await _openLibrary(owner)).clear();
        await (await _openPlaylists(owner)).clear();
        await wellness.permanentlyDeleteOwner(owner);
        await store.removePrefix('sync.$owner.');
        await accountStateEngine?.clearLocal(owner);
        if (store.getString('sync.guest.claimed_by') == owner) {
        await _clearGuestCopy(owner);
        await store.remove('sync.guest.claimed_by');
        }
      });

  void dispose() {
    for (final runner in <SyncRunner>[
      bookmarks,
      recents,
      wellnessSync,
      playlists,
      accountState,
    ]) {
      runner.status.removeListener(_onRunnerStatusChanged);
      runner.dispose();
    }
    overallStatus.dispose();
    lastFullSyncAt.dispose();
  }
}
