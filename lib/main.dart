import 'presentation/session/firebase_session_bridge.dart';
import 'data/sources/legacy_firebase_session.dart';
import 'presentation/notifications/in_app_message_controller.dart';
import 'presentation/notifications/notification_controller.dart';
import 'data/repositories/push_message_repository.dart';
import 'data/sources/push_messaging_client.dart';
import 'presentation/notifications/device_registration_controller.dart';
import 'presentation/notifications/push_message_controller.dart';
import 'services/in_app_messaging_service.dart';
import 'data/sync/sync_runtime.dart';
import 'data/sync/library_scope.dart';
import 'video_providers/provider_loader.dart';
import 'video_providers/source_catalog_bootstrap_runtime.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'data/ads/ad_events_controller.dart';
import 'services/hosted_ads_repository.dart';
import 'services/firebase_backend_config_controller.dart';
import 'presentation/config/bootstrap_view_model.dart';
import 'presentation/config/refresh_controller.dart';
import 'presentation/config/config_source_controller.dart';
import 'data/sources/firebase_config_source.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'services/local_account_data.dart';
import 'presentation/session/auth_runtime.dart';
import 'presentation/session/session_view_model.dart';
import 'presentation/billing/plus_controller.dart';
import 'services/plus_navigation.dart';
import 'services/auth_session_controller.dart';
import 'dart:async';
import 'dart:io';
import 'package:provider/provider.dart';
import 'core/config/app_environment.dart';
import 'core/config/app_runtime.dart';
import 'core/config/legacy_firebase_options.dart';
import 'core/di/injector.dart';
import 'core/network/network_runtime.dart';
import 'package:raven23/raven23_main.dart';
import 'models/translation.dart';
import 'provider/app_dependency_provider.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_downloader/flutter_downloader.dart';
// import 'package:media_kit/media_kit.dart';
import 'constants/app_constants.dart';
import 'functions/function.dart';
import 'provider/bookmark_provider.dart';
import 'provider/playlist_provider.dart';
import 'provider/recently_watched_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'provider/settings_provider.dart';
import 'provider/wellness_provider.dart';
import 'services/bookmark_sync_service.dart';
import 'services/recently_watched_sync_service.dart';
import 'services/media_link_navigation_service.dart';
import 'services/device_presentation_service.dart';
import 'services/home_widget_navigation_service.dart';
import 'singleton/sharedpreferences_singleton.dart';
import 'tv/platform/device_presentation.dart';
import 'tv/platform/device_presentation_detector.dart';
import 'manga/ui/manga_notification_service.dart';
import 'video_providers/unified/stream_host_priority_manager.dart';

bool isTablet(BuildContext context) {
  double screenWidth = MediaQuery.of(context).size.width;
  double threshold = 1000.0;
  return screenWidth > threshold;
}

SettingsProvider settingsProvider = SettingsProvider();
RecentProvider recentProvider = RecentProvider();
BookmarkProvider bookmarkProvider = BookmarkProvider();
PlaylistProvider playlistProvider = PlaylistProvider();
AppDependencyProvider appDependencyProvider = AppDependencyProvider();
WellnessProvider wellnessProvider = WellnessProvider.instance;

Future<DevicePresentation> appInitialize({
  DevicePresentationDetector? devicePresentationDetector,
}) async {
  WidgetsFlutterBinding.ensureInitialized();

  // Let Flutter paint behind Android's transparent gesture-navigation area.
  // Individual surfaces remain responsible for applying SafeArea padding to
  // interactive content.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  // Legacy Firebase adapters remain opt-in for the old-session migration
  // window. Explicit options keep this compatibility path independent of the
  // Google Services Gradle plugin; Google Sign-In uses its own OAuth contract.
  if (AppRuntime.firebaseEnabled || AppRuntime.fcmPushEnabled) {
    await Firebase.initializeApp(options: LegacyFirebaseOptions.android);
  }

  final devicePresentation = await resolveDevicePresentation(
    detector: devicePresentationDetector,
  );

  // Initialize MediaKit for video playback with multiple codec support
  // MediaKit.ensureInitialized();

  // Reset orientation to all orientations on app start
  // This is CRITICAL for handling ungraceful app termination (force-close, system kill)
  // When the app is killed while streaming in landscape mode, this ensures
  // orientation is reset on next app launch since dispose() never gets called
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Android 7.0 predates ISRG Root X1, which anchors the API's certificate.
  try {
    final root = await rootBundle.load('assets/ca/isrg-root-x1.pem');
    SecurityContext.defaultContext.setTrustedCertificatesBytes(
      root.buffer.asUint8List(),
    );
  } catch (_) {
    /* The platform already trusts it. */
  }
  await dotenv.load(fileName: '.env');
  await EasyLocalization.ensureInitialized();
  // Seed the shared version with the installed build so any synchronous reader
  // matches the binary instead of a hardcoded string that drifts.
  currentAppVersion = (await PackageInfo.fromPlatform()).version;
  sharedPrefsSingleton = await SharedPreferencesSingleton.getInstance();
  await StreamHostPriorityManager.instance.initialize();
  await MangaNotificationService.instance.initialize();
  await settingsProvider.getCurrentAppMode();
  await settingsProvider.getSharePlaybackDiagnostics();
  DevicePresentationService.instance.isTelevision =
      settingsProvider.appMode.resolve(devicePresentation) ==
      DevicePresentation.television;
  await clearVideoPlaybackCache();
  await FlutterDownloader.initialize(debug: true, ignoreSsl: true);

  await settingsProvider.getCurrentThemeMode();
  await settingsProvider.getCurrentMaterial3Mode();
  // Keep local-development builds fully offline from analytics providers.
  if (!AppRuntime.localDevelopment) {
    await settingsProvider.initMixpanel();
  }
  await settingsProvider.getCurrentAdultMode();
  await settingsProvider.getCurrentDefaultScreen();
  await settingsProvider.getCurrentImageQuality();
  await settingsProvider.getCurrentWatchCountry();
  await settingsProvider.applyPlayerPlaybackDefaultsIfNeeded();
  await settingsProvider.getSeekDuration();
  await settingsProvider.getHoldSpeeds();
  await settingsProvider.getMaxBufferDuration();
  await settingsProvider.getVideoResolution();
  await settingsProvider.applyPlayerSubtitleDefaultsIfNeeded();
  await settingsProvider.getSubtitleLanguage();
  await settingsProvider.getPreferredVidkingAudioLanguage();
  await settingsProvider.getSubtitleMode();
  await settingsProvider.getViewMode();
  await settingsProvider.getSubtitleSize();
  await settingsProvider.getForegroundSubtitleColor();
  await settingsProvider.getBackgroundSubtitleColor();
  await settingsProvider.getAppLanguage();
  await settingsProvider.getAppColorIndex();
  await settingsProvider.getCustomAppColor();
  await settingsProvider.getStreamProviderOrder();
  await settingsProvider.getPlayerTimeStyle();
  await settingsProvider.getUseProxyMode();
  await settingsProvider.getSubtitleStyle();
  await settingsProvider.getEnableNextEpisodeButton();
  await settingsProvider.getIntroDbSettings();
  await settingsProvider.getPlayerAmbientGlowEnabled();
  await settingsProvider.getAutoPipOnLeave();
  await settingsProvider.getStreamingDnd();
  await settingsProvider.getAutoLoadSources();
  settingsProvider.completeHydration();
  await recentProvider.fetchMovies();
  await recentProvider.fetchEpisodes();
  await bookmarkProvider.fetchBookmarks();
  await wellnessProvider.initialize();
  await appDependencyProvider.getRAVEN23Logo();
  await appDependencyProvider.getOccasionalTheme(preserveSelection: true);
  await appDependencyProvider.getAmbientMode();
  await appDependencyProvider.getFQUrl();
  await appDependencyProvider.getTmdbProxy();
  await appDependencyProvider.getUpdateConfiguration();

  return devicePresentation;
}

void main() async {
  final devicePresentation = await appInitialize();
  final environment = AppEnvironment.fromRuntime();
  final httpOverrides = MyHttpOverrides(
    verifiedHosts: {Uri.parse(environment.laravelApiUrl).host},
  );
  HttpOverrides.global = httpOverrides;
  final injector = await buildInjector(
    environment: environment,
    onAccountStateSynchronized: (owner) =>
        settingsProvider.reloadAccountScopedValues(expectedOwner: owner),
    deleteLocalData: (owner) async {
      await LocalAccountData.delete(owner);
      await bookmarkProvider.fetchBookmarks();
      await playlistProvider.load();
      await recentProvider.fetchMovies();
      await recentProvider.fetchEpisodes();
      await wellnessProvider.reload();
    },
  );
  final backendConfig = AppRuntime.firebaseEnabled
      ? FirebaseBackendConfigController(
          fallbackUrl: environment.laravelApiUrl,
          onUrlChanged: (url) {
            // Register the new host before credential-bearing requests use it.
            httpOverrides.verifiedHosts.add(Uri.parse(url).host.toLowerCase());
            injector.updateLaravelApiUrl(url);
          },
        )
      : null;
  if (backendConfig != null) unawaited(backendConfig.start());
  if (injector.migrationFlags.ads) {
    HostedAdsRepository.instance.configure(injector.adsRepository);
  } else {
    // Backend has no hosted ads catalog/impression/click routes yet. Disable
    // the loader itself so no unsupported /ads request can escape by accident.
    HostedAdsRepository.instance.disable();
  }
  if (injector.migrationFlags.ads) {
    // Observe each rendered frame so brief visibility interruptions reset dwell.
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  } else {
    // Keep row-reveal callbacks responsive without the detector's 500 ms
    // default batch, which can leave newly swiped-in cards blank briefly.
    VisibilityDetectorController.instance.updateInterval = const Duration(
      milliseconds: 80,
    );
  }
  final adsController = injector.migrationFlags.ads
      ? AdEventsController(injector.adsRepository)
      : null;
  ConfigLifecycle? configController;
  // Laravel bootstrap is the production authority for update and
  // maintenance policy. It must run even when Firebase is disabled.
  if (AppRuntime.shouldLoadBackendConfig(
    debugMode: kDebugMode,
    configMigrationEnabled: injector.migrationFlags.config,
  )) {
    final bootstrap = BootstrapViewModel(
      injector.configRepository,
      appDependencyProvider,
    );
    final sourceController = ConfigSourceController(
      injector.configRepository,
      bootstrap,
      injector.kvStore,
      SdkFirebaseConfigSource(),
      firebaseFallbackEnabled: AppRuntime.firebaseEnabled,
    );
    await sourceController.hydrate();
    configController = sourceController;
  }
  AuthRuntime.configure(injector.session);
  SyncRuntime.configure(
    injector.syncCoordinator,
    enabled: injector.migrationFlags.auth && injector.migrationFlags.sync,
  );
  if (SyncRuntime.enabled) {
    await BookmarkSyncService.instance.init();
    await RecentlyWatchedSyncService.instance.init();
    wellnessProvider.syncService.bind();
    injector.session.ownerId.addListener(() {
      // The new identity is published before guest/Firebase transfer finishes.
      // The upload scheduler is triggered by the post-transfer callback below.
      bookmarkProvider.resetForOwner();
      playlistProvider.resetForOwner();
      recentProvider.resetForOwner();
      final owner = injector.session.ownerId.value ?? 'guest';
      unawaited(
        settingsProvider
            .reloadAccountScopedValues(expectedOwner: owner)
            .catchError((Object _) {}),
      );
      unawaited(bookmarkProvider.fetchBookmarks());
      unawaited(playlistProvider.load());
      unawaited(recentProvider.fetchMovies());
      unawaited(recentProvider.fetchEpisodes());
    });
  }
  final firebaseSession = AppRuntime.firebaseEnabled
      ? FirebaseSessionBridge(
          session: injector.session,
          legacy: SdkLegacyFirebaseSession(),
          preferences: injector.kvStore,
          moveLocalOwner: (from, to) async {
            final moved =
                await injector.syncCoordinator.rekeyLocalOwner(from, to);
            if (!moved) {
              throw StateError('Local Firebase owner transfer is not yet synchronized.');
            }
            // The one-off owner transfer is complete; now schedule the
            // destination account's upload-only work.
            SyncRuntime.sessionChanged();
            await bookmarkProvider.fetchBookmarks();
            await recentProvider.fetchMovies();
            await recentProvider.fetchEpisodes();
            await playlistProvider.load();
            await wellnessProvider.reload();
          },
        )
      : null;
  {
    await injector.session.restore();
    await settingsProvider.reloadAccountScopedValues(
      expectedOwner: LibraryScope.owner,
    );
    // Costs one round trip on the first launch after upgrading from 4.2.x,
    // which keeps those users out of the sign-in screen. A slow network lets
    // the app start while the exchange finishes in the background.
    if (firebaseSession != null) {
      await firebaseSession.run().timeout(
        const Duration(seconds: 10),
        onTimeout: () {},
      );
    }
    AuthSessionController.instance.initialize();
    // Plus is server-owned. Keep local development independent of an
    // unconfigured Laravel billing endpoint; production starts it normally.
    if (!AppRuntime.localDevelopment) {
      await injector.plus.start();
      installPlusOffer();
    }
    await wellnessProvider.bindLaravelOwner(injector.session.ownerId);
    if (SyncRuntime.enabled) {
      await bookmarkProvider.fetchBookmarks();
      await recentProvider.fetchMovies();
      await recentProvider.fetchEpisodes();
    }
    // Run source-catalog readiness and account upload scheduling in parallel.
    // This startup hook never downloads account snapshots or hydrates them.
    String? startupAccountScheduledOwner;
    SourceCatalogBootstrapRuntime.instance.configure(
      () async {
        final sourceSync = ProviderLoader.initializeSourceCatalog();
        final accountSync = () async {
          final owner = injector.session.ownerId.value;
          if (owner == null ||
              !SyncRuntime.enabled ||
              !injector.syncCoordinator.canSync) {
            return true;
          }
          if (startupAccountScheduledOwner == owner) return true;
          if (LibraryScope.owner != owner) return true;

          SyncRuntime.sessionChanged();
          startupAccountScheduledOwner = owner;
          return true;
        }();

        final results = await Future.wait<bool>(<Future<bool>>[
          sourceSync.then<bool>((_) => true),
          accountSync,
        ]);
        if (results.any((success) => !success)) {
          throw StateError('The startup account reconciliation was not accepted.');
        }
      },
      hasVerifiedLocalCatalog: ProviderLoader.hasVerifiedLocalSourceCatalog,
    );
    // Read after the owner is known, so the first frame shows this account's.
    await playlistProvider.load();
  }
  // The in-app presentation queue is independent from device-push delivery.
  // Public polling remains disabled until Laravel exposes the matching
  // messages/active contract; no FCM or OneSignal client is created here.
  final messages = InAppMessageController(
    injector.announcementRepository,
    injector.kvStore,
    InAppMessagingService.present,
    publicAnnouncementsEnabled: AppRuntime.publicAnnouncementsEnabled,
    currentOwner: () => injector.session.accountId.value,
  );
  final PushMessagingClient? pushMessaging =
      AppRuntime.fcmPushEnabled ? SdkPushMessagingClient() : null;
  final DeviceRegistrationController? deviceRegistration =
      pushMessaging == null
          ? null
          : DeviceRegistrationController(
              injector.deviceRepository,
              injector.session,
              injector.kvStore,
              pushMessaging,
              platform: Platform.operatingSystem,
              appVersion: currentAppVersion,
              deviceFields: injector.deviceIdentity.fields,
              canRegister: () =>
                  MangaNotificationService.instance.areNotificationsEnabled,
            );
  final PushMessageController? pushMessages = pushMessaging == null
      ? null
      : PushMessageController(
          PushMessageRepository(injector.laravelDio),
          messages,
          currentOwner: () => injector.session.accountId.value,
          currentToken: () => injector.session.token,
        );
  final notifications = NotificationController(
    messages: messages,
    devices: deviceRegistration,
    messaging: pushMessaging,
    pushMessages: pushMessages,
    accountChanges: injector.session.accountId,
  );
  NetworkRuntime.configure(
    publicDio: injector.publicDio,
    httpCache: injector.httpCache,
    tmdb: injector.tmdbRepository,
  );
  Timer.run(
    () =>
        unawaited(injector.httpCache.pruneExpired().catchError((Object _) {})),
  );
  HomeWidgetNavigationService.configure(
    source: () => (
      language: settingsProvider.appLanguage,
      useProxy: settingsProvider.enableProxy,
      proxy: appDependencyProvider.tmdbProxy,
    ),
  );
  await MediaLinkNavigationService.initialize();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<SessionViewModel>.value(value: injector.session),
        ChangeNotifierProvider<PlusController>.value(value: injector.plus),
        ChangeNotifierProvider<PlaylistProvider>.value(value: playlistProvider),
      ],
      child: Provider<AppInjector>.value(
        value: injector,
        child: EasyLocalization(
          supportedLocales: Translation.all,
          path: 'assets/translations',
          fallbackLocale: Translation.all[0],
          // SettingsProvider is the single source of truth for language
          // preference. A saved locale is cleared whenever System mode is active.
          startLocale: Translation.resolveAppLocale(
            settingsProvider.appLanguage,
            WidgetsBinding.instance.platformDispatcher.locales,
          ),
          child: _SystemLocaleObserver(
            child: Raven23App(
              settingsProvider: settingsProvider,
              recentProvider: recentProvider,
              bookmarkProvider: bookmarkProvider,
              appDependencyProvider: appDependencyProvider,
              devicePresentation: devicePresentation,
              configController: configController,
              backendConfigController: backendConfig,
              adsController: adsController,
              notifications: notifications,
              firebaseSession: firebaseSession,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Keeps System language mode in sync when the device locale changes while
/// RAVEN23 remains open.
class _SystemLocaleObserver extends StatefulWidget {
  const _SystemLocaleObserver({required this.child});

  final Widget child;

  @override
  State<_SystemLocaleObserver> createState() => _SystemLocaleObserverState();
}

class _SystemLocaleObserverState extends State<_SystemLocaleObserver>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    super.didChangeLocales(locales);
    if (!mounted || settingsProvider.appLanguage != 'system') return;
    unawaited(_applySystemLocale(locales));
  }

  bool _didCheckLegacyDefault = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didCheckLegacyDefault) return;
    _didCheckLegacyDefault = true;

    // Older builds persisted English as the inherited default even when the
    // user never selected it. A missing EasyLocalization savedLocale tells us
    // this was not an explicit English choice, so migrate it to System.
    final localization = EasyLocalization.of(context);
    if (settingsProvider.appLanguage == 'en' &&
        localization?.savedLocale == null) {
      settingsProvider.appLanguage = 'system';
      unawaited(_applySystemLocale(null));
    }
  }

  Future<void> _applySystemLocale(List<Locale>? locales) async {
    if (!mounted || settingsProvider.appLanguage != 'system') return;
    final localization = EasyLocalization.of(context);
    if (localization == null) return;

    final resolved = Translation.resolveAppLocale(
      'system',
      locales ?? WidgetsBinding.instance.platformDispatcher.locales,
    );
    await localization.setLocale(resolved);
    if (!mounted || settingsProvider.appLanguage != 'system') return;
    // Do not persist a single resolved language; System mode must be resolved
    // again when the app or device locale changes.
    await localization.deleteSaveLocale();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
