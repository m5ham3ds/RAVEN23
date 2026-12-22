import 'package:google_sign_in/google_sign_in.dart';

abstract interface class GoogleIdentityClient {
  /// Returns a non-empty Google ID token or throws an authentication error.
  /// A successful null result is not a valid outcome of Google Sign-In.
  Future<String> authenticate();
  Future<void> signOut();
}

/// Narrow seam around the Google plugin so the token contract can be tested
/// without pretending that a mocked plugin has completed a real OAuth flow.
class GoogleIdentityTokenException implements Exception {
  const GoogleIdentityTokenException();

  String get message =>
      'Google returned the selected account without the ID token required by RAVEN23. Check the OAuth consent-screen audience/test-user settings and confirm the Android package/SHA-1 and Web server client ID.';

  @override
  String toString() => message;
}

abstract interface class GoogleSignInDriver {
  Future<String> authenticate({required String serverClientId});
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
  Future<String> authenticate({required String serverClientId}) async {
    await _ensureInitialized(serverClientId);

    if (!_google.supportsAuthenticate()) {
      throw UnsupportedError(
        'The current platform does not support explicit Google authentication.',
      );
    }

    // Do not translate `canceled` into a null result here. On Android,
    // Credential Manager can report configuration failures as `canceled`
    // after the user has selected an account. The login UI needs the original
    // exception so it can expose that diagnostic instead of silently ending.
    final account = await _google.authenticate();
    final idToken = account.authentication.idToken;
    if (idToken == null || idToken.trim().isEmpty) {
      throw const GoogleIdentityTokenException();
    }
    return idToken;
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
  Future<String> authenticate() async {
    final token = await _driver.authenticate(
      serverClientId: _serverClientId,
    );
    if (token.trim().isEmpty) {
      throw const GoogleIdentityTokenException();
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
