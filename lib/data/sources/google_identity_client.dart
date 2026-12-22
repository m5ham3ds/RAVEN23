import 'package:google_sign_in/google_sign_in.dart';

abstract interface class GoogleIdentityClient {
  Future<String?> authenticate();
  Future<void> signOut();
}

/// Narrow seam around the Google plugin so the token contract can be tested
/// without pretending that a mocked plugin has completed a real OAuth flow.
abstract interface class GoogleSignInDriver {
  Future<String?> authenticate({required String serverClientId});
  Future<void> signOut({required String serverClientId});
}

class _NativeGoogleSignInDriver implements GoogleSignInDriver {
  static final GoogleSignIn _google = GoogleSignIn.instance;
  static Future<void>? _initialization;

  static Future<void> _initialize(String serverClientId) async {
    try {
      await _google.initialize(serverClientId: serverClientId);
    } catch (_) {
      // Let a later attempt retry initialization after a transient startup error.
      _initialization = null;
      rethrow;
    }
  }

  static Future<void> _ensureInitialized(String serverClientId) {
    return _initialization ??= _initialize(serverClientId);
  }

  @override
  Future<String?> authenticate({required String serverClientId}) async {
    await _ensureInitialized(serverClientId);

    if (!_google.supportsAuthenticate()) {
      throw UnsupportedError(
        'The current platform does not support explicit Google authentication.',
      );
    }

    try {
      final account = await _google.authenticate();
      return account.authentication.idToken;
    } on GoogleSignInException catch (error) {
      // A user closing the account picker is a normal cancellation, not an
      // authentication failure and must not trigger a Laravel exchange.
      if (error.code == GoogleSignInExceptionCode.canceled ||
          error.code == GoogleSignInExceptionCode.interrupted) {
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<void> signOut({required String serverClientId}) async {
    await _ensureInitialized(serverClientId);
    await _google.signOut();
  }
}

class PlatformGoogleIdentityClient implements GoogleIdentityClient {
  PlatformGoogleIdentityClient({GoogleSignInDriver? driver})
      : _driver = driver ?? _NativeGoogleSignInDriver();

  final GoogleSignInDriver _driver;

  // Public Web OAuth client ID used to request a Google ID token for
  // Laravel's auth/google endpoint. Its Android package/signing contract lives
  // in android/google-oauth-clients.json. This flow does not use Firebase Auth.
  static const String _serverClientId = String.fromEnvironment(
    'RAVEN23_GOOGLE_SERVER_CLIENT_ID',
    defaultValue:
        '1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com',
  );

  @override
  Future<String?> authenticate() async {
    final token = await _driver.authenticate(
      serverClientId: _serverClientId,
    );
    if (token == null) return null;
    if (token.isEmpty) {
      throw const FormatException('Google did not return an ID token.');
    }

    // Only the ID token is sent to Laravel; Google access tokens are not
    // accepted by the backend's auth/google verifier.
    return token;
  }

  @override
  Future<void> signOut() => _driver.signOut(
        serverClientId: _serverClientId,
      );
}
