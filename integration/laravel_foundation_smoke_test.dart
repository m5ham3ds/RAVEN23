import 'package:dio/dio.dart';
import 'package:dio_cache_interceptor/dio_cache_interceptor.dart' hide CachePolicy;
import 'package:raven23/core/config/app_environment.dart';
import 'package:raven23/core/cache/cache_policy.dart';
import 'package:raven23/core/di/injector.dart';
import 'package:raven23/data/models/api_error.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/support/fakes.dart';

/// Explicit invocation only; the ordinary test suite never depends on a server.
void main() {
  test('live Laravel health, catalog and authenticated profile contracts',
      () async {
    const url = String.fromEnvironment('LARAVEL_SMOKE_URL');
    if (url.isEmpty) {
      throw StateError('Provide --dart-define=LARAVEL_SMOKE_URL=<host URL>');
    }
    final injector = await buildInjector(
      environment: AppEnvironment.resolve(defineUrl: url),
      responseCacheStore: MemCacheStore(),
      kvStore: FakeKvStore(),
      tokenStore: FakeSecureTokenStore(),
    );
    addTearDown(injector.dispose);
    final client = injector.laravelDio;

    final health = await client.get<Map<String, dynamic>>(
      'health',
      options: Options(
        extra: {
          'authRequired': false,
          'cachePolicy': CachePolicy.noStore,
        },
      ),
    );
    expect(health.data?['success'], isTrue);
    expect(health.data?['service'], 'raven23-api');
    expect(health.data?['version'], '1');
    expect(health.data?['database'], 'connected');
    expect(health.data?['schema'], 'ready');

    final catalog = await client.get<Map<String, dynamic>>(
      'billing/plans',
      options: Options(
        extra: {
          'authRequired': false,
          'cachePolicy': CachePolicy.noStore,
        },
      ),
    );
    expect(catalog.data?['success'], isTrue);
    expect(catalog.data?['purchases_enabled'], isFalse);
    expect(catalog.data?['plans'], isEmpty);

    try {
      await client.get<Object>(
        'user/profile',
        options: Options(
          extra: {
            'authRequired': true,
            'cachePolicy': CachePolicy.noStore,
          },
        ),
      );
      fail('Profile must require authentication.');
    } on DioException catch (error) {
      expect(error.response?.statusCode, 401);
      final payload =
          ApiError.fromJson(error.response!.data as Map<String, dynamic>);
      expect(payload.message, 'Unauthenticated.');
    }
  });
}
