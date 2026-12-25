import 'dart:async';
import 'package:dio/dio.dart';
import 'package:raven23/core/error/failure.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/data/models/auth_requests.dart';
import 'package:raven23/data/sources/google_identity_client.dart';
import 'package:raven23/presentation/session/session_state.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/session_harness.dart';

const login = LoginRequest(email: 'beamlak@example.com', password: 'password');

class DelayedTokens extends MemoryTokens {
  Completer<String?>? pendingRead;
  Completer<void>? pendingWrite;
  @override
  Future<String?> read() => pendingRead?.future ?? super.read();
  @override
  Future<void> write(String token) async {
    await pendingWrite?.future;
    await super.write(token);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SessionHarness h;
  setUp(() async {
    h = await SessionHarness.create();
  });
  tearDown(() async {
    await h.dispose();
  });
  Future<void> signIn(
      {String token = '7|sanitized-test-token', int id = 7}) async {
    h.adapter.enqueueJson(authFixture(token: token, id: id));
    expect(await h.session.signIn(login), isA<Ok>());
  }

  test('restore without a token presents the landing gate without HTTP',
      () async {
    await h.session.restore();
    expect(h.session.state, const SessionState.guest());
    expect(h.session.gateIdentity.value, null);
    expect(h.adapter.requests, isEmpty);
  });
  test('login securely persists token and publishes Laravel owner', () async {
    await signIn();
    expect(h.tokens.value, '7|sanitized-test-token');
    expect(h.preferences.getString('session.owner'), 'user:7');
    expect(h.session.ownerId.value, 'user:7');
    expect(h.preferences.getString('sanctum_token'), null);
  });
  test('interactive login signals cloud sync only after the account is ready', () async {
    await h.dispose();
    final owners = <String>[];
    h = await SessionHarness.create(onAuthenticatedOwnerReady: owners.add);

    await signIn();

    expect(owners, ['user:7']);
    expect(h.session.ownerId.value, 'user:7');
  });
  test('boot validates the stored token with profile and attaches Bearer',
      () async {
    h.tokens.value = 'stored-token';
    h.adapter.enqueueJson(authFixture());
    await h.session.restore();
    expect(h.session.user?.id, 7);
    expect(h.adapter.requests.single.uri.path, '/api/v1/user/profile');
    expect(h.adapter.requests.single.headers['Authorization'],
        'Bearer stored-token');
  });
  test('revoked token at boot clears storage and returns to guest', () async {
    h.tokens.value = 'revoked-token';
    h.adapter.enqueueJson({'success': false, 'message': 'Unauthenticated.'},
        statusCode: 401);
    await h.session.restore();
    expect(h.session.state, const SessionState.guest());
    expect(h.tokens.value, null);
    expect(h.session.ownerId.value, null);
  });
  test(
      'offline boot restores only the cached profile belonging to the stored owner',
      () async {
    await signIn();
    h.adapter.enqueueError();
    await h.session.restore();
    expect(h.session.user?.id, 7);
    await h.preferences.setString('session.owner', 'user:other');
    h.adapter.enqueueError();
    await h.session.restore();
    expect(h.session.user, null);
  });
  test('a signed-in launch opens on the cached profile before Laravel answers',
      () async {
    await signIn();
    final profile = Completer<void>();
    final updated = authFixture();
    (updated['user'] as Map)['name'] = 'Fresh name';
    h.adapter.enqueueJson(updated);
    h.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      profile.future.then((_) => handler.next(options));
    }));
    await h.session.restore();
    expect(h.session.user?.id, 7, reason: 'the gate never waits on profile');
    profile.complete();
    await h.session.validation;
    expect(h.session.user?.name, 'Fresh name');
  });
  for (final (label, respond) in <(String, void Function(SessionHarness))>[
    ('connection failure', (h) => h.adapter.enqueueError()),
    ('Caddy 502 page', (h) => h.adapter.enqueueText('Bad gateway', statusCode: 502)),
    (
      'Laravel 503',
      (h) => h.adapter.enqueueJson(
          {'success': false, 'message': 'Service Unavailable'},
          statusCode: 503)
    ),
    ('Cloudflare 403 challenge', (h) => h.adapter.enqueueText('<html>Just a moment...</html>', statusCode: 403)),
    ('edge 401 page', (h) => h.adapter.enqueueText('<html>401</html>', statusCode: 401)),
    ('maintenance page served as 200', (h) => h.adapter.enqueueText('<html>Maintenance</html>', statusCode: 200)),
    ('missing route', (h) => h.adapter.enqueueText('Not found', statusCode: 404)),
  ]) {
    test('a $label at launch keeps the signed-in session', () async {
      await signIn();
      respond(h);
      await h.session.restore();
      await h.session.validation;
      expect(h.session.user?.id, 7);
      expect(h.session.state, isA<AuthenticatedSession>());
      expect(h.tokens.value, '7|sanitized-test-token');
      expect(h.tokens.clears, 0);
    });
  }
  test('a revoked token found by the background check still signs out',
      () async {
    await signIn();
    h.adapter.enqueueJson({'success': false, 'message': 'Unauthenticated.'},
        statusCode: 401);
    await h.session.restore();
    expect(h.session.user?.id, 7);
    await h.session.validation;
    expect(h.session.state, const SessionState.guest());
    expect(h.tokens.value, null);
    expect(h.session.ownerId.value, null);
  });
  test('an edge 401 on a protected request never expires the session',
      () async {
    await signIn();
    h.adapter.enqueueText('<html>Unauthorized</html>', statusCode: 401);
    final result = await h.session.repository.profile();
    expect((result as Err).failure, isA<ServerFailure>());
    expect(h.session.user?.id, 7);
    expect(h.tokens.value, '7|sanitized-test-token');
  });
  test('guest browsing works offline and survives boot without creating a user',
      () async {
    await h.session.enterGuest();
    expect(h.session.gateIdentity.value, 'guest');
    expect(h.session.ownerId.value, null);
    await h.session.restore();
    expect(h.session.state, const SessionState.guest(browsing: true));
    expect(h.adapter.requests, isEmpty);
  });
  test('failed login does not attach or expire an existing token', () async {
    await signIn();
    h.adapter.enqueueJson({'success': false}, statusCode: 401);
    expect(await h.session.signIn(login), isA<Err>());
    expect(h.session.user?.id, 7);
    expect(h.adapter.requests.last.headers['Authorization'], null);
    expect(h.tokens.clears, 0);
  });
  test('protected 401 expires once and never retries', () async {
    await signIn();
    h.adapter.enqueueJson({'success': false}, statusCode: 401);
    await h.session.repository.profile();
    expect(h.session.state, const SessionState.expired());
    expect(h.tokens.value, null);
    final clears = h.tokens.clears;
    await h.session.expire('7|sanitized-test-token');
    expect(h.tokens.clears, clears);
    expect(h.adapter.requests.length, 2);
  });
  test('late rejection for an old token cannot expire a newer login', () async {
    await signIn(token: 'old');
    await signIn(token: 'new', id: 8);
    await h.session.expire('old');
    expect(h.tokens.value, 'new');
    expect(h.session.ownerId.value, 'user:8');
  });
  test('Bearer token is never sent to another origin or a public auth endpoint',
      () async {
    await signIn();
    h.adapter.enqueueJson({'success': true});
    await h.dio.get('https://outside.test/user/profile');
    expect(h.adapter.requests.last.headers['Authorization'], null);
    h.adapter.enqueueJson({'success': true, 'available': true});
    await h.session.repository.usernameAvailable('newname');
    expect(h.adapter.requests.last.headers['Authorization'], null);
  });
  test('successful password change clears the revoked token immediately',
      () async {
    await signIn();
    h.adapter.enqueueJson({'success': true});
    expect(
        await h.session.changePassword(const ChangePasswordRequest(
            currentPassword: 'old', password: 'new')),
        isA<Ok>());
    expect(h.session.state, const SessionState.expired());
    expect(h.tokens.value, null);
  });
  test('failed password change keeps the current session', () async {
    await signIn();
    h.adapter.enqueueJson({'success': false}, statusCode: 422);
    expect(
        await h.session.changePassword(const ChangePasswordRequest(
            currentPassword: 'wrong', password: 'new')),
        isA<Err>());
    expect(h.session.user?.id, 7);
  });
  test('email change publishes the new profile and retains the backend token',
      () async {
    await signIn();
    final body = authFixture();
    (body['user'] as Map)['email'] = 'new@example.com';
    h.adapter.enqueueJson(body);
    await h.session.changeEmail(const ChangeEmailRequest(
        currentPassword: 'password', email: 'new@example.com'));
    expect(h.session.user?.email, 'new@example.com');
    expect(h.tokens.value, isNotNull);
  });
  test(
      'logout clears local state even when its request is offline and signs out Google',
      () async {
    await signIn();
    h.adapter.enqueueError();
    await h.session.signOut();
    expect(h.session.state, const SessionState.guest());
    expect(h.tokens.value, null);
    expect(h.preferences.getJson('session.user'), null);
    expect(h.google.signOuts, 1);
  });
  test('missing Google ID token fails instead of creating a no-op result',
      () async {
    await h.session.restore();
    await expectLater(
      h.session.signInWithGoogle(),
      throwsA(isA<GoogleIdentityTokenException>()),
    );
    expect(h.session.state, const SessionState.guest());
    expect(h.tokens.value, null);
    expect(h.adapter.requests, isEmpty);
    expect(h.google.signOuts, 2);
    expect(h.session.googleCredentialPreflightDiagnostic, 'succeeded');
    expect(h.session.googleCredentialCleanupDiagnostic, 'succeeded');
    expect(h.google.calls, ['signOut', 'authenticate', 'signOut']);
  });
  test('Google authentication failure clears provider state before retry',
      () async {
    h.google.authenticateError = StateError('reauthentication failed');

    await expectLater(
      h.session.signInWithGoogle(),
      throwsA(isA<StateError>()),
    );

    expect(h.google.signOuts, 2);
    expect(h.session.googleCredentialPreflightDiagnostic, 'succeeded');
    expect(h.session.googleCredentialCleanupDiagnostic, 'succeeded');
    expect(h.google.calls, ['signOut', 'authenticate', 'signOut']);
    expect(h.adapter.requests, isEmpty);
    expect(h.tokens.value, null);
  });
  test('Google cleanup failure is recorded without replacing the auth error',
      () async {
    final nativeError = UnsupportedError('native authentication failure');
    h.google.authenticateError = nativeError;
    h.google.signOutError = StateError('private cleanup detail');

    await expectLater(
      h.session.signInWithGoogle(),
      throwsA(same(nativeError)),
    );

    expect(h.google.signOuts, 2);
    expect(
      h.session.googleCredentialPreflightDiagnostic,
      'failed (StateError)',
    );
    expect(
      h.session.googleCredentialCleanupDiagnostic,
      'failed (StateError)',
    );
    expect(h.adapter.requests, isEmpty);
  });
  test('Google exchange failure clears provider state for the next attempt',
      () async {
    h.google.idToken = 'google-id-token';
    h.adapter.enqueueJson(
      {'success': false, 'message': 'Google token rejected.'},
      statusCode: 401,
    );

    final result = await h.session.signInWithGoogle();

    expect(result, isA<Err>());
    expect(h.google.signOuts, 2);
    expect(h.session.googleCredentialPreflightDiagnostic, 'succeeded');
    expect(h.session.googleCredentialCleanupDiagnostic, 'succeeded');
    expect(h.google.calls, ['signOut', 'authenticate', 'signOut']);
    expect(h.tokens.value, null);
  });
  test('device-limit Google retry preserves token until device replacement',
      () async {
    h.google.idToken = 'google-id-token';
    h.adapter.enqueueJson({
      'success': false,
      'code': 'device_limit_reached',
      'message': 'Device limit reached.',
      'limit': 1,
      'devices': [],
    }, statusCode: 409);

    final first = await h.session.signInWithGoogle();
    expect(first.when(ok: (_) => null, err: (e) => e), isA<DeviceLimitFailure>());
    // The first attempt clears stale provider state before choosing an
    // account. Its ID token is retained for the device-replacement retry.
    expect(h.google.signOuts, 1);
    expect(h.google.calls, ['signOut', 'authenticate']);

    h.adapter.enqueueJson(authFixture());
    final second = await h.session.signInWithGoogle(replaceDeviceId: 99);
    expect(second, isA<Ok>());
    // Replacing a device reuses the cached Google ID token without sign-out.
    expect(h.google.signOuts, 1);
    expect(h.google.calls, ['signOut', 'authenticate']);
    expect(h.adapter.requests.last.data, {
      'id_token': 'google-id-token',
      'replace_device_id': 99,
    });
  });
  test('leaving a tracked guest clears Google provider state', () async {
    h.tokens.value = 'guest-token';
    await h.preferences.setInt('session.guest_id', 55);
    await h.session.restore();

    await h.session.signOut();

    expect(h.google.signOuts, 1);
    expect(h.tokens.value, 'guest-token');
    expect(h.session.user, null);
  });
  test('Google exchange sends ID token and persists the Sanctum session',
      () async {
    h.google.idToken = 'google-id-token';
    h.adapter.enqueueJson(authFixture());
    expect(await h.session.signInWithGoogle(), isA<Ok>());
    expect(h.google.signOuts, 1);
    expect(h.google.calls, ['signOut', 'authenticate']);
    expect(h.adapter.requests.single.data, {'id_token': 'google-id-token'});
    expect(h.tokens.value, '7|sanitized-test-token');
  });
  test('Google conflict leaves tokens empty and returns an actionable failure',
      () async {
    h.google.idToken = 'google-id-token';
    h.adapter.enqueueJson(
        {'success': false, 'message': 'Password account exists.'},
        statusCode: 409);
    final result = await h.session.signInWithGoogle();
    expect(result.when(ok: (_) => null, err: (e) => e), isA<ConflictFailure>());
    expect(h.tokens.value, null);
  });
  test(
      'delete account wipes only the captured Laravel owner after server success',
      () async {
    await h.dispose();
    final deleted = <String>[];
    h = await SessionHarness.create(deleteLocalData: (owner) async {
      deleted.add(owner);
    });
    await signIn();
    h.adapter.enqueueJson({'success': false}, statusCode: 500);
    expect(await h.session.deleteAccount(), isA<Err>());
    expect(deleted, isEmpty);
    h.adapter.enqueueJson({'success': true});
    expect(await h.session.deleteAccount(), isA<Ok>());
    expect(deleted, ['user:7']);
    expect(h.tokens.value, null);
    expect(h.google.signOuts, 1);
  });
  test('sign out while login is pending prevents stale authentication',
      () async {
    final sent = Completer<void>();
    final released = Completer<void>();
    h.dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (request, handler) async {
      if (request.path == 'auth/login') {
        sent.complete();
        await released.future;
      }
      handler.next(request);
    }));
    h.adapter.enqueueJson(authFixture());
    final pending = h.session.signIn(login);
    await sent.future;
    await h.session.signOut();
    released.complete();
    expect(await pending, isA<Err>());
    expect(h.tokens.value, null);
    expect(h.session.user, null);
  });
  test('a late secure-storage read cannot overwrite a newer login token',
      () async {
    await h.dispose();
    final tokens = DelayedTokens()..pendingRead = Completer<String?>();
    h = await SessionHarness.create(tokenStore: tokens);
    final restoring = h.session.restore();
    await signIn(token: 'new');
    tokens.pendingRead!.complete('old');
    await restoring;
    expect(h.session.token, 'new');
    expect(h.session.user?.id, 7);
  });
  test(
      'logout during a secure-storage write cannot resurrect the in-memory token',
      () async {
    await h.dispose();
    final tokens = DelayedTokens()..pendingWrite = Completer<void>();
    h = await SessionHarness.create(tokenStore: tokens);
    final writing = Completer<void>();
    h.dio.interceptors.add(InterceptorsWrapper(onResponse: (response, handler) {
      writing.complete();
      handler.next(response);
    }));
    h.adapter.enqueueJson(authFixture());
    final pending = h.session.signIn(login);
    await writing.future;
    final logout = h.session.signOut();
    tokens.pendingWrite!.complete();
    await pending;
    await logout;
    expect(h.session.token, null);
    expect(tokens.value, null);
    expect(h.session.user, null);
  });
  test('a delayed logout response cannot clear a newer login', () async {
    await signIn(token: 'old');
    final sent = Completer<void>();
    final release = Completer<void>();
    h.dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (request, handler) async {
      if (request.path == 'auth/logout') {
        sent.complete();
        await release.future;
      }
      handler.next(request);
    }));
    final logout = h.session.signOut();
    await sent.future;
    await signIn(token: 'new', id: 8);
    h.adapter.enqueueJson({'success': true});
    release.complete();
    await logout;
    expect(h.session.token, 'new');
    expect(h.session.user?.id, 8);
    expect(h.google.signOuts, 0);
  });
  test('disabled stored accounts are cleared on restore', () async {
    h.tokens.value = 'disabled';
    h.adapter.enqueueJson({'success': false}, statusCode: 403);
    await h.session.restore();
    expect(h.session.state, const SessionState.guest());
    expect(h.tokens.value, null);
  });
  test(
      'profile edits persist the typed profile and do not leave stale data after logout',
      () async {
    await signIn();
    final profile = authFixture();
    (profile['user'] as Map)['name'] = 'Edited name';
    h.adapter.enqueueJson(profile);
    await h.session
        .updateProfile(const UpdateProfileRequest(name: 'Edited name'));
    expect(h.session.user?.name, 'Edited name');
    expect(
        (h.preferences.getJson('session.user') as Map)['name'], 'Edited name');
    h.adapter.enqueueJson({'success': true});
    await h.session.signOut();
    expect(h.preferences.getJson('session.user'), null);
  });
}
