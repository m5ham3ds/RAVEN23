import 'dart:async';
import '../../data/repositories/announcement_repository.dart';
import '../../data/repositories/device_repository.dart';
import '../../data/repositories/bookmark_repository.dart';
import '../../data/repositories/playlist_repository.dart';
import '../../data/repositories/recently_watched_repository.dart';
import '../../data/repositories/wellness_repository.dart';
import '../../data/sync/laravel_sync_coordinator.dart';
import '../../data/sync/sync_runtime.dart';
import '../../data/sync/account_state_sync_engine.dart';
import '../../data/sync/account_state_local_store.dart';
import '../../data/sync/library_scope.dart';
import 'package:raven23/data/repositories/ads_repository.dart';
import 'package:raven23/data/repositories/auth_repository.dart';
import 'package:raven23/data/repositories/billing_repository.dart';
import 'package:raven23/presentation/billing/plus_controller.dart';
import 'package:raven23/data/repositories/config_repository.dart';
import 'package:raven23/data/sources/device_identity.dart';
import 'package:raven23/data/sources/laravel_api.dart';
import 'package:raven23/data/sources/google_identity_client.dart';
import 'package:raven23/presentation/session/session_view_model.dart';
import 'package:raven23/core/network/interceptors/auth_interceptor.dart';
import 'package:raven23/services/local_account_data.dart';
import 'package:raven23/services/playback_diagnostics_runtime.dart';
import 'package:raven23/preferences/setting_preferences.dart';
import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:raven23/core/cache/http_cache.dart';
import 'package:raven23/core/cache/response_cache_store.dart';
import 'package:raven23/data/repositories/tmdb_repository.dart';
import 'package:raven23/data/sources/tmdb_api.dart';
import 'package:raven23/core/config/app_environment.dart';
import 'package:raven23/core/config/app_runtime.dart';
import 'package:raven23/core/config/migration_flags.dart';
import 'package:raven23/core/network/dio_factory.dart';
import 'package:raven23/core/storage/kv_store.dart';
import 'package:raven23/core/storage/secure_token_store.dart';
import 'package:raven23/core/time/server_clock.dart';

/// Owns dependencies for one app lifecycle; pass this object through Provider.
class AppInjector {
  const AppInjector._({
    required this.environment,
    required this.migrationFlags,
    required this.kvStore,
    required this.tokenStore,
    required this.serverClock,
    required this.publicDio,
    required this.laravelDio,
    required this.httpCache,
    required this.tmdbRepository,
    required this.authRepository,
    required this.configRepository,
    required this.adsRepository,
    required this.deviceRepository,
    required this.deviceIdentity,
    required this.announcementRepository,
    required this.session,
    required this.syncCoordinator,
    required this.billingRepository,
    required this.plus,
    required this.playbackDiagnostics,
  });

  final AppEnvironment environment;
  final MigrationFlags migrationFlags;
  final KvStore kvStore;
  final SecureTokenStore tokenStore;
  final ServerClock serverClock;
  final Dio publicDio;
  final Dio laravelDio;
  final HttpCache httpCache;
  final TmdbRepository tmdbRepository;

  final AuthRepository authRepository;
  final ConfigRepository configRepository;
  final AdsRepository adsRepository;
  final DeviceRepository deviceRepository;
  final DeviceIdentity deviceIdentity;
  final AnnouncementRepository announcementRepository;
  final SessionViewModel session;
  final LaravelSyncCoordinator syncCoordinator;
  final BillingRepository billingRepository;

  /// RAVEN23 Plus for the signed-in account; it also drives AdsPolicy.
  final PlusController plus;
  final PlaybackDiagnosticsRuntime playbackDiagnostics;

  /// Existing repositories share this client, so their next request uses the
  /// new endpoint without rebuilding the session or billing controllers.
  void updateLaravelApiUrl(String url) {
    laravelDio.options.baseUrl = AppEnvironment.normalizeLaravelApiUrl(url);
  }

  Future<void> dispose() async {
    playbackDiagnostics.dispose();
    plus.dispose();
    session.dispose();
    syncCoordinator.dispose();
    await adsRepository.dispose();
    publicDio.close(force: true);
    laravelDio.close(force: true);
    await httpCache.close();
  }
}

Future<AppInjector> buildInjector({
  AppEnvironment? environment,
  MigrationFlags? migrationFlags,
  KvStore? kvStore,
  SecureTokenStore? tokenStore,
  ServerClock? serverClock,
  Dio? publicDio,
  Dio? laravelDio,
  CacheStore? responseCacheStore,
  GoogleIdentityClient? googleIdentity,
  Future<void> Function(String)? deleteLocalData,
  Future<void> Function(String owner)? onAccountStateSynchronized,
}) async {
  if (publicDio != null && identical(publicDio, laravelDio)) {
    throw ArgumentError(
        'Public and Laravel clients must be separate instances.');
  }
  final config = environment ?? AppEnvironment.fromRuntime();
  final preferences = kvStore ?? await KvStore.create();
  CacheStore cacheStore;
  if (responseCacheStore != null) {
    cacheStore = responseCacheStore;
  } else {
    try {
      cacheStore = await ResponseCacheStore.open();
    } catch (_) {
      cacheStore = MemCacheStore(maxSize: 16 * 1024 * 1024);
    }
  }
  final cache = HttpCache(cacheStore);
  final publicClient = createPublicDio(config, dio: publicDio, httpCache: cache);
  final laravelClient = createLaravelDio(config, dio: laravelDio, httpCache: cache);
  final tokens = tokenStore ?? SecureTokenStore();
  // Share one stable identity source between authentication and push
  // registration so every backend record describes the same installation.
  final deviceIdentity = DeviceIdentity(preferences);
  final auth = AuthRepository(
    LaravelApi(laravelClient),
    deviceFields: deviceIdentity.fields,
  );
  final flags = migrationFlags ?? MigrationFlags.fromRuntime();
  final clock = serverClock ?? ServerClock(preferences);
  final syncEnabled = flags.auth && flags.sync;
  late final SessionViewModel session;
  final sync = LaravelSyncCoordinator(
    bookmarkRepository: BookmarkRepository(laravelClient, preferences),
    playlistRepository: PlaylistRepository(laravelClient),
    recentRepository: RecentlyWatchedRepository(laravelClient, preferences, clock),
    wellnessRepository: WellnessRepository(laravelClient, preferences, clock),
    accountStateEngine: AccountStateSyncEngine(
      api: LaravelApi(laravelClient),
      store: preferences,
      localStore: AccountStateLocalStore(),
    ),
    onAccountStateSynchronized: onAccountStateSynchronized,
    store: preferences, clock: clock, authenticatedOwner: () => session.token == null ? null : session.ownerId.value);
  session = SessionViewModel(repository: auth, tokens: tokens,
      preferences: preferences, cache: cache,
      localGuestOnly: AppRuntime.localDevelopment, google: googleIdentity,
      deleteLocalData: (owner) async {
        if (syncEnabled) await sync.deleteLocal(owner);
        await (deleteLocalData ?? LocalAccountData.delete)(owner);
      },
      onOwnerChanged: syncEnabled ? (owner) {
        LibraryScope.enabled = true;
        LibraryScope.clock = clock;
        LibraryScope.store = preferences;
        sync.activateOwner(owner);
      } : null,
      mergeGuestData: syncEnabled ? (user) => sync.mergeGuest('user:${user.id}') : null,
      onAuthenticatedOwnerReady: syncEnabled ? (owner) {
        if (sync.canSync && sync.authenticatedOwner() == owner) {
          // Login has completed the guest-to-account transfer. Schedule the
          // regular upload-only pass instead of starting a full account pull.
          SyncRuntime.sessionChanged();
        }
      } : null);
  laravelClient.interceptors.insert(0, AuthInterceptor(session, config.laravelApiUrl,
      apiUrlProvider: () => laravelClient.options.baseUrl));
  final playbackDiagnostics = PlaybackDiagnosticsRuntime.install(
    api: LaravelApi(laravelClient),
    preferences: SettingsPreferences(),
    sessionNotifier: session,
    isAuthenticated: () =>
        !session.localGuestOnly && session.user != null && session.token != null,
    accountKey: () => session.ownerId.value,
  );
  final billing = BillingRepository(laravelClient);
  return AppInjector._(
    environment: config,
    migrationFlags: flags,
    kvStore: preferences,
    tokenStore: tokens,
    serverClock: clock,
    publicDio: publicClient,
    laravelDio: laravelClient,
    httpCache: cache,
    tmdbRepository: TmdbRepository(TmdbApi(publicClient)),
    authRepository: auth,
    configRepository: ConfigRepository(laravelClient, preferences),
    adsRepository: AdsRepository(laravelClient),
    deviceRepository: DeviceRepository(laravelClient),
    deviceIdentity: deviceIdentity,
    announcementRepository: AnnouncementRepository(laravelClient),
    session: session,
    syncCoordinator: sync,
    billingRepository: billing,
    plus: PlusController(
        repository: billing, store: preferences, owner: session.ownerId),
    playbackDiagnostics: playbackDiagnostics,
  );
}
