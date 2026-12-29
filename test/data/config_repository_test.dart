import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:raven23/constants/app_constants.dart';
import 'package:raven23/core/storage/kv_store.dart';
import 'package:raven23/data/repositories/config_repository.dart';
import 'package:raven23/preferences/app_dependency_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/fake_dio.dart';

Map<String, dynamic> fixture() => jsonDecode(
        File('test/support/fixtures/bootstrap_config.json').readAsStringSync())
    as Map<String, dynamic>;
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDioAdapter adapter;
  late Dio dio;
  late KvStore store;
  setUp(() async {
    dotenv.testLoad(
        fileInput:
            'TMDB_API_KEY=test\nMIXPANEL_API_KEY=test\nRAVEN23_API_URL=https://fallback.test');
    SharedPreferences.setMockInitialValues({});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    store = KvStore(sharedPrefsSingleton);
    adapter = FakeDioAdapter();
    dio = Dio(BaseOptions(baseUrl: 'https://backend.test/api/v1/'))
      ..httpClientAdapter = adapter;
  });
  tearDown(() => dio.close());
  test(
      'bootstrap is public and persists config and legacy values for a cold restart',
      () async {
    adapter.enqueueJson(fixture(), headers: {
      'etag': ['"contract-v1"']
    });
    final config = await ConfigRepository(dio, store).refresh();
    expect(config.updates.latestVersion, '4.2.0');
    expect(adapter.requests.single.uri.path, '/api/v1/config/bootstrap');
    expect(adapter.requests.single.extra['authRequired'], isFalse);
    expect(store.getString('config.bootstrap.etag'), '"contract-v1"');
    expect(sharedPrefsSingleton.getString(AppDependencies.LATEST_APP_VERSION),
        '4.2.0');
    expect(
        sharedPrefsSingleton
            .getStringList(AppDependencies.RAVEN23_API_INSTANCES),
        ['https://scraper-1.flixquest.app']);
    expect(
        jsonDecode(sharedPrefsSingleton
            .getString(AppDependencies.OCCASIONAL_THEME)!)['active_theme_id'],
        'custom_campaign');
    expect(
        (await ConfigRepository(dio, KvStore(sharedPrefsSingleton))
                .loadCached())
            .updates
            .latestBuildNumber,
        5);
  });
  test(
      '304 after a cold restart retains the persisted payload and validates its age',
      () async {
    var now = DateTime.utc(2026, 10, 3);
    adapter.enqueueJson(fixture(), headers: {
      'etag': ['"v1"']
    });
    await ConfigRepository(dio, store, now: () => now).refresh();
    now = now.add(const Duration(hours: 2));
    adapter.enqueueJson(null, statusCode: 304, headers: {
      'etag': ['"v1"']
    });
    final restarted =
        ConfigRepository(dio, KvStore(sharedPrefsSingleton), now: () => now);
    final config = await restarted.refresh();
    expect(adapter.requests.last.headers['If-None-Match'], '"v1"');
    expect(config.occasionalTheme.themes.single.effect.enabled, isTrue);
    expect(restarted.lastValidatedAt, now);
  });
  test('offline restart retains cached feature choices and themes', () async {
    final body = fixture();
    (body['data']['features'] as Map)['enable_download'] = false;
    adapter.enqueueJson(body, headers: {
      'etag': ['"v1"']
    });
    await ConfigRepository(dio, store).refresh();
    final originalTime = ConfigRepository(dio, store).lastValidatedAt;
    adapter.enqueueError();
    final restarted = ConfigRepository(dio, KvStore(sharedPrefsSingleton));
    final config = await restarted.refresh();
    expect(config.features.enableDownload, isFalse);
    expect(config.occasionalTheme.activeThemeId, 'custom_campaign');
    expect(restarted.lastValidatedAt, originalTime);
  });
  test('sparse release bootstrap preserves legacy configuration', () async {
    await sharedPrefsSingleton.setString(
        AppDependencies.RAVEN23_LOGO_URL, 'https://legacy.test/logo.png');
    await sharedPrefsSingleton.setStringList(
        AppDependencies.RAVEN23_API_INSTANCES, ['https://legacy-scraper.test']);
    final legacy = AppDependencies();
    await legacy.setRaven23APIUrl('https://legacy-scraper.test/api');
    await legacy.setTmdbProxy('https://legacy-proxy.test');

    adapter.enqueueJson({
      'success': true,
      'data': {
        'config_source': 'laravel',
        'updates': {
          'forced_update': false,
          'latest_version': '5.0.0',
          'latest_build_number': 500,
          'min_build_number': 400,
          'app_download_url': 'https://downloads.example.test/raven23.apk',
          'change_log': 'Security update',
          'update_deadline_at': '2026-12-29T12:00:00+00:00',
        },
        'runtime_settings': {
          'maintenance_mode': true,
          'maintenance_message': 'Scheduled maintenance',
        },
      },
    }, headers: {'etag': ['"sparse-v1"']});

    final config = await ConfigRepository(dio, store).refresh();
    expect(config.updates.latestBuildNumber, 500);
    expect(config.branding.appLogoUrl, 'https://legacy.test/logo.png');
    expect(config.network.raven23ApiInstances, ['https://legacy-scraper.test']);
    expect(config.network.raven23ApiUrlV2, 'https://legacy-scraper.test/api');
    expect(config.network.tmdbProxy, 'https://legacy-proxy.test');
    expect(config.runtimeSettings['maintenance_mode'], isTrue);
    expect(config.runtimeSettings['maintenance_message'], 'Scheduled maintenance');
  });

  test('offline empty cache enables playback downloads and live TV', () async {
    adapter.enqueueError();
    final config = await ConfigRepository(dio, store).refresh();
    expect(config.features.enableStream, isTrue);
    expect(config.features.enableDownload, isTrue);
    expect(config.features.enableLiveTv, isTrue);
    expect(config.updates.forcedUpdate, isFalse);
    expect(config.network.raven23ApiUrlV2, 'https://fallback.test');
  });
  test('first offline cutover restores legacy logo network updates and catalog',
      () async {
    await sharedPrefsSingleton.setString(
        AppDependencies.RAVEN23_LOGO_URL, 'https://legacy.test/logo.png');
    await sharedPrefsSingleton.setString(AppDependencies.OCCASIONAL_THEME,
        '{"enabled":true,"themes":[{"id":"xmas","enabled":true}]}');
    await sharedPrefsSingleton.setInt(AppDependencies.LATEST_BUILD_NUMBER, 17);
    final config = await ConfigRepository(dio, store).loadCached();
    expect(config.branding.appLogoUrl, 'https://legacy.test/logo.png');
    expect(config.occasionalTheme.themes.single.id, 'xmas');
    expect(config.updates.latestBuildNumber, 17);
  });
  for (final invalid in [
    {'success': false, 'data': {}},
    {'success': true, 'data': 'invalid'},
  ]) {
    test('invalid bootstrap preserves the last valid payload: $invalid',
        () async {
      adapter.enqueueJson(fixture(), headers: {
        'etag': ['"good"']
      });
      await ConfigRepository(dio, store).refresh();
      adapter.enqueueJson(invalid, headers: {
        'etag': ['"bad"']
      });
      final config = await ConfigRepository(dio, store).refresh();
      expect(config.updates.latestBuildNumber, 5);
      expect(config.occasionalTheme.themes.single.id, 'custom_campaign');
      expect(store.getString('config.bootstrap.etag'), '"good"');
    });
  }
  test('a corrupt snapshot never replays an orphaned ETag', () async {
    await store.setString('config.bootstrap.snapshot', 'not-json');
    await store.setString('config.bootstrap.etag', '"orphan"');
    adapter.enqueueJson(fixture());
    final config = await ConfigRepository(dio, store).refresh();
    expect(
        adapter.requests.single.headers.containsKey('If-None-Match'), isFalse);
    expect(config.updates.latestBuildNumber, 5);
    expect(store.getString('config.bootstrap.etag'), isNull);
  });
  test('a 304 without a payload retries unconditionally', () async {
    adapter.enqueueJson(null, statusCode: 304);
    adapter.enqueueJson(fixture());
    final config = await ConfigRepository(dio, store).refresh();
    expect(config.updates.latestBuildNumber, 5);
    expect(adapter.requests.last.headers.containsKey('If-None-Match'), isFalse);
  });
  test('operator config changes replace settings and the validator together',
      () async {
    adapter.enqueueJson(fixture(), headers: {
      'etag': ['"v1"']
    });
    await ConfigRepository(dio, store).refresh();
    final updated = fixture();
    (updated['data']['features'] as Map)['enable_stream'] = false;
    adapter.enqueueJson(updated, headers: {
      'etag': ['"v2"']
    });
    final config = await ConfigRepository(dio, store).refresh();
    expect(config.features.enableStream, isFalse);
    expect(store.getString('config.bootstrap.etag'), '"v2"');
    expect(
        (await ConfigRepository(dio, store).loadCached()).features.enableStream,
        isFalse);
  });

  test(
      'invalid seasonal update preserves the catalog while applying feature changes',
      () async {
    adapter.enqueueJson(fixture(), headers: {
      'etag': ['"v1"']
    });
    await ConfigRepository(dio, store).refresh();
    final next = fixture();
    next['data']['features']['enable_stream'] = false;
    next['data']['occasional_theme'] = {
      'enabled': true,
      'themes': [
        {'id': 'bad', 'enabled': true}
      ]
    };
    adapter.enqueueJson(next, headers: {
      'etag': ['"v2"']
    });
    final config = await ConfigRepository(dio, store).refresh();
    expect(config.features.enableStream, isFalse);
    expect(config.occasionalTheme.themes.single.id, 'custom_campaign');
    expect(store.getString('config.bootstrap.etag'), '"v2"');
    expect(
        (await ConfigRepository(dio, store).loadCached()).features.enableStream,
        isFalse);
  });
  test(
    'published Laravel app config contract survives a cold 200, restart 304 and offline read',
    () async {
      const publicSnapshot = <String, dynamic>{
        'config_source': 'laravel',
        'features': {
          'enable_stream': false,
          'enable_download': true,
          'enable_live_tv': true,
          'enable_ott': true,
        },
        'branding': {
          'app_logo_url': 'https://assets.example.test/raven23.png',
          'cinemax_logo': 'default',
        },
        'updates': {
          'forced_update': false,
          'latest_version': '5.1.0',
          'latest_build_number': 510,
          'min_build_number': 490,
          'app_download_url': 'https://downloads.example.test/raven23.apk',
          'change_log': 'Config contract verification',
        },
        'network': {
          'flixquest_api_instances': ['https://api.example.test'],
          'flixquest_api_url_v2': 'https://api.example.test/v2',
          'tmdb_proxy': 'https://proxy.example.test/tmdb',
          // Private/server credentials and the backend's internal URL are
          // intentionally absent from the public bootstrap contract.
        },
        'ads': {
          'banner_ad_network': 'adsterra',
          'hosted_banner_mode': 'priority',
          'unity_game_id_android': '5445375',
          'unity_banner_placement_id': 'Banner_Android',
          'unity_test_mode': false,
        },
        'banners': [
          {
            'key': 'home_promo',
            'enabled': true,
            'placements': ['home_all_hero', 'home_tv_hero'],
            'shape': 'wide',
            'width': 320.0,
            'height': 100.0,
            'aspectRatio': 3.2,
          },
        ],
        'occasional_theme': {
          'schema_version': 2,
          'enabled': true,
          'allow_user_selection': true,
          'effects_enabled': true,
          'allow_user_effects_toggle': false,
          'default_theme_id': 'winter_promo',
          'active_theme_id': 'winter_promo',
          'themes': [
            {
              'id': 'winter_promo',
              'display_name': 'Winter Promo',
              'description': 'Published seasonal configuration',
              'enabled': true,
              'user_selectable': true,
              'priority': 25,
              'primary_color': '#336699',
              'secondary_color': '#224466',
              'tertiary_color': '#AACCEE',
              'logo_url': 'https://assets.example.test/winter.png',
              'auto_activate': true,
              'effect': {
                'enabled': true,
                'type': 'snow',
                'density': 28,
                'speed': 1.2,
                'opacity': 0.65,
                'colors': ['#FFFFFF', '#AACCEE'],
              },
            },
          ],
        },
        'runtime_settings': {
          'maintenance_mode': false,
          'maintenance_message': '',
        },
      };

      adapter.enqueueJson(
        {'success': true, 'data': publicSnapshot},
        headers: {
          'etag': ['"published-config-v1"'],
        },
      );
      final firstRepository = ConfigRepository(dio, store);
      final first = await firstRepository.refresh(
        requireSource: true,
        preferredSource: 'laravel',
      );

      expect(first.configSource, 'laravel');
      expect(first.features.enableStream, isFalse);
      expect(first.features.enableDownload, isTrue);
      expect(first.branding.appLogoUrl, 'https://assets.example.test/raven23.png');
      expect(first.updates.latestBuildNumber, 510);
      expect(first.network.raven23ApiInstances, ['https://api.example.test']);
      expect(first.network.raven23ApiUrlV2, 'https://api.example.test/v2');
      expect(first.network.tmdbProxy, 'https://proxy.example.test/tmdb');
      expect(first.network.tmdbApiKey, isEmpty);
      expect(first.ads.bannerAdNetwork, 'adsterra');
      expect(first.ads.hostedBannerMode, 'priority');
      expect(first.banners.single.toDomain().appliesTo('home_all_hero'), isTrue);
      expect(first.occasionalTheme.activeThemeId, 'winter_promo');
      expect(first.occasionalTheme.themes.single.effect.type, 'snow');
      expect(first.runtimeSettings['maintenance_mode'], isFalse);

      final persisted = store.getString('config.bootstrap.snapshot')!;
      expect(persisted, isNot(contains('tmdb_api_key')));
      expect(persisted, isNot(contains('laravel_api_url')));
      expect(store.getString('config.bootstrap.etag'), '"published-config-v1"');

      // Recreate the repository to model a cold process restart. A 304 must
      // reuse the complete previously validated snapshot, not default fields.
      adapter.enqueueJson(
        null,
        statusCode: 304,
        headers: {
          'etag': ['"published-config-v1"'],
        },
      );
      final restarted = ConfigRepository(
        dio,
        KvStore(sharedPrefsSingleton),
      );
      final revalidated = await restarted.refresh(
        requireSource: true,
        preferredSource: 'laravel',
      );
      expect(adapter.requests.last.headers['If-None-Match'], '"published-config-v1"');
      expect(revalidated.features.enableStream, isFalse);
      expect(revalidated.banners.single.key, 'home_promo');
      expect(revalidated.occasionalTheme.themes.single.effect.colors, [
        '#FFFFFF',
        '#AACCEE',
      ]);

      // A later offline refresh keeps the exact last-known-good configuration.
      adapter.enqueueError();
      final offline = await restarted.refresh(
        requireSource: true,
        preferredSource: 'laravel',
      );
      expect(offline.configSource, 'laravel');
      expect(offline.features.enableStream, isFalse);
      expect(offline.network.tmdbApiKey, isEmpty);
      expect(offline.occasionalTheme.activeThemeId, 'winter_promo');
      expect(restarted.lastValidatedAt, isNotNull);
    },
  );

}
