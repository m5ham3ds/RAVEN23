import 'package:raven23/services/app_remote_config.dart';
import 'package:raven23/services/app_update_service.dart';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:raven23/core/cache/cache_policy.dart';
import 'package:raven23/core/storage/kv_store.dart';
import 'package:raven23/preferences/app_dependency_preferences.dart';
import '../models/bootstrap_config.dart';

/// Owns the bootstrap snapshot and its validator across process restarts.
/// HTTP caching is bypassed so a persisted payload always matches its ETag.
class ConfigRepository {
  ConfigRepository(this._dio, this._store, {DateTime Function()? now})
      : _now = now ?? DateTime.now;
  final Dio _dio;
  final KvStore _store;
  final DateTime Function() _now;
  final AppDependencies _legacy = AppDependencies();
  static const _snapshotKey = 'config.bootstrap.snapshot';
  static const _etagKey = 'config.bootstrap.etag';

  Map<String, dynamic>? _snapshot({
    bool requireSource = false,
    String? preferredSource,
  }) {
    final value = _store.getJson(_snapshotKey);
    if (value is! Map<String, dynamic> ||
        value['data'] is! Map<String, dynamic>) {
      return null;
    }
    try {
      final config =
          BootstrapConfig.fromJson(value['data'] as Map<String, dynamic>);
      if (requireSource &&
          !{'firebase', 'laravel'}.contains(config.configSource)) {
        return null;
      }
      if (preferredSource != null &&
          config.configSource != preferredSource) {
        return null;
      }
      return value;
    } catch (_) {
      return null;
    }
  }

  DateTime? get lastValidatedAt {
    final time = _snapshot()?['validated_at'];
    return time is String ? DateTime.tryParse(time)?.toUtc() : null;
  }

  Future<BootstrapConfig> loadCached({
    bool requireSource = false,
    bool preferSnapshot = true,
    String? preferredSource,
  }) async {
    final snapshot = preferSnapshot
        ? _snapshot(
            requireSource: requireSource,
            preferredSource: preferredSource,
          )
        : null;
    if (snapshot != null) {
      return BootstrapConfig.fromJson(snapshot['data'] as Map<String, dynamic>);
    }
    if (requireSource && preferredSource == null) {
      return const BootstrapConfig();
    }
    // First cutover can be offline before Laravel has ever returned a payload.
    final update = _legacy.getUpdateConfiguration();
    final theme = await _legacy.getOccasionalTheme();
    Map<String, dynamic>? catalog;
    try {
      final decoded = jsonDecode(theme);
      if (decoded is Map<String, dynamic>) {
        catalog = OccasionalThemeCatalog.fromJson(decoded).toJson();
      }
    } catch (_) {/* Safe disabled theme if the legacy cache is malformed. */}
    return BootstrapConfig.fromJson({
      'branding': {'app_logo_url': await _legacy.getRAVEN23Logo()},
      'network': {
        'flixquest_api_instances': await _legacy.getRaven23ApiInstances(),
        'flixquest_api_url_v2': await _legacy.getRaven23ApiURL(),
        'tmdb_proxy': await _legacy.getTmdbProxy(),
      },
      'updates': {
        'forced_update': update['forced'],
        'latest_version': update['latestVersion'],
        'latest_build_number': update['latestBuild'],
        'min_build_number': update['minimumBuild'],
        'app_download_url': update['downloadUrl'],
        for (final entry
            in (update['abiDownloadUrls'] as Map<String, String>).entries)
          AppRemoteConfig.abiDownloadUrlKey(entry.key): entry.value,
        'change_log': update['changeLog'],
      },
      if (catalog != null) 'occasional_theme': catalog,
    });
  }

  Map<String, dynamic> _mergeBootstrapData(
    Map<String, dynamic> base,
    Map<String, dynamic> published,
  ) {
    final merged = Map<String, dynamic>.from(base);
    for (final entry in published.entries) {
      final previous = merged[entry.key];
      if (previous is Map && entry.value is Map) {
        merged[entry.key] = _mergeBootstrapData(
          Map<String, dynamic>.from(previous),
          Map<String, dynamic>.from(entry.value as Map),
        );
      } else {
        merged[entry.key] = entry.value;
      }
    }
    return merged;
  }

  Future<BootstrapConfig> refresh({
    bool requireSource = false,
    bool persistLegacy = true,
    String? preferredSource,
  }) async {
    final snapshot = _snapshot(
      requireSource: requireSource,
      preferredSource: preferredSource,
    );
    final etag = snapshot?['etag'];
    try {
      var response = await _fetch(etag is String ? etag : null);
      if (response.statusCode == 304 && snapshot == null) {
        response = await _fetch(null);
      }
      if (response.statusCode == 304 && snapshot != null) {
        await _store.setJson(_snapshotKey,
            {...snapshot, 'validated_at': _now().toUtc().toIso8601String()});
        return BootstrapConfig.fromJson(
            snapshot['data'] as Map<String, dynamic>);
      }
      final envelope = response.data;
      if (response.statusCode != 200 ||
          envelope is! Map<String, dynamic> ||
          envelope['success'] != true ||
          envelope['data'] is! Map<String, dynamic>) {
        throw const FormatException('Invalid bootstrap response');
      }
      final publishedData =
          Map<String, dynamic>.from(envelope['data'] as Map<String, dynamic>);
      final publishedSource = publishedData['config_source'];
      const supportedSources = {'firebase', 'laravel'};
      // Validate the selector on this response, not after merging it with an
      // older snapshot. Otherwise a missing/invalid selector can inherit the
      // previous source while accidentally persisting the invalid response's
      // ETag, making the bad candidate appear validated on the next resume.
      if (publishedSource != null &&
          !supportedSources.contains(publishedSource)) {
        throw const FormatException('Invalid config source');
      }
      if (requireSource && !supportedSources.contains(publishedSource)) {
        throw const FormatException('Missing config source');
      }
      if (preferredSource != null && publishedSource != preferredSource) {
        throw const FormatException('Unexpected config source');
      }

      // Keep the last good snapshot only while the same authority is active.
      // A source change must not carry Firebase-only flags or theme data into
      // Laravel (or vice versa). In Laravel-only builds, use the legacy local
      // settings as the merge base instead of importing an old Firebase cache.
      final cachedBase = snapshot?['data'];
      final sourceChanged = cachedBase is Map<String, dynamic> &&
          publishedSource != null &&
          cachedBase['config_source'] != publishedSource;
      final baseConfig = cachedBase is Map<String, dynamic> && !sourceChanged
          ? Map<String, dynamic>.from(cachedBase)
          : requireSource && preferredSource == null
              ? const BootstrapConfig().toJson()
              : (await loadCached(
                  preferSnapshot: !sourceChanged,
                  preferredSource: preferredSource,
                ))
                  .toJson();
      final data = _mergeBootstrapData(baseConfig, publishedData);
      if (data.containsKey('occasional_theme')) {
        try {
          final theme = data['occasional_theme'];
          if (theme is! Map<String, dynamic>) {
            throw const FormatException('Invalid catalog');
          }
          OccasionalThemeCatalog.fromJson(theme);
        } catch (_) {
          data['occasional_theme'] =
              (await loadCached(requireSource: requireSource))
                  .occasionalTheme
                  .toJson();
        }
      }
      final config = BootstrapConfig.fromJson(data);
      final validator = response.headers.value('etag');
      await _store.setJson(_snapshotKey, {
        'data': data,
        'etag': validator,
        'validated_at': _now().toUtc().toIso8601String(),
      });
      if (validator == null) {
        await _store.remove(_etagKey);
      } else {
        await _store.setString(_etagKey, validator);
      }
      if (persistLegacy) await _persistLegacy(config, data);
      return config;
    } catch (_) {
      return loadCached(requireSource: requireSource);
    }
  }

  Future<Response<dynamic>> _fetch(String? etag) => _dio.get<dynamic>(
        'config/bootstrap',
        options: Options(
          headers: {
            if (etag != null) 'If-None-Match': etag,
            'Cache-Control': 'no-cache'
          },
          validateStatus: (status) => status == 200 || status == 304,
          extra: {'authRequired': false, 'cachePolicy': CachePolicy.noStore},
        ),
      );

  Future<void> _persistLegacy(
      BootstrapConfig config, Map<String, dynamic> raw) async {
    final logo = config.branding.appLogoUrl.trim();
    await _legacy
        .setRAVEN23Url(logo.isNotEmpty ? logo : config.branding.cinemaxLogo);
    await _legacy
        .setRaven23APIInstances(config.network.raven23ApiInstances);
    await _legacy.setRaven23APIUrl(config.network.raven23ApiUrlV2);
    await _legacy.setTmdbProxy(config.network.tmdbProxy);
    await _legacy.setOccasionalTheme(
        jsonEncode(raw['occasional_theme'] ?? {'enabled': false}));
    await _legacy.setUpdateConfiguration(
      forced: config.updates.forcedUpdate,
      latestVersion: config.updates.latestVersion,
      latestBuild: config.updates.latestBuildNumber,
      minimumBuild: config.updates.minBuildNumber,
      downloadUrl: config.updates.appDownloadUrl,
      abiDownloadUrls: {
        for (final abi in AppUpdateService.splitApkAbis)
          if (config.runtimeSettings[AppRemoteConfig.abiDownloadUrlKey(abi)]
              case final String url)
            abi: url,
      },
      changeLog: config.updates.changeLog,
    );
  }
}
