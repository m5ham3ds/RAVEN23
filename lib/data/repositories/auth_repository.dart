import 'package:dio/dio.dart';
import 'package:raven23/core/error/failure.dart';
import 'package:raven23/core/error/failure_exception.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/core/network/interceptors/error_interceptor.dart';
import '../models/app_user.dart';
import '../models/auth_requests.dart';
import '../models/auth_session.dart';
import '../sources/laravel_api.dart';

class AuthRepository {
  const AuthRepository(this.api, {this.deviceFields});
  final LaravelApi api;

  /// The `device_id`, `device_name` and `platform` every sign-in sends.
  final Future<Map<String, Object>> Function()? deviceFields;
  Future<Map<String, Object>> _device() async =>
      await deviceFields?.call() ?? const {};
  Future<Result<T>> _result<T>(Future<T> Function() work) async {
    try {
      return Result.ok(await work());
    } on FailureException catch (e) {
      return Result.err(e.failure);
    } on DioException catch (e) {
      final data = e.response?.data;
      if (e.response?.statusCode == 422 &&
          data is Map<String, dynamic> &&
          (data['requires_password_setup'] == true ||
              (data['errors'] is Map &&
                  data['errors']['requires_password_setup'] == true))) {
        return Result.err(Failure.validation({
          'requires_password_setup': ['Set a password using password reset.']
        }, message: (data['message'] as String?)?.trim().isNotEmpty == true
            ? (data['message'] as String).trim()
            : 'Set a password using password reset.'));
      }
      if (e.response?.statusCode == 409 &&
          data is Map<String, dynamic> &&
          data['code'] == 'wallet_credit_remaining') {
        return Result.err(Failure.validation({
          'wallet_credit_remaining': [
            (data['message'] as String?) ?? 'Your RAVEN23 balance has credit.'
          ]
        }, message: data['message'] as String?));
      }
      return Result.err(failureForDio(e));
    } on FormatException {
      return const Result.err(
          Failure.unknown(message: 'Invalid server response.'));
    } on TypeError {
      return const Result.err(
          Failure.unknown(message: 'Invalid server response.'));
    }
  }

  AuthSession _session(Map<String, dynamic> body) {
    final session = AuthSession.fromJson(body);
    if (session.token.trim().isEmpty) {
      throw const FormatException('Missing session token');
    }
    return session;
  }

  /// A credential-less account the backend tracks, like a Firebase anonymous
  /// user. Signing in with its token upgrades or replaces it.
  Future<Result<({int id, String token})>> createGuest() =>
      _result(() async {
        final body = await api.request('auth/guest',
            method: 'POST', authenticated: false);
        final token = body['token'];
        final id = (body['user'] as Map<String, dynamic>)['id'];
        if (token is! String || token.trim().isEmpty || id is! int) {
          throw const FormatException('Missing guest account');
        }
        return (id: id, token: token);
      });
  /// [replaceDeviceId] signs that device out first, after the account was
  /// found at its device limit.
  Future<Result<AuthSession>> signIn(LoginRequest request,
          {String? guestToken, int? replaceDeviceId}) =>
      _result(() async => _session(await api.request('auth/login',
              method: 'POST',
              authenticated: false,
              data: {
                ...request.toJson(),
                ...await _device(),
                'email': request.email.trim().toLowerCase(),
                if (guestToken != null) 'guest_token': guestToken,
                if (replaceDeviceId != null)
                  'replace_device_id': replaceDeviceId
              })));
  Future<Result<AuthSession>> signUp(RegisterRequest request,
          {String? guestToken}) =>
      _result(() async => _session(await api.request('auth/register',
              method: 'POST',
              authenticated: false,
              data: {
                ...request.toJson(),
                ...await _device(),
                'name': request.name.trim(),
                'email': request.email.trim().toLowerCase(),
                'username': request.username.trim().toLowerCase(),
                if (guestToken != null) 'guest_token': guestToken
              })));
  Future<Result<AuthSession>> signInWithGoogle(String idToken,
          {String? guestToken, int? replaceDeviceId}) =>
      _result(() async => _session(await api.request('auth/google',
          method: 'POST',
          authenticated: false,
          data: {
            ...await _device(),
            'id_token': idToken,
            if (guestToken != null) 'guest_token': guestToken,
            if (replaceDeviceId != null) 'replace_device_id': replaceDeviceId
          })));
  Future<Result<AuthSession>> exchangeFirebaseSession(String idToken) =>
      _result(() async => _session(await api.request('auth/firebase/exchange',
          method: 'POST',
          authenticated: false,
          data: {...await _device(), 'id_token': idToken})));
  /// Returns only whether the current RAVEN23 account has an active,
  /// verified administrator membership. Laravel never issues an admin token
  /// through this check; ADMIN retains its own independent login/MFA flow.
  Future<Result<bool>> adminAccess() => _result(() async {
        final body = await api.request('admin/access');
        final allowed = body['can_access_admin'];
        if (allowed is! bool) {
          throw const FormatException('Invalid admin access response');
        }
        return allowed;
      });

  Future<Result<AppUser>> profile() => _result(() async => AppUser.fromJson(
      (await api.request('user/profile'))['user'] as Map<String, dynamic>));
  Future<Result<AppUser>> updateProfile(UpdateProfileRequest request) =>
      _result(() async => AppUser.fromJson((await api.request('user/profile',
          method: 'PUT',
          data: request.toJson()))['user'] as Map<String, dynamic>));
  Future<Result<AppUser>> changeEmail(ChangeEmailRequest request) =>
      _result(() async => AppUser.fromJson((await api
              .request('user/change-email', method: 'POST', data: {
            ...request.toJson(),
            'email': request.email.trim().toLowerCase()
          }))['user'] as Map<String, dynamic>));
  Future<Result<void>> changePassword(ChangePasswordRequest request) =>
      _result(() async {
        await api.request('user/change-password',
            method: 'POST', data: request.toJson());
      });
  Future<Result<void>> signOut() => _result(() async {
        await api.request('auth/logout', method: 'POST');
      });
  /// Laravel refuses (409 `wallet_credit_remaining`) while the RAVEN23
  /// balance holds credit, until the viewer acknowledges it.
  Future<Result<void>> deleteAccount({bool acknowledgeWalletCredit = false}) =>
      _result(() async {
        await api.request('user/account',
            method: 'DELETE',
            data: acknowledgeWalletCredit
                ? {'acknowledge_wallet_credit': true}
                : null);
      });
  Future<Result<void>> forgotPassword(String email) => _result(() async {
        await api.request('auth/forgot-password',
            method: 'POST',
            authenticated: false,
            data: {'email': email.trim().toLowerCase()});
      });
  Future<Result<void>> resetPassword({
    required String email,
    required String token,
    required String password,
    required String passwordConfirmation,
  }) =>
      _result(() async {
        final body = await api.request(
          'auth/reset-password',
          method: 'POST',
          authenticated: false,
          data: {
            'email': email.trim().toLowerCase(),
            'token': token,
            'password': password,
            'password_confirmation': passwordConfirmation,
          },
        );
        if (body['success'] != true) {
          throw const FormatException('Invalid password reset response');
        }
      });

  Future<Result<AppUser>> verifyEmail({
    required int userId,
    required String token,
  }) =>
      _result(() async {
        final body = await api.request(
          'auth/verify-email',
          method: 'POST',
          authenticated: false,
          data: {'user_id': userId, 'token': token},
        );
        if (body['success'] != true ||
            body['verified'] != true ||
            body['user'] is! Map) {
          throw const FormatException('Invalid email verification response');
        }
        return AppUser.fromJson(
          Map<String, dynamic>.from(body['user'] as Map),
        );
      });

  Future<Result<void>> sendEmailVerification() => _result(() async {
        final body = await api.request(
          'auth/email/verification-notification',
          method: 'POST',
        );
        if (body['success'] != true) {
          throw const FormatException('Invalid email verification response');
        }
      });
  Future<Result<bool>> usernameAvailable(String username) => _result(() async {
        final body = await api.request('users/check-username',
            authenticated: false,
            query: {'username': username.trim().toLowerCase()});
        if (body['available'] is! bool) {
          throw const FormatException('Invalid username response');
        }
        return body['available'] as bool;
      });
}
