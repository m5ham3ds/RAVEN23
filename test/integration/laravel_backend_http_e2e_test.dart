import 'dart:io';

import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/core/cache/http_cache.dart';
import 'package:raven23/core/config/app_environment.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/core/network/dio_factory.dart';
import 'package:raven23/core/network/interceptors/auth_interceptor.dart';
import 'package:raven23/core/storage/kv_store.dart';
import 'package:raven23/core/storage/secure_token_store.dart';
import 'package:raven23/core/time/server_clock.dart';
import 'package:raven23/data/models/app_user.dart';
import 'package:raven23/data/models/auth_requests.dart';
import 'package:raven23/data/repositories/auth_repository.dart';
import 'package:raven23/data/repositories/device_repository.dart';
import 'package:raven23/data/repositories/recently_watched_repository.dart';
import 'package:raven23/data/sources/google_identity_client.dart';
import 'package:raven23/data/sources/laravel_api.dart';
import 'package:raven23/presentation/session/session_view_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryTokenStore extends SecureTokenStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String token) async => value = token;

  @override
  Future<void> clear() async => value = null;
}

class _NoopGoogleIdentity implements GoogleIdentityClient {
  @override
  Future<String?> authenticate() async => null;

  @override
  Future<void> signOut() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real Flutter HTTP client completes Laravel register, login, profile, device and Recently Watched v2 ACK',
    () async {
      await HttpOverrides.runZoned(() async {
        const configuredUrl = String.fromEnvironment('LARAVEL_API_URL');
      expect(
        configuredUrl,
        isNotEmpty,
        reason: 'The CI workflow must provide its local Laravel HTTP URL.',
      );

      SharedPreferences.setMockInitialValues({});
      final preferences = KvStore(await SharedPreferences.getInstance());
      final environment = AppEnvironment.resolve(
        defineUrl: configuredUrl,
        isDebug: false,
      );
      final cache = HttpCache(MemCacheStore());
      final dio = createLaravelDio(
        environment,
        httpCache: cache,
        debugLogging: false,
      );
      final tokenStore = _MemoryTokenStore();
      final deviceId = '7f3c3b1d-84df-4bf6-82c4-9f60e5c3d101';
      final repository = AuthRepository(
        LaravelApi(dio),
        deviceFields: () async => <String, Object>{
          'device_id': deviceId,
          'device_name': 'RAVEN23 GitHub Actions',
          'platform': 'android',
        },
      );
      final session = SessionViewModel(
        repository: repository,
        tokens: tokenStore,
        preferences: preferences,
        cache: cache,
        google: _NoopGoogleIdentity(),
      );
      dio.interceptors.insert(
        0,
        AuthInterceptor(
          session,
          environment.laravelApiUrl,
          apiUrlProvider: () => dio.options.baseUrl,
        ),
      );

      addTearDown(() async {
        session.dispose();
        dio.close(force: true);
        await cache.close();
      });

      final suffix = DateTime.now().microsecondsSinceEpoch.toString();
      final email = 'raven23-ci-$suffix@example.test';
      const password = 'Raven23-CI-Only-Password-42!';
      final registration = await session.signUp(
        RegisterRequest(
          name: 'RAVEN23 CI',
          email: email,
          username: 'raven_ci_$suffix',
          password: password,
        ),
      );
      final registered = registration.when(
        ok: (value) => value,
        err: (failure) => fail('Laravel registration failed: $failure'),
      );
      expect(registered.user.email, email);
      expect(session.ownerId.value, 'user:${registered.user.id}');
      expect(tokenStore.value, isNotEmpty);

      // Re-authenticate the same install. Laravel must replace the prior
      // device token rather than creating duplicate active sessions.
      await session.signOut();
      expect(tokenStore.value, isNull);
      final login = await session.signIn(
        LoginRequest(email: email, password: password),
      );
      final authenticated = login.when(
        ok: (value) => value,
        err: (failure) => fail('Laravel login failed: $failure'),
      );
      expect(authenticated.user.id, registered.user.id);
      expect(session.ownerId.value, 'user:${registered.user.id}');

      final profile = await repository.profile();
      final currentUser = profile.when(
        ok: (value) => value,
        err: (failure) => fail('Authenticated profile request failed: $failure'),
      );
      expect(currentUser.id, registered.user.id);

      final devices = await DeviceRepository(dio).listSignedInDevices(
        owner: 'user:${registered.user.id}',
      );
      final currentDevices = devices.when(
        ok: (value) => value,
        err: (failure) => fail('Device-session request failed: $failure'),
      );
      expect(currentDevices, hasLength(1));
      expect(currentDevices.single.name, 'RAVEN23 GitHub Actions');
      expect(currentDevices.single.platform, 'android');
      expect(currentDevices.single.current, isTrue);

      // Exercise the production RecentlyWatchedRepository over real HTTP,
      // including the first full v2 snapshot and its separate ACK request.
      final clock = ServerClock(preferences);
      final recent = RecentlyWatchedRepository(dio, preferences, clock);
      final owner = 'user:${registered.user.id}';
      final snapshot = await recent.sync(owner);
      expect(snapshot.full, isTrue);
      expect(snapshot.data['sync_contract_version'], 2);
      expect(snapshot.data['snapshot_id'], isNotEmpty);
      await snapshot.saveCursor();

      final cursor = preferences.getJson('sync.$owner.recent.cursor');
      expect(cursor, isA<Map<String, dynamic>>());
      expect((cursor as Map<String, dynamic>)['revision'],
          snapshot.data['snapshot_revision']);

      await session.signOut();
      expect(tokenStore.value, isNull);
      final signedOutProfile = await repository.profile();
      expect(signedOutProfile, isA<Err<AppUser>>());
      }, createHttpClient: (_) => HttpClient());
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
