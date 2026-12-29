import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_remote_config/firebase_remote_config.dart';

import 'package:dio/dio.dart';
import 'package:raven23/constants/app_constants.dart';
import 'package:raven23/constants/api_constants.dart';
import 'package:raven23/preferences/app_dependency_preferences.dart';
import 'package:raven23/core/storage/kv_store.dart';
import 'package:raven23/data/models/bootstrap_config.dart';
import 'package:raven23/data/repositories/config_repository.dart';
import 'package:raven23/data/sources/firebase_config_source.dart';
import 'package:raven23/presentation/config/bootstrap_view_model.dart';
import 'package:raven23/presentation/config/config_source_controller.dart';
import 'package:raven23/provider/app_dependency_provider.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_dio.dart';
import '../support/fake_adsterra_webview.dart';
import 'package:raven23/models/adsterra_playback_ads_config.dart';

class FakeFirebaseConfigSource implements FirebaseConfigSource {
  final hints = StreamController<void>.broadcast(sync: true);
  BootstrapConfig? payload;
  Future<BootstrapConfig?>? pending;
  int fetches = 0;
  int updateSubscriptions = 0;
  @override
  Stream<void> get updates {
    updateSubscriptions++;
    return hints.stream;
  }
  @override
  Future<BootstrapConfig?> refresh() async {
    fetches++;
    return pending == null ? payload : await pending;
  }
}

class FakeRemoteConfigSdk extends Fake implements FirebaseRemoteConfig {
  bool offline = false;
  final values = <String, RemoteConfigValue>{};
  @override
  Future<void> setConfigSettings(RemoteConfigSettings settings) async {}
  @override
  Future<void> setDefaults(Map<String, dynamic> parameters) async {}
  @override
  Future<bool> activate() async => false;
  @override
  Future<bool> fetchAndActivate() async {
    if (offline) throw StateError('offline');
    return false;
  }

  @override
  Map<String, RemoteConfigValue> getAll() => values;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDioAdapter adapter;
  late Dio dio;
  late KvStore store;
  late AppDependencyProvider provider;
  late ConfigRepository repository;
  late FakeFirebaseConfigSource firebase;
  late ConfigSourceController controller;

  ConfigSourceController createController() => ConfigSourceController(
    repository,
    BootstrapViewModel(repository, provider),
    store,
    firebase,
  );
  void respond(String? source, {String logo = 'Laravel', bool stream = false}) {
    adapter.enqueueJson(
      {
        'success': true,
        'data': {
          if (source != null) 'config_source': source,
          'branding': {'app_logo_url': logo},
          'features': {'enable_stream': stream},
        },
      },
      headers: {
        'etag': ['"$source-$logo"'],
      },
    );
  }

  setUp(() async {
    dotenv.testLoad(
      fileInput:
          'TMDB_API_KEY=test\nMIXPANEL_API_KEY=test\nRAVEN23_API_URL=https://fallback.test',
    );
    SharedPreferences.setMockInitialValues({});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    store = KvStore(sharedPrefsSingleton);
    adapter = FakeDioAdapter();
    dio = Dio(BaseOptions(baseUrl: 'https://backend.test/api/v1/'))
      ..httpClientAdapter = adapter;
    repository = ConfigRepository(dio, store);
    provider = AppDependencyProvider();
    firebase = FakeFirebaseConfigSource()
      ..payload = firebaseConfigSnapshot({
        'app_logo_url': 'Firebase',
        'enable_stream': true,
      });
    controller = createController();
  });
  tearDown(() async {
    controller.dispose();
    provider.dispose();
    await firebase.hints.close();
    dio.close();
  });

  test(
    'new runtime settings survive source selection and offline cache, then reset on switch',
    () async {
      firebase.payload = firebaseConfigSnapshot({
        'banner_ad_network': 'clickadu',
        'clickadu_banner_enabled': 'true',
        'clickadu_tv_enabled': 'true',
        'clickadu_banners': testClickaduCatalog,
        'ad_block_gate_enabled': 'true',
        'download_popup_enabled': 'true',
        'download_popup_frequency_minutes': '7',
        'player_exit_popup_relaunch_enabled': 'true',
        'player_exit_popup_relaunch_max_hours': '12',
        'telegram_channel_url': 'https://t.me/raven23',
        // Firebase no longer owns APK links; those are published by Laravel.
        'app_download_url_arm64_v8a': 'https://obsolete-firebase.test/arm64.apk',
      });
      void expectModern({String? abiDownloadUrl}) {
        expect(provider.remoteConfigApplied, isTrue);
        expect(provider.bannerAdNetwork, 'clickadu');
        expect(
          provider.bannerAdsForPlacement('downloads')?.network,
          AdNetwork.clickadu,
        );
        expect(
          provider
              .bannerAdsForPlacement('downloads', television: true)
              ?.network,
          AdNetwork.clickadu,
        );
        expect(provider.adBlockGateEnabled, isTrue);
        expect(
          provider.popupTrigger(PlaybackAdStage.download)?.frequencyMinutes,
          7,
        );
        expect(provider.telegramChannelUrl.toString(), 'https://t.me/raven23');
        expect(
          provider.abiDownloadUrls['arm64-v8a'],
          abiDownloadUrl,
        );
      }

      respond('firebase');
      await controller.boot();
      expectModern();
      controller.dispose();
      provider.dispose();
      provider = AppDependencyProvider();
      controller = createController();
      await controller.hydrate();
      expectModern();

      // A Laravel payload carries the same settings in its owned sections.
      adapter.enqueueJson({
        'success': true,
        'data': {
          'config_source': 'laravel',
          'ads': {
            'banner_ad_network': 'clickadu',
            'clickadu_banner_enabled': true,
            'clickadu_tv_enabled': true,
            'clickadu_banners': jsonDecode(testClickaduCatalog),
            'download_popup_enabled': true,
            'download_popup_frequency_minutes': 7,
          },
          'features': {'ad_block_gate_enabled': true},
          'network': {'telegram_channel_url': 'https://t.me/raven23'},
          'updates': {
            'app_download_url_arm64_v8a': 'https://download.test/arm64.apk',
          },
        },
      });
      await controller.onResume();
      expectModern(abiDownloadUrl: 'https://download.test/arm64.apk');
      controller.dispose();
      provider.dispose();
      provider = AppDependencyProvider();
      controller = createController();
      await controller.hydrate();
      expectModern(abiDownloadUrl: 'https://download.test/arm64.apk');

      // Switch back to a minimal Firebase snapshot. Same-source Laravel
      // sparse updates preserve omitted keys, but a real authority switch must
      // not leak Laravel-only runtime values into the Firebase fallback.
      firebase.payload = firebaseConfigSnapshot({
        'app_logo_url': 'Firebase minimal',
        'enable_stream': true,
      });
      respond('firebase');
      await controller.onResume();
      expect(provider.raven23Logo, 'Firebase minimal');
      expect(provider.bannerAdsForPlacement('downloads'), isNull);
      expect(provider.adBlockGateEnabled, isFalse);
      expect(provider.popupTrigger(PlaybackAdStage.download), isNull);
      expect(provider.telegramChannelUrl, isNull);
      expect(provider.abiDownloadUrls, isEmpty);
    },
  );

  test(
    'Laravel bootstrap works with Firebase disabled and never touches its SDK',
    () async {
      await sharedPrefsSingleton.setString(
        AppDependencies.RAVEN23_LOGO_URL,
        'Legacy device logo',
      );
      await sharedPrefsSingleton.setString(
        AppDependencies.RAVEN23_API_URL,
        'https://legacy-scraper.test',
      );
      await sharedPrefsSingleton.setStringList(
        AppDependencies.RAVEN23_API_INSTANCES,
        ['https://legacy-a.test', 'https://legacy-b.test'],
      );

      // An older Firebase-configured release may have left a Firebase
      // bootstrap snapshot and ETag. Laravel-only builds must ignore both.
      await store.setJson('config.bootstrap.snapshot', {
        'data': firebaseConfigSnapshot({
          'app_logo_url': 'Stale Firebase logo',
          'enable_stream': false,
        }).toJson(),
        'etag': '"stale-firebase-validator"',
        'validated_at': DateTime.now().toUtc().toIso8601String(),
      });

      controller.dispose();
      provider.dispose();
      provider = AppDependencyProvider();
      controller = ConfigSourceController(
        repository,
        BootstrapViewModel(repository, provider),
        store,
        firebase,
        firebaseFallbackEnabled: false,
      );

      await controller.hydrate();
      expect(provider.raven23Logo, 'Legacy device logo');
      expect(provider.configuredRaven23APIURL, 'https://legacy-scraper.test');
      expect(provider.raven23APIInstances, [
        'https://legacy-a.test',
        'https://legacy-b.test',
      ]);

      adapter.enqueueJson({
        'success': true,
        'data': {
          'config_source': 'laravel',
          'updates': {
            'forced_update': true,
            'latest_version': '5.0.0',
            'latest_build_number': 500,
            'min_build_number': 450,
            'app_download_url': 'https://download.test/raven23.apk',
            'change_log': 'Runtime policy test',
          },
          'runtime_settings': {
            'maintenance_mode': true,
            'maintenance_message': 'Scheduled maintenance',
          },
        },
      }, headers: {
        'etag': ['"production-laravel-1"'],
      });
      await controller.boot();

      expect(adapter.requests, hasLength(1));
      expect(
        adapter.requests.single.headers.containsKey('If-None-Match'),
        isFalse,
        reason: 'A cached Firebase ETag must not validate a Laravel response.',
      );

      // Sparse server policy updates must not wipe local fields that are not
      // part of this public bootstrap contract.
      expect(provider.raven23Logo, 'Legacy device logo');
      expect(provider.configuredRaven23APIURL, 'https://legacy-scraper.test');
      expect(provider.raven23APIInstances, [
        'https://legacy-a.test',
        'https://legacy-b.test',
      ]);
      expect(provider.isForcedUpdate, isTrue);
      expect(provider.latestBuildNumber, 500);
      expect(provider.minimumBuildNumber, 450);
      expect(provider.maintenanceMode, isTrue);
      expect(provider.maintenanceMessage, 'Scheduled maintenance');
      expect(firebase.fetches, 0);
      expect(firebase.updateSubscriptions, 0);

      // A Firebase update cannot reach this controller in a Firebase-free
      // production build, so the Laravel-selected snapshot remains in force.
      firebase.payload = firebaseConfigSnapshot({
        'app_logo_url': 'Must not replace Laravel',
        'enable_stream': false,
      });
      firebase.hints.add(null);
      await pumpEventQueue();
      expect(provider.raven23Logo, 'Production Laravel');
      expect(provider.displayWatchNowButton, isTrue);
      expect(adapter.requests, hasLength(1));
    },
  );

  test(
    'Laravel chooses Firebase without applying Laravel payload fields',
    () async {
      respond('firebase');
      await controller.boot();
      expect(provider.raven23Logo, 'Firebase');
      expect(provider.displayWatchNowButton, isTrue);
      expect(firebase.fetches, 1);
    },
  );
  test(
    'one running build switches in both directions and keeps source caches separate',
    () async {
      respond('laravel');
      await controller.boot();
      expect(provider.raven23Logo, 'Laravel');
      expect(provider.displayWatchNowButton, isFalse);
      expect(firebase.fetches, 0);
      respond('firebase');
      await controller.onResume();
      expect(provider.raven23Logo, 'Firebase');
      expect(provider.displayWatchNowButton, isTrue);
      respond('laravel', logo: 'Laravel 2');
      await controller.onResume();
      expect(provider.raven23Logo, 'Laravel 2');
      expect(provider.displayWatchNowButton, isFalse);
      firebase.payload = null;
      respond('firebase');
      await controller.onResume();
      expect(provider.raven23Logo, 'Firebase');
      expect(adapter.requests.length, 4);
      expect(dio.options.baseUrl, 'https://backend.test/api/v1/');
    },
  );

  for (final source in ['laravel', 'firebase']) {
    test(
      'offline restart restores the $source choice and matching payload',
      () async {
        respond(source);
        await controller.boot();
        controller.dispose();
        provider.dispose();
        provider = AppDependencyProvider();
        repository = ConfigRepository(dio, KvStore(sharedPrefsSingleton));
        controller = createController();
        firebase.payload = null;
        await controller.hydrate();
        expect(
          provider.raven23Logo,
          source == 'firebase' ? 'Firebase' : 'Laravel',
        );
        adapter.enqueueError();
        await controller.boot();
        expect(
          provider.raven23Logo,
          source == 'firebase' ? 'Firebase' : 'Laravel',
        );
        expect(provider.displayWatchNowButton, source == 'firebase');
      },
    );
    test('304 validates the cached $source choice on every resume', () async {
      respond(source);
      await controller.boot();
      for (var i = 0; i < 2; i++) {
        adapter.enqueueJson(null, statusCode: 304);
        await controller.onResume();
      }
      expect(adapter.requests.length, 3);
      expect(
        adapter.requests.last.headers['If-None-Match'],
        '"$source-Laravel"',
      );
      expect(
        provider.raven23Logo,
        source == 'firebase' ? 'Firebase' : 'Laravel',
      );
      expect(firebase.fetches, source == 'firebase' ? 3 : 0);
    });
  }

  test(
    'first offline boot ignores legacy preferences and falls back to Firebase',
    () async {
      await sharedPrefsSingleton.setString(
        AppDependencies.RAVEN23_LOGO_URL,
        'Legacy',
      );
      firebase.payload = firebaseConfigSnapshot({
        'app_logo_url': 'Firebase',
        'flixquest_api_url_v2': 'https://scraper.firebase.test',
      });
      adapter.enqueueError();
      await controller.hydrate();
      expect(provider.raven23Logo, 'default');
      await controller.boot();
      expect(
        firebase.fetches,
        1,
        reason: 'without a Laravel answer the bundled URLs cannot stream',
      );
      expect(provider.raven23Logo, 'Firebase');
      expect(provider.raven23APIURL, 'https://scraper.firebase.test');
      expect(provider.displayWatchNowButton, isTrue);
      expect(provider.displayDownloadButton, isTrue);
      expect(provider.displayLiveTV, isTrue);

      // Laravel's first answer replaces the fallback.
      respond('laravel', stream: true);
      await controller.onResume();
      expect(provider.raven23Logo, 'Laravel');
      expect(firebase.fetches, 1);
    },
  );

  test(
    'a hanging Laravel never holds back the primary Firebase config',
    () async {
      controller.dispose();
      controller = ConfigSourceController(
        repository,
        BootstrapViewModel(repository, provider),
        store,
        firebase,
        selectorTimeout: const Duration(milliseconds: 50),
      );
      final release = Completer<void>();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) =>
              release.future.then((_) => handler.next(options)),
        ),
      );
      respond('laravel', logo: 'Late Laravel');
      await controller.hydrate();
      await controller.boot();
      expect(provider.raven23Logo, 'Firebase');
      expect(firebase.fetches, 1);

      // The late answer is kept and its override applies on the next refresh.
      release.complete();
      await pumpEventQueue();
      expect(
        (await repository.loadCached(requireSource: true)).configSource,
        'laravel',
      );
    },
  );

  for (final invalid in [null, 'unknown']) {
    test(
      'invalid selector $invalid retains the valid choice and validator',
      () async {
        respond('firebase');
        await controller.boot();
        respond(invalid, logo: 'Invalid candidate');
        await controller.onResume();
        expect(provider.raven23Logo, 'Firebase');
        expect(
          (await repository.loadCached(requireSource: true)).configSource,
          'firebase',
        );
        adapter.enqueueJson(null, statusCode: 304);
        await controller.onResume();
        expect(
          adapter.requests.last.headers['If-None-Match'],
          '"firebase-Laravel"',
        );
      },
    );
  }

  test(
    'missing selector and orphan 304 keep the primary Firebase source on first launch',
    () async {
      respond(null);
      await controller.boot();
      expect(provider.raven23Logo, 'Firebase');
      adapter.enqueueJson(null, statusCode: 304);
      adapter.enqueueError();
      await controller.onResume();
      expect(provider.raven23Logo, 'Firebase');
      expect(firebase.fetches, 2);
      expect(adapter.requests.length, 3);
      expect(
        adapter.requests.last.headers.containsKey('If-None-Match'),
        isFalse,
      );
    },
  );

  test(
    'late Firebase response cannot overwrite a newer Laravel choice or its cache',
    () async {
      final oldFetch = Completer<BootstrapConfig?>();
      firebase.pending = oldFetch.future;
      respond('firebase');
      final oldRefresh = controller.boot();
      await pumpEventQueue();
      expect(firebase.fetches, 1);
      respond('laravel', logo: 'New Laravel');
      await controller.onResume();
      expect(provider.raven23Logo, 'New Laravel');
      oldFetch.complete(firebase.payload);
      await oldRefresh;
      expect(provider.raven23Logo, 'New Laravel');
      expect(store.getJson('config.firebase.snapshot'), isNull);
    },
  );

  test(
    'Firebase realtime hints consult Laravel before applying Firebase changes',
    () async {
      respond('firebase');
      await controller.boot();
      firebase.payload = firebaseConfigSnapshot({
        'app_logo_url': 'Firebase update',
      });
      respond('laravel', logo: 'Operator chose Laravel');
      firebase.hints.add(null);
      await pumpEventQueue();
      expect(provider.raven23Logo, 'Operator chose Laravel');
      expect(adapter.requests.length, 2);
      expect(firebase.fetches, 1);
    },
  );

  test(
    'concurrent boot and resumes coalesce; a config hint schedules revalidation',
    () async {
      respond('laravel');
      await Future.wait([
        controller.boot(),
        controller.onResume(),
        controller.onResume(),
      ]);
      expect(adapter.requests.length, 1);
      respond('laravel');
      respond('firebase');
      await Future.wait([
        controller.onResume(),
        controller.onPushData({'refresh_config': '1'}),
      ]);
      expect(adapter.requests.length, 3);
      expect(provider.raven23Logo, 'Firebase');
      await controller.onPushData({'type': 'announcement'});
      expect(adapter.requests.length, 3);
    },
  );

  test(
    'disposal prevents late Firebase updates and all subsequent refreshes',
    () async {
      final pending = Completer<BootstrapConfig?>();
      firebase.pending = pending.future;
      respond('firebase');
      final refresh = controller.boot();
      await pumpEventQueue();
      controller.dispose();
      pending.complete(firebase.payload);
      await refresh;
      await controller.onResume();
      await controller.onPushData({'type': 'config_updated'});
      expect(provider.raven23Logo, 'default');
      expect(store.getJson('config.firebase.snapshot'), isNull);
      expect(adapter.requests.length, 1);
    },
  );

  test(
    'published Firebase flat values match the Laravel theme and settings contract',
    () {
      final data =
          (jsonDecode(
                    File(
                      'test/support/fixtures/bootstrap_config.json',
                    ).readAsStringSync(),
                  )
                  as Map<String, dynamic>)['data']
              as Map<String, dynamic>;
      final expected = BootstrapConfig.fromJson(data).copyWith(
        configSource: 'firebase',
        updates: const UpdateConfig(),
      );
      final flat = <String, dynamic>{
        for (final name in [
          'features',
          'branding',
          'network',
          'ads',
        ])
          ...Map<String, dynamic>.from(data[name] as Map),
        'banners': data['banners'],
        'occasional_theme': data['occasional_theme'],
      };
      final published = {
        for (final entry in flat.entries)
          entry.key: entry.value is Map || entry.value is List
              ? jsonEncode(entry.value)
              : entry.value.toString(),
      };
      final actual = firebaseConfigSnapshot(published);
      expect(
        actual.copyWith(runtimeSettings: const {}),
        expected.copyWith(runtimeSettings: const {}),
      );
    },
  );

  test(
    'Firebase ignores retired app update parameters; Laravel owns current updates',
    () {
      final config = firebaseConfigSnapshot({
        'forced_update': 'true',
        'latest_version': '99.0.0',
        'latest_build_number': '9900',
        'min_build_number': '9800',
        'app_download_url': 'https://legacy.example/raven23.apk',
        'app_download_url_arm64_v8a':
            'https://legacy.example/raven23-arm64.apk',
        'app_download_url_armeabi_v7a':
            'https://legacy.example/raven23-armeabi.apk',
        'app_download_url_x86_64':
            'https://legacy.example/raven23-x64.apk',
        'change_log': 'Obsolete Firebase update path',
      });

      expect(config.configSource, 'firebase');
      expect(config.updates, const UpdateConfig());
      for (final key in [
        'forced_update',
        'latest_version',
        'latest_build_number',
        'min_build_number',
        'app_download_url',
        'app_download_url_arm64_v8a',
        'app_download_url_armeabi_v7a',
        'app_download_url_x86_64',
        'change_log',
      ]) {
        expect(config.runtimeSettings, isNot(contains(key)), reason: key);
      }
    },
  );

  test(
    'Firebase retains enable_ott fallback and safe defaults for unpublished keys',
    () {
      final config = firebaseConfigSnapshot({
        'enable_ott': 'false',
        'cinemax_logo': 'Legacy logo',
      });
      expect(config.features.enableLiveTv, isFalse);
      expect(config.features.enableStream, isTrue);
      expect(config.branding.cinemaxLogo, 'Legacy logo');
      expect(config.ads.bannerAdNetwork, 'adsterra');
      expect(config.ads.unityGameIdAndroid, '5445375');
      expect(
        firebaseConfigSnapshot({
          'enable_live_tv': 'true',
          'enable_ott': 'false',
        }).features.enableLiveTv,
        isTrue,
      );
    },
  );

  test(
    'switching snapshots replaces network and phone/TV banners while preserving user theme preferences',
    () async {
      final theme = {
        'enabled': true,
        'allow_user_selection': true,
        'effects_enabled': true,
        'active_theme_id': 'halloween',
        'themes': [
          {
            'id': 'halloween',
            'enabled': true,
            'priority': 100,
            'effect': {'enabled': true},
          },
          {
            'id': 'christmas',
            'enabled': true,
            'priority': 1,
            'effect': {'enabled': true},
          },
        ],
      };
      firebase.payload = firebaseConfigSnapshot({
        'occasional_theme': jsonEncode(theme),
        'tmdb_api_key': 'Firebase key',
        'tmdb_proxy': 'https://firebase-proxy.test',
        'flixquest_api_instances':
            '{"instances":["https://firebase-scraper.test"]}',
        'banners':
            '{"banners":[{"hosted":{"enabled":false,"placements":["home","home_tv"]}}]}',
        'hosted_banner_mode': 'off',
      });
      respond('firebase');
      await controller.boot();
      provider.selectOccasionalTheme('christmas');
      provider.occasionalEffectsEnabled = false;
      expect(provider.activeOccasionalTheme?.id, 'christmas');
      expect(TMDB_API_KEY, 'Firebase key');
      expect(provider.tmdbProxy, 'https://firebase-proxy.test');
      expect(provider.raven23APIInstances, ['https://firebase-scraper.test']);
      adapter.enqueueJson({
        'success': true,
        'data': {'config_source': 'laravel', 'occasional_theme': theme},
      });
      await controller.onResume();
      expect(TMDB_API_KEY, 'test');
      expect(provider.tmdbProxy, '');
      expect(provider.raven23APIInstances, isEmpty);
      expect(provider.selectedOccasionalThemeId, 'christmas');
      expect(provider.activeOccasionalTheme?.id, 'christmas');
      expect(provider.shouldShowOccasionalEffects, isFalse);
      expect(provider.bannerConfigFor('hosted').enabled, isTrue);
      respond('firebase');
      await controller.onResume();
      expect(provider.bannerConfigFor('hosted').enabled, isFalse);
      expect(provider.bannerConfigFor('hosted').placements, [
        'home',
        'home_tv',
      ]);
      expect(provider.activeOccasionalTheme?.id, 'christmas');
      expect(provider.shouldShowOccasionalEffects, isFalse);
    },
  );

  test(
    'unavailable Firebase settings retain its matching cache instead of applying Laravel fields',
    () async {
      respond('firebase');
      await controller.boot();
      firebase.payload = null;
      respond('firebase', logo: 'Wrong provider');
      await controller.onResume();
      expect(provider.raven23Logo, 'Firebase');
      expect(provider.displayWatchNowButton, isTrue);
    },
  );

  test(
    'a successful empty Firebase template applies bundled defaults',
    () async {
      final sdk = FakeRemoteConfigSdk();
      final source = SdkFirebaseConfigSource(remote: sdk);
      expect(
        await source.refresh(),
        const BootstrapConfig(configSource: 'firebase'),
      );
    },
  );

  test(
    'offline Firebase uses activated SDK values and ignores SDK defaults',
    () async {
      final sdk = FakeRemoteConfigSdk()..offline = true;
      final source = SdkFirebaseConfigSource(remote: sdk);
      expect(await source.refresh(), isNull);
      sdk.values['enable_live_tv'] = RemoteConfigValue(
        Uint8List.fromList(utf8.encode('true')),
        ValueSource.valueDefault,
      );
      sdk.values['enable_ott'] = RemoteConfigValue(
        Uint8List.fromList(utf8.encode('false')),
        ValueSource.valueRemote,
      );
      final config = await source.refresh();
      expect(config?.features.enableLiveTv, isFalse);
      expect(config?.features.enableStream, isTrue);
      sdk.values['occasional_theme'] = RemoteConfigValue(
        Uint8List.fromList(utf8.encode('malformed')),
        ValueSource.valueRemote,
      );
      expect(await source.refresh(), isNull);
    },
  );
  test(
    'an unavailable theme choice survives source changes and a cold restart',
    () async {
      firebase.payload = firebaseConfigSnapshot({
        'occasional_theme': jsonEncode({
          'enabled': true,
          'allow_user_selection': true,
          'themes': [
            {
              'id': 'remote_special_theme',
              'enabled': true,
              'primary_color': '#445566',
              'secondary_color': '#778899',
              'tertiary_color': '#AABBCC',
            },
          ],
        }),
      });
      respond('firebase');
      await controller.boot();
      provider.selectOccasionalTheme('remote_special_theme');
      provider.occasionalEffectsEnabled = false;
      respond('laravel');
      await controller.onResume();
      expect(provider.selectedOccasionalThemeId, 'remote_special_theme');
      // A local seasonal fallback (for example Christmas on 29 December) is
      // allowed to resolve, but the unavailable remote theme itself must not.
      expect(
        provider.activeOccasionalTheme?.id,
        isNot('remote_special_theme'),
      );
      expect(
        sharedPrefsSingleton.getString(
          AppDependencies.OCCASIONAL_THEME_SELECTION,
        ),
        'remote_special_theme',
      );
      controller.dispose();
      provider.dispose();
      provider = AppDependencyProvider();
      await provider.getOccasionalTheme(preserveSelection: true);
      repository = ConfigRepository(dio, KvStore(sharedPrefsSingleton));
      controller = createController();
      await controller.hydrate();
      respond('firebase');
      await controller.onResume();
      expect(provider.activeOccasionalTheme?.id, 'remote_special_theme');
      expect(provider.occasionalEffectsEnabled, isFalse);
    },
  );
}
