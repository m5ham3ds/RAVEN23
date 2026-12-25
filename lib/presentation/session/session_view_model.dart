import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:raven23/core/cache/http_cache.dart';
import 'package:raven23/core/error/failure.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/core/storage/kv_store.dart';
import 'package:raven23/core/storage/secure_token_store.dart';
import '../../data/models/app_user.dart';
import '../../data/models/auth_requests.dart';
import '../../data/models/auth_session.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/sources/google_identity_client.dart';
import 'session_state.dart';

class SessionViewModel extends ChangeNotifier {
  SessionViewModel(
      {required this.repository,
      required this.tokens,
      required this.preferences,
      required this.cache,
      this.localGuestOnly = false,
      GoogleIdentityClient? google,
      Future<void> Function(String owner)? deleteLocalData,
      Future<void> Function(AppUser user)? mergeGuestData,
      void Function(String? owner)? onOwnerChanged,
      void Function(String owner)? onAuthenticatedOwnerReady})
      : google = google ?? PlatformGoogleIdentityClient(),
        _deleteLocalData = deleteLocalData ?? ((_) async {}),
        _mergeGuestData = mergeGuestData,
        _onOwnerChanged = onOwnerChanged,
        _onAuthenticatedOwnerReady = onAuthenticatedOwnerReady;
  final AuthRepository repository;
  final SecureTokenStore tokens;
  final KvStore preferences;
  final HttpCache cache;
  final GoogleIdentityClient google;

  /// Outcome of the provider-state reset immediately before an explicit
  /// Google authentication attempt. This is diagnostic-only.
  String? _googleCredentialPreflightDiagnostic;
  String? get googleCredentialPreflightDiagnostic =>
      _googleCredentialPreflightDiagnostic;

  /// Outcome of the best-effort provider-state reset after an authentication
  /// or Laravel exchange failure. This never replaces the original failure.
  String? _googleCredentialCleanupDiagnostic;
  String? get googleCredentialCleanupDiagnostic =>
      _googleCredentialCleanupDiagnostic;

  /// In local development a guest session is persisted on-device and does not
  /// call Laravel's auth/guest endpoint. Email/account actions still require
  /// the configured Laravel backend.
  final bool localGuestOnly;
  final Future<void> Function(String)? _deleteLocalData;
  final Future<void> Function(AppUser)? _mergeGuestData;
  final void Function(String?)? _onOwnerChanged;
  final void Function(String owner)? _onAuthenticatedOwnerReady;
  final ValueNotifier<String?> ownerId = ValueNotifier(null);
  final ValueNotifier<String?> gateIdentity = ValueNotifier(null);

  /// The backend account behind this install: `user:<id>`, or `guest:<id>`
  /// for a tracked guest that never syncs. Push registration follows it.
  final ValueNotifier<String?> accountId = ValueNotifier(null);
  int? _guestId;
  Future<void>? _guestWork;
  String? get _guestToken => _guestId == null ? null : _token;
  SessionState _state = const SessionState.initializing();
  SessionState get state => _state;
  AppUser? get user =>
      state.maybeWhen(authenticated: (user) => user, orElse: () => null);
  String? _token;
  String? get token => _token;
  int _revision = 0;
  Future<void> _storage = Future<void>.value();
  bool _disposed = false;
  Future<void> _serialize(Future<void> Function() action) {
    final work = _storage.then((_) => action());
    _storage = work.catchError((Object _) {});
    return work;
  }

  void _publish(SessionState state) {
    if (_disposed) return;
    _state = state;
    _onOwnerChanged?.call(user == null ? null : 'user:${user!.id}');
    ownerId.value = user == null ? null : 'user:${user!.id}';
    accountId.value = user != null
        ? 'user:${user!.id}'
        : _guestId != null && _token != null
            ? 'guest:$_guestId'
            : null;
    gateIdentity.value = state.maybeWhen(
        guest: (browsing) => browsing ? 'guest' : null,
        authenticated: (user) => 'user:${user.id}',
        orElse: () => null);
    notifyListeners();
  }

  Future<void> restore() async {
    final revision = ++_revision;
    _publish(const SessionState.initializing());
    // Local-development mode deliberately ignores any previously saved API
    // token. Keep it in secure storage for a future real-backend build, but do
    // not validate it or make a Laravel request during local browsing.
    if (localGuestOnly) {
      _token = null;
      _guestId = null;
      final browsing = preferences.getBool('session.guest') ?? false;
      _publish(SessionState.guest(browsing: browsing));
      return;
    }
    try {
      final restoredToken = await tokens.read();
      if (revision != _revision) return;
      _token = restoredToken;
      _guestId = null;
      final browsing = preferences.getBool('session.guest') ?? false;
      final guestId = preferences.getInt('session.guest_id');
      if (_token != null && guestId != null) {
        _guestId = guestId;
        _publish(SessionState.guest(browsing: browsing));
        return;
      }
      if (_token == null) {
        _publish(SessionState.guest(browsing: browsing));
        if (browsing && !localGuestOnly) unawaited(ensureGuestAccount());
        return;
      }
      // The cached profile opens the app at once and the backend only
      // confirms it, so launching never waits on, or signs out over, an outage.
      final cached = _cachedUser();
      if (cached != null) {
        _publish(SessionState.authenticated(cached));
        _validation =
            _validate(revision, cached: true).catchError((Object _) {});
        return;
      }
      await _validate(revision, cached: false);
    } catch (_) {
      if (revision == _revision) _publish(const SessionState.guest());
    }
  }

  /// The background profile check started by the last cached [restore].
  @visibleForTesting
  Future<void>? get validation => _validation;
  Future<void>? _validation;

  /// Bounds the launch wait when there is no cached profile to open with.
  static const _restoreTimeout = Duration(seconds: 8);

  AppUser? _cachedUser() {
    final saved = preferences.getJson('session.user');
    if (saved is! Map<String, dynamic>) return null;
    try {
      final user = AppUser.fromJson(saved);
      return preferences.getString('session.owner') == 'user:${user.id}'
          ? user
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _validate(int revision, {required bool cached}) async {
    var profile = repository.profile();
    if (!cached) {
      profile = profile.timeout(_restoreTimeout,
          onTimeout: () => const Result.err(Failure.timeout()));
    }
    final result = await profile;
    if (revision != _revision) {
      // The interceptor may have expired this boot token before profile returns.
      if (result is Err<AppUser> &&
          result.failure is UnauthorizedFailure &&
          _state is ExpiredSession &&
          _token == null) {
        _publish(const SessionState.guest());
      }
      return;
    }
    await result.when(
        ok: (user) async => _serialize(() => _persistUser(user, revision)),
        err: (failure) async {
          // Only Laravel itself can end a session; outages, edge errors and
          // malformed responses keep the cached one.
          if (failure is UnauthorizedFailure || failure is ForbiddenFailure) {
            await _clear(const SessionState.guest());
          } else if (!cached) {
            // Retain the token for a later successful restore; grant no account access.
            _publish(const SessionState.guest());
          }
        });
  }

  Future<void> _persistUser(AppUser user, int revision) async {
    if (revision != _revision) return;
    await preferences.setJson('session.user', user.toJson());
    await preferences.setString('session.owner', 'user:${user.id}');
    if (revision == _revision) _publish(SessionState.authenticated(user));
  }

  Future<Result<AuthSession>> _authenticate(
      Future<Result<AuthSession>> Function() work,
      {bool mergeGuest = false}) async {
    final revision = ++_revision;
    final result = await work();
    return result.when(
        err: (failure) => Result.err(failure),
        ok: (session) async {
          if (revision != _revision) {
            return const Result.err(Failure.conflict(
                message: 'Session changed. Please try again.'));
          }
          try {
            await _serialize(() async {
              if (revision != _revision) return;
              await tokens.write(session.token);
              if (revision != _revision) return;
              _token = session.token;
              _guestId = null;
              await preferences.remove('session.guest_id');
              await preferences.setBool('session.guest', false);
              await cache.clearScope('user');
              await _persistUser(session.user, revision);
            });
            if (revision != _revision) {
              return const Result.err(Failure.conflict(
                  message: 'Session changed. Please try again.'));
            }
            if (mergeGuest && _mergeGuestData != null) {
              await _mergeGuestData(session.user);
            }
            if (revision == _revision &&
                ownerId.value == 'user:${session.user.id}') {
              // Interactive login can happen after app startup. Start the
              // account's cloud reconciliation only after any guest merge
              // finishes, so device-local data is not uploaded out of order.
              try {
                _onAuthenticatedOwnerReady?.call('user:${session.user.id}');
              } catch (_) {
                // Cloud sync scheduling must never turn a valid login into a
                // failed authentication result.
              }
            }
            return Result.ok(session);
          } catch (_) {
            if (revision == _revision) await _clear(const SessionState.guest());
            return const Result.err(Failure.cache(
                message: 'Unable to save this session. Please try again.'));
          }
        });
  }

  Future<Result<AuthSession>> signIn(LoginRequest request,
          {int? replaceDeviceId}) =>
      _authenticate(
          () => repository.signIn(request,
              guestToken: _guestToken, replaceDeviceId: replaceDeviceId),
          mergeGuest: true);
  Future<Result<AuthSession>> signUp(RegisterRequest request) => _authenticate(
      () => repository.signUp(request, guestToken: _guestToken),
      mergeGuest: true);
  /// Signs in an upgraded install from the Firebase session it still holds.
  Future<Result<AuthSession>> signInWithFirebaseSession(String idToken) =>
      _authenticate(() => repository.exchangeFirebaseSession(idToken),
          mergeGuest: true);
  /// The Google sign-in a device-limit refusal answered, reused when the
  /// person picks a device to sign out so Google does not ask again.
  String? _deviceLimitedGoogleToken;

  /// Attempts to clear Google's own Credential Manager account relationship.
  /// A failure is diagnostic-only: it must not mask the original auth result.
  Future<String> _attemptGoogleCredentialReset(String stage) async {
    try {
      await google.signOut();
      return 'succeeded';
    } catch (error, stackTrace) {
      // Never log exception payloads: platform errors can contain sensitive data.
      developer.log(
        'Google Credential Manager $stage reset failed (${error.runtimeType})',
        name: 'RAVEN23.auth.google',
        error: error.runtimeType,
        stackTrace: stackTrace,
      );
      return 'failed (${error.runtimeType})';
    }
  }

  Future<void> _prepareGoogleCredentialState() async {
    _googleCredentialPreflightDiagnostic =
        await _attemptGoogleCredentialReset('pre-authentication');
  }

  Future<void> _resetGoogleCredentialState() async {
    _googleCredentialCleanupDiagnostic =
        await _attemptGoogleCredentialReset('post-failure');
  }

  Future<Result<AuthSession>> signInWithGoogle({int? replaceDeviceId}) async {
    _googleCredentialPreflightDiagnostic = null;
    _googleCredentialCleanupDiagnostic = null;
    final revision = _revision;
    final cachedIdToken = replaceDeviceId == null
        ? null
        : _deviceLimitedGoogleToken;
    late final String idToken;
    try {
      if (cachedIdToken != null) {
        // Device-limit replacement must reuse the already acquired token.
        // Do not clear provider state or open the account chooser again.
        idToken = cachedIdToken;
      } else {
        // A prior app version or an interrupted auth attempt may have left an
        // account relationship cached by Credential Manager. Clear it before
        // every new interactive sign-in so Google does not enter a stale
        // AccountReauth path. Keep the cleanup best-effort and visible.
        await _prepareGoogleCredentialState();
        idToken = await google.authenticate();
      }
    } catch (_) {
      _deviceLimitedGoogleToken = null;
      await _resetGoogleCredentialState();
      rethrow;
    }
    _deviceLimitedGoogleToken = null;
    if (revision != _revision) {
      await _resetGoogleCredentialState();
      return const Result.err(
          Failure.unknown(message: 'Session changed. Please try again.'));
    }
    // Google authentication either supplies a valid ID token or throws.
    // Never turn a missing identity into a successful no-op session result.
    final result = await _authenticate(
        () => repository.signInWithGoogle(idToken,
            guestToken: _guestToken, replaceDeviceId: replaceDeviceId),
        mergeGuest: true);
    if (result is Err<AuthSession>) {
      if (result.failure is DeviceLimitFailure) {
        // Keep this token only while the user chooses which device to replace;
        // that retry must not trigger an unnecessary second Google prompt.
        _deviceLimitedGoogleToken = idToken;
      } else {
        // A token rejected by Laravel, a network failure, or a session-save
        // failure must not leave Google's account-reauth state half-finished.
        await _resetGoogleCredentialState();
      }
      return Result.err(result.failure);
    }
    return result;
  }

  Future<void> enterGuest() async {
    if (localGuestOnly) {
      ++_revision;
      _token = null;
      _guestId = null;
      await preferences.setBool('session.guest', true);
      _publish(const SessionState.guest(browsing: true));
      return;
    }
    if (_guestId != null && _token != null) {
      await preferences.setBool('session.guest', true);
      _publish(const SessionState.guest(browsing: true));
      return;
    }
    await _clear(const SessionState.guest(browsing: true));
    await preferences.setBool('session.guest', true);
    if (!localGuestOnly) unawaited(ensureGuestAccount());
  }

  /// Returns to the sign-in screens without discarding the guest account, as
  /// Firebase keeps an anonymous user until it is linked or replaced: signing
  /// up upgrades it and Continue anonymously reuses it.
  Future<void> leaveGuest() async {
    await preferences.setBool('session.guest', false);
    _publish(const SessionState.guest());
    await _resetGoogleCredentialState();
  }

  /// Gives a browsing guest its backend account, like a Firebase anonymous
  /// sign-in. Offline guests keep browsing; launch and resume retry.
  Future<void> ensureGuestAccount() {
    if (localGuestOnly) return Future<void>.value();
    return _guestWork ??=
        _createGuestAccount().whenComplete(() => _guestWork = null);
  }

  Future<void> _createGuestAccount() async {
    final browsing = _state.maybeWhen(guest: (b) => b, orElse: () => false);
    if (!browsing || _token != null) return;
    final revision = _revision;
    final result = await repository.createGuest();
    await result.when(
        ok: (guest) => _serialize(() async {
              if (revision != _revision || _token != null) return;
              await tokens.write(guest.token);
              await preferences.setInt('session.guest_id', guest.id);
              if (revision != _revision) return;
              _token = guest.token;
              _guestId = guest.id;
              _publish(const SessionState.guest(browsing: true));
            }),
        err: (_) async {});
  }

  Future<void> _clear(SessionState next) async {
    ++_revision;
    _token = null;
    _guestId = null;
    _publish(next);
    await _serialize(() async {
      await tokens.clear();
      await preferences.remove('session.guest_id');
      await preferences.remove('session.user');
      await preferences.remove('session.owner');
      await preferences.setBool('session.guest', false);
      await cache.clearScope('user');
    });
  }

  Future<void> expire(String rejectedToken) async {
    if (_token == null || _token != rejectedToken) return;
    if (_guestId != null) {
      // A revoked guest account is replaced while the guest keeps browsing.
      await _clear(const SessionState.guest(browsing: true));
      await preferences.setBool('session.guest', true);
      unawaited(ensureGuestAccount());
      return;
    }
    await _clear(const SessionState.expired());
  }

  Future<void> signOut() async {
    if (localGuestOnly) {
      ++_revision;
      _token = null;
      _guestId = null;
      await preferences.setBool('session.guest', false);
      _publish(const SessionState.guest());
      await _resetGoogleCredentialState();
      return;
    }
    if (_guestId != null && user == null) return leaveGuest();
    final revision = ++_revision;
    try {
      if (_token != null) await repository.signOut();
    } finally {
      if (revision == _revision ||
          (_token == null && _state is ExpiredSession)) {
        await _clear(const SessionState.guest());
        await _resetGoogleCredentialState();
      }
    }
  }

  Future<Result<AppUser>> updateProfile(UpdateProfileRequest request) async {
    final revision = _revision;
    final result = await repository.updateProfile(request);
    await result.when(
        ok: (user) async {
          if (revision == _revision) {
            await _serialize(() => _persistUser(user, revision));
          }
        },
        err: (_) async {});
    return result;
  }

  Future<Result<AppUser>> verifyEmail({
    required int userId,
    required String token,
  }) async {
    final revision = _revision;
    final result = await repository.verifyEmail(userId: userId, token: token);
    await result.when(
      ok: (verifiedUser) async {
        if (revision == _revision && user?.id == userId) {
          await _serialize(() => _persistUser(verifiedUser, revision));
        }
      },
      err: (_) async {},
    );
    return result;
  }

  Future<Result<AppUser>> changeEmail(ChangeEmailRequest request) async {
    final revision = _revision;
    final result = await repository.changeEmail(request);
    await result.when(
        ok: (user) async {
          if (revision == _revision) {
            await _serialize(() => _persistUser(user, revision));
          }
        },
        err: (_) async {});
    return result;
  }

  Future<Result<void>> changePassword(ChangePasswordRequest request) async {
    final revision = _revision;
    final result = await repository.changePassword(request);
    if (result is Ok<void> && revision == _revision) {
      await _clear(const SessionState.expired());
    }
    return result;
  }

  Future<Result<void>> deleteAccount(
      {bool acknowledgeWalletCredit = false}) async {
    final owner = ownerId.value;
    final revision = _revision;
    final result = await repository.deleteAccount(
        acknowledgeWalletCredit: acknowledgeWalletCredit);
    if (result is Ok<void> && revision == _revision) {
      await _clear(const SessionState.guest());
      try {
        if (owner != null) await _deleteLocalData?.call(owner);
      } catch (_) {
        return const Result.err(Failure.cache(
            message: 'Account deleted; local data could not be cleared.'));
      }
      await _resetGoogleCredentialState();
    }
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    ownerId.dispose();
    gateIdentity.dispose();
    accountId.dispose();
    super.dispose();
  }
}
