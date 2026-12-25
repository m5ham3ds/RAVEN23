import 'package:shared_preferences/shared_preferences.dart';

import '../../manga/ui/manga_reading_store.dart';

/// Account-owned SharedPreferences keys and portable snapshots. Legacy global
/// values are claimed by only the first account that signs in on this device.
class AccountStateLocalStore {
  static const String mobileSearchLegacyKey = 'recent_searches';
  static const String tvSearchLegacyKey = 'tv_recent_searches';

  static const Map<String, String> _portablePreferenceKeys = {
    'app_language': 'en',
    'adult_mode': 'adultStatus-v2',
    'country': 'US',
    'image_quality': 'w500/',
    'material3': 'materialStatus',
    'theme_mode': 'themeStatusV2',
    'subtitle_language': 'default_subtitle_v3',
    'subtitle_mode': 'subtitle_mode',
    'subtitle_text_style': 'subtitle_text_style',
    'subtitle_size': 'subtitle_font_size',
    'subtitle_foreground': 'subtitle_foreground_color',
    'subtitle_background': 'subtitle_background_color',
    'custom_app_color': 'appCustomColor',
    'preferred_audio_language': 'preferred_vidking_audio_language_v1',
  };

  static String ownerKey(String owner, String key) =>
      'raven23.account_state.${Uri.encodeComponent(owner)}.$key';

  static String _legacyMarker(String owner, String key) =>
      'raven23.account_state.legacy.${Uri.encodeComponent(owner)}.$key';

  static Future<String> resolveLegacyKey(
    SharedPreferences preferences,
    String owner,
    String legacyKey,
  ) async {
    if (!owner.startsWith('user:')) return legacyKey;
    final scoped = ownerKey(owner, legacyKey);
    if (preferences.containsKey(scoped)) return scoped;

    final marker = _legacyMarker(owner, legacyKey);
    final claimedBy = preferences.getString(marker);
    if (claimedBy == null || claimedBy == owner) {
      final value = preferences.get(legacyKey);
      if (value is String) {
        await preferences.setString(scoped, value);
      } else if (value is bool) {
        await preferences.setBool(scoped, value);
      } else if (value is int) {
        await preferences.setInt(scoped, value);
      } else if (value is double) {
        await preferences.setDouble(scoped, value);
      } else if (value is List<String>) {
        await preferences.setStringList(scoped, value);
      }
      await preferences.setString(marker, owner);
    }
    return scoped;
  }

  static String readableKey(
    SharedPreferences preferences,
    String owner,
    String legacyKey,
  ) {
    if (!owner.startsWith('user:')) return legacyKey;
    final scoped = ownerKey(owner, legacyKey);
    if (preferences.containsKey(scoped)) return scoped;
    final marker = _legacyMarker(owner, legacyKey);
    final claimedBy = preferences.getString(marker);
    return claimedBy == null || claimedBy == owner ? legacyKey : scoped;
  }

  Future<List<String>> _readHistory(
    SharedPreferences preferences,
    String owner,
    String legacyKey,
  ) async {
    final key = await resolveLegacyKey(preferences, owner, legacyKey);
    return preferences.getStringList(key) ?? const <String>[];
  }

  Future<Map<String, dynamic>> load(String owner, String collection) async {
    final preferences = await SharedPreferences.getInstance();
    switch (collection) {
      case 'search_history':
        return <String, dynamic>{
          'schema_version': 1,
          'mobile': await _readHistory(preferences, owner, mobileSearchLegacyKey),
          'tv': await _readHistory(preferences, owner, tvSearchLegacyKey),
        };
      case 'manga_state':
        return MangaReadingStore.instance.exportAccountState();
      case 'account_preferences':
        final result = <String, dynamic>{'schema_version': 1};
        for (final entry in _portablePreferenceKeys.entries) {
          final key = await resolveLegacyKey(preferences, owner, entry.value);
          final value = preferences.get(key);
          if (value != null) result[entry.key] = value;
        }
        return result;
      default:
        throw ArgumentError.value(collection, 'collection');
    }
  }

  Future<void> apply(
    String owner,
    String collection,
    Map<String, dynamic> payload,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    switch (collection) {
      case 'search_history':
        final mobile = payload['mobile'];
        final tv = payload['tv'];
        final mobileKey = ownerKey(owner, mobileSearchLegacyKey);
        final tvKey = ownerKey(owner, tvSearchLegacyKey);
        if (mobile is List) {
          await preferences.setStringList(
            mobileKey,
            mobile.whereType<String>().take(100).toList(growable: false),
          );
          await preferences.setString(_legacyMarker(owner, mobileSearchLegacyKey), owner);
        }
        if (tv is List) {
          await preferences.setStringList(
            tvKey,
            tv.whereType<String>().take(100).toList(growable: false),
          );
          await preferences.setString(_legacyMarker(owner, tvSearchLegacyKey), owner);
        }
        return;
      case 'manga_state':
        await MangaReadingStore.instance.applyAccountState(payload);
        return;
      case 'account_preferences':
        for (final entry in _portablePreferenceKeys.entries) {
          if (!payload.containsKey(entry.key)) continue;
          final key = ownerKey(owner, entry.value);
          final value = payload[entry.key];
          if (value is String) {
            await preferences.setString(key, value);
          } else if (value is bool) {
            await preferences.setBool(key, value);
          } else if (value is int) {
            await preferences.setInt(key, value);
          } else if (value is double) {
            await preferences.setDouble(key, value);
          }
          await preferences.setString(_legacyMarker(owner, entry.value), owner);
        }
        return;
      default:
        throw ArgumentError.value(collection, 'collection');
    }
  }

  Map<String, dynamic> merge(
    String collection,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
    Map<String, dynamic>? lastSynced,
  ) {
    if (collection == 'search_history') {
      List<String> union(String key) {
        final values = <String>[];
        final seen = <String>{};
        for (final source in [local[key], remote[key]]) {
          if (source is! List) continue;
          for (final value in source.whereType<String>()) {
            final normalized = value.trim();
            final identity = normalized.toLowerCase();
            if (normalized.isNotEmpty && seen.add(identity)) values.add(normalized);
          }
        }
        return values.take(100).toList(growable: false);
      }
      return <String, dynamic>{
        'schema_version': 1,
        'mobile': union('mobile'),
        'tv': union('tv'),
      };
    }

    if (collection == 'manga_state') {
      final result = <String, dynamic>{
        'schema_version': 1,
      };
      for (final field in [
        'progress',
        'saved_works',
        'reading_statuses',
        'work_preferences',
        'bindings',
      ]) {
        final left = local[field] is Map
            ? Map<String, dynamic>.from(local[field] as Map)
            : <String, dynamic>{};
        final right = remote[field] is Map
            ? Map<String, dynamic>.from(remote[field] as Map)
            : <String, dynamic>{};
        final merged = <String, dynamic>{...left};
        for (final entry in right.entries) {
          final old = merged[entry.key];
          if (old is Map && entry.value is Map) {
            final oldMap = Map<String, dynamic>.from(old);
            final newMap = Map<String, dynamic>.from(entry.value as Map);
            final oldStamp =
                (oldMap['updatedAtUtc'] ?? oldMap['updatedAt'] ?? 0) as num;
            final newStamp =
                (newMap['updatedAtUtc'] ?? newMap['updatedAt'] ?? 0) as num;
            if (newStamp.toInt() > oldStamp.toInt()) merged[entry.key] = newMap;
          } else if (old == null) {
            merged[entry.key] = entry.value;
          }
        }
        result[field] = merged;
      }
      final readerLocal = local['reader_settings'] is Map
          ? Map<String, dynamic>.from(local['reader_settings'] as Map)
          : <String, dynamic>{};
      final readerRemote = remote['reader_settings'] is Map
          ? Map<String, dynamic>.from(remote['reader_settings'] as Map)
          : <String, dynamic>{};
      result['reader_settings'] = <String, dynamic>{...readerRemote, ...readerLocal};
      return result;
    }

    final result = <String, dynamic>{'schema_version': 1};
    final base = lastSynced ?? const <String, dynamic>{};
    final fields = {...remote, ...local}.keys.where((key) => key != 'schema_version');
    for (final field in fields) {
      final localValue = local[field];
      final remoteValue = remote[field];
      final previous = base[field];
      if (localValue == null) {
        if (remoteValue != null) result[field] = remoteValue;
      } else if (remoteValue == null || localValue == previous) {
        result[field] = remoteValue ?? localValue;
      } else if (remoteValue == previous) {
        result[field] = localValue;
      } else {
        result[field] = localValue;
      }
    }
    return result;
  }
}
