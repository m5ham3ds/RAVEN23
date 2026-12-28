import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show appFlavor;
import 'package:package_info_plus/package_info_plus.dart';

typedef PackageInfoLoader = Future<PackageInfo> Function();

class HeaderInterceptor extends Interceptor {
  HeaderInterceptor({PackageInfoLoader? packageInfoLoader})
      : _packageInfoLoader = packageInfoLoader ?? PackageInfo.fromPlatform;

  final PackageInfoLoader _packageInfoLoader;
  Future<PackageInfo>? _packageInfo;

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final request = options;
    void add(String name, String value) {
      if (!request.headers.keys
          .any((key) => key.toLowerCase() == name.toLowerCase())) {
        request.headers[name] = value;
      }
    }

    add('Accept', 'application/json');
    add('Accept-Encoding', 'gzip');
    add('User-Agent', 'RAVEN23/${defaultTargetPlatform.name}');

    if (request.extra['raven23VersionHeaders'] == true) {
      try {
        final info = await (_packageInfo ??= _packageInfoLoader());
        add('X-RAVEN23-BUILD', info.buildNumber);
        add('X-RAVEN23-VERSION', info.version);
        final platform = defaultTargetPlatform == TargetPlatform.android
            ? ((appFlavor == 'tv' || appFlavor == 'android_tv')
                ? 'android_tv'
                : 'android')
            : defaultTargetPlatform == TargetPlatform.iOS
                ? 'ios'
                : defaultTargetPlatform.name;
        add('X-RAVEN23-PLATFORM', platform);
      } catch (_) {
        // A missing version is treated as build 0 once server enforcement is active.
      }
    }
    handler.next(request);
  }
}
