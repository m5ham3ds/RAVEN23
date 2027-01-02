import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/core/cache/http_cache.dart';
import 'package:raven23/core/config/app_environment.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/core/network/dio_factory.dart';
import 'package:raven23/core/network/interceptors/auth_interceptor.dart';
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
import 'package:raven23/services/support_ticket_service.dart';
import '../support/fakes.dart';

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
  Future<String> authenticate() async {
    throw UnsupportedError(
      'Google sign-in is not part of this Laravel HTTP integration test.',
    );
  }

  @override
  Future<void> signOut() async {}
}

void main() {
  test(
    'real Flutter HTTP client completes Laravel auth, support tickets, devices and Recently Watched v2 ACK',
    () async {
      const configuredUrl = String.fromEnvironment('LARAVEL_API_URL');
      expect(
        configuredUrl,
        isNotEmpty,
        reason: 'The CI workflow must provide its local Laravel HTTP URL.',
      );

      final preferences = FakeKvStore();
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

      // Exercise the real application support-ticket service over HTTP. The
      // integration workflow uses only its per-run disposable PostgreSQL DB.
      final supportTickets = SupportTicketService(LaravelApi(dio));
      final createdTicket = await supportTickets.create(
        category: 'other',
        subject: 'CI support ticket contract',
        message: 'Verify ticket creation through the production Flutter API client.',
      );
      final supportTicketId = createdTicket['id']?.toString() ?? '';
      expect(supportTicketId, isNotEmpty);
      expect(createdTicket['status'], 'open');
      expect(createdTicket['can_reply'], isTrue);
      final initialMessages = createdTicket['messages'] as List<dynamic>;
      expect(initialMessages, hasLength(1));
      expect((initialMessages.single as Map)['body'],
          'Verify ticket creation through the production Flutter API client.');

      final listedTickets = await supportTickets.list(page: 1, perPage: 10);
      final listedItems = listedTickets['items'] as List<dynamic>;
      expect(
        listedItems.whereType<Map>().any((ticket) => ticket['id'] == supportTicketId),
        isTrue,
      );

      final ticketDetail = await supportTickets.detail(supportTicketId);
      expect(ticketDetail['id'], supportTicketId);
      expect(ticketDetail['can_reply'], isTrue);
      expect(ticketDetail['messages'], hasLength(1));

      const userReply = 'The account owner can reply through the support screen.';
      final repliedTicket = await supportTickets.reply(
        ticketId: supportTicketId,
        message: userReply,
      );
      final repliedMessages = repliedTicket['messages'] as List<dynamic>;
      expect(
        repliedMessages.whereType<Map>().any((message) => message['body'] == userReply),
        isTrue,
      );
      expect(repliedTicket['can_reply'], isTrue);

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

      // A second installation receives its own Sanctum token. The primary
      // session must be able to revoke only that secondary device.
      const secondaryDeviceId = '9a2d5c7e-3b41-4d6f-8a20-6c5e4f3b2a10';
      final secondaryRepository = AuthRepository(
        LaravelApi(dio),
        deviceFields: () async => const <String, Object>{
          'device_id': secondaryDeviceId,
          'device_name': 'RAVEN23 Secondary E2E',
          'platform': 'android',
        },
      );
      final secondaryLogin = await secondaryRepository.signIn(
        LoginRequest(email: email, password: password),
      );
      final secondary = secondaryLogin.when(
        ok: (value) => value,
        err: (failure) => fail('Secondary device login failed: $failure'),
      );
      expect(secondary.user.id, registered.user.id);

      final sessions = await DeviceRepository(dio).listSignedInDevices(
        owner: owner,
      );
      final listedSessions = sessions.when(
        ok: (value) => value,
        err: (failure) => fail('Multi-device list failed: $failure'),
      );
      final secondaryDevices = listedSessions
          .where((device) =>
              device.name == 'RAVEN23 Secondary E2E' && !device.current)
          .toList();
      expect(secondaryDevices, hasLength(1));
      final secondaryDevice = secondaryDevices.single;

      final revokedSecondary = await DeviceRepository(dio).revokeSession(
        secondaryDevice.id,
        owner: owner,
      );
      expect(revokedSecondary, isA<Ok<void>>());

      final rawTokenClient = Dio(
        BaseOptions(baseUrl: environment.laravelApiUrl),
      );
      addTearDown(() => rawTokenClient.close(force: true));
      final revokedSecondaryProfile = await rawTokenClient.get<Object?>(
        'user/profile',
        options: Options(
          headers: <String, String>{
            'Authorization': 'Bearer ${secondary.token}',
            'Accept': 'application/json',
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      expect(revokedSecondaryProfile.statusCode, 401);

      // Revoking another device must not revoke the primary account session.
      final primaryStillAuthenticated = await repository.profile();
      final stillCurrentUser = primaryStillAuthenticated.when(
        ok: (value) => value,
        err: (failure) => fail('Primary session was unexpectedly revoked: $failure'),
      );
      expect(stillCurrentUser.id, registered.user.id);

      // Revoke-all removes every token. Confirm the previously active primary
      // token is rejected by Laravel, then clear the local app session.
      final primaryToken = tokenStore.value!;
      final revokedAll = await DeviceRepository(dio).revokeAllSessions(
        owner: owner,
      );
      expect(revokedAll, isA<Ok<void>>());
      final revokedPrimaryProfile = await rawTokenClient.get<Object?>(
        'user/profile',
        options: Options(
          headers: <String, String>{
            'Authorization': 'Bearer $primaryToken',
            'Accept': 'application/json',
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      expect(revokedPrimaryProfile.statusCode, 401);

      await session.signOut();
      expect(tokenStore.value, isNull);
      final signedOutProfile = await repository.profile();
      expect(signedOutProfile, isA<Err<AppUser>>());
      
      // A second real Laravel account must see an empty list and must not be
      // able to resolve the first account's ticket ID.
      final secondSuffix = DateTime.now().microsecondsSinceEpoch.toString();
      final secondSignUp = await session.signUp(
        RegisterRequest(
          name: 'RAVEN23 Second CI Account',
          email: 'raven23-ci-owner-$secondSuffix@example.test',
          username: 'raven_ci_owner_$secondSuffix',
          password: password,
        ),
      );
      secondSignUp.when(
        ok: (value) => value,
        err: (failure) => fail('Second Laravel account registration failed: $failure'),
      );
      final secondAccountTickets = SupportTicketService(LaravelApi(dio));
      final secondAccountList = await secondAccountTickets.list();
      expect(secondAccountList['items'], isEmpty);
      try {
        await secondAccountTickets.detail(supportTicketId);
        fail('A different account must not read another user support ticket.');
      } on DioException catch (error) {
        expect(error.response?.statusCode, 404);
      }

    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'real Flutter HTTP client upgrades the guest account and revokes its old token',
    () async {
      const configuredUrl = String.fromEnvironment('LARAVEL_API_URL');
      expect(configuredUrl, isNotEmpty);

      final preferences = FakeKvStore();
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
      final deviceId = 'dfd9f4db-1d3e-4f7a-a0e0-7c9f6b8d6a42';
      final repository = AuthRepository(
        LaravelApi(dio),
        deviceFields: () async => <String, Object>{
          'device_id': deviceId,
          'device_name': 'RAVEN23 Guest Upgrade CI',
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
      final staleTokenClient = Dio(
        BaseOptions(baseUrl: environment.laravelApiUrl),
      );

      addTearDown(() async {
        session.dispose();
        dio.close(force: true);
        staleTokenClient.close(force: true);
        await cache.close();
      });

      await session.enterGuest();
      await session.ensureGuestAccount();
      final guestToken = tokenStore.value;
      expect(guestToken, isNotEmpty);
      final guestIdentity = session.accountId.value;
      expect(guestIdentity, startsWith('guest:'));
      final guestId = int.parse(guestIdentity!.substring('guest:'.length));

      final suffix = DateTime.now().microsecondsSinceEpoch.toString();
      final username = 'gci_${suffix.substring(suffix.length - 12)}';
      final upgradedResult = await session.signUp(
        RegisterRequest(
          name: 'RAVEN23 Guest Upgrade CI',
          email: 'raven23-guest-ci-$suffix@example.test',
          username: username,
          password: 'Raven23-Guest-CI-Password-42!',
        ),
      );
      final upgraded = upgradedResult.when(
        ok: (value) => value,
        err: (failure) => fail('Laravel guest upgrade failed: $failure'),
      );

      // Upgrading the guest must preserve its user ID but rotate its token.
      expect(upgraded.user.id, guestId);
      expect(session.ownerId.value, 'user:$guestId');
      expect(session.accountId.value, 'user:$guestId');
      expect(tokenStore.value, isNotEmpty);
      expect(tokenStore.value, isNot(guestToken));

      final profile = await repository.profile();
      final currentUser = profile.when(
        ok: (value) => value,
        err: (failure) => fail('Upgraded account profile failed: $failure'),
      );
      expect(currentUser.id, guestId);
      expect(currentUser.username, username);

      final staleGuestResponse = await staleTokenClient.get<Object?>(
        'user/profile',
        options: Options(
          headers: <String, String>{
            'Authorization': 'Bearer $guestToken',
            'Accept': 'application/json',
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      expect(staleGuestResponse.statusCode, 401);

      await session.signOut();
      expect(tokenStore.value, isNull);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

}
