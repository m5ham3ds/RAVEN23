import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart';
import 'package:raven23/core/cache/http_cache.dart';
import 'package:raven23/core/network/interceptors/auth_interceptor.dart';
import 'package:raven23/core/storage/kv_store.dart';
import 'package:raven23/core/storage/secure_token_store.dart';
import 'package:raven23/data/repositories/auth_repository.dart';
import 'package:raven23/data/sources/google_identity_client.dart';
import 'package:raven23/data/sources/laravel_api.dart';
import 'package:raven23/presentation/session/session_view_model.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_dio.dart';

Map<String, dynamic> authFixture(
    {int id = 7, String token = '7|sanitized-test-token'}) {
  final data =
      jsonDecode(File('test/support/fixtures/auth.json').readAsStringSync())
          as Map<String, dynamic>;
  (data['user'] as Map)['id'] = id;
  data['token'] = token;
  return data;
}

class MemoryTokens extends SecureTokenStore {
  String? value;
  int clears = 0;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String token) async => value = token;
  @override
  Future<void> clear() async {
    clears++;
    value = null;
  }
}

class FakeGoogleIdentity implements GoogleIdentityClient {
  String? idToken;
  Object? authenticateError;
  Object? signOutError;
  int signOuts = 0;
  final List<String> calls = <String>[];
  @override
  Future<String> authenticate() async {
    calls.add('authenticate');
    if (authenticateError != null) throw authenticateError!;
    final token = idToken;
    if (token == null || token.trim().isEmpty) {
      throw const GoogleIdentityTokenException();
    }
    return token;
  }
  @override
  Future<void> signOut() async {
    calls.add('signOut');
    signOuts++;
    if (signOutError != null) throw signOutError!;
  }
}

class SessionHarness {
  SessionHarness._(this.dio, this.adapter, this.tokens, this.preferences,
      this.cache, this.google, this.session);
  final Dio dio;
  final FakeDioAdapter adapter;
  final MemoryTokens tokens;
  final KvStore preferences;
  final HttpCache cache;
  final FakeGoogleIdentity google;
  final SessionViewModel session;
  static Future<SessionHarness> create(
      {Future<void> Function(String)? deleteLocalData,
      MemoryTokens? tokenStore,
      bool localGuestOnly = false,\n      void Function(String owner)? onAuthenticatedOwnerReady}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = KvStore(await SharedPreferences.getInstance());
    final adapter = FakeDioAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'http://backend.test/api/v1/'))
      ..httpClientAdapter = adapter;
    final tokens = tokenStore ?? MemoryTokens();
    final cache = HttpCache(MemCacheStore());
    final google = FakeGoogleIdentity();
    final session = SessionViewModel(
        repository: AuthRepository(LaravelApi(dio)),
        tokens: tokens,
        preferences: prefs,
        cache: cache,
        localGuestOnly: localGuestOnly,
        google: google,
        deleteLocalData: deleteLocalData,\n        onAuthenticatedOwnerReady: onAuthenticatedOwnerReady);
    dio.interceptors.add(AuthInterceptor(session, dio.options.baseUrl));
    return SessionHarness._(
        dio, adapter, tokens, prefs, cache, google, session);
  }

  Future<void> dispose() async {
    session.dispose();
    dio.close();
    await cache.close();
  }
}
