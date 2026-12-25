import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../data/sync/library_scope.dart';
import '../../data/sync/sync_runtime.dart';

/// Persistent source-to-catalogue binding for one AniList work.
///
/// A Mihon source result is not the catalogue identity: the AniList id remains
/// the stable work id, while sourceId + mangaUrl identify the concrete chapter
/// provider selected by the reader.
class MangaSourceBinding {
  const MangaSourceBinding({
    required this.anilistId,
    required this.sourceId,
    required this.sourceName,
    required this.mangaUrl,
    required this.mangaTitle,
    this.thumbnailUrl,
    this.updatedAt,
  });

  final int anilistId;
  final int sourceId;
  final String sourceName;
  final String mangaUrl;
  final String mangaTitle;
  final String? thumbnailUrl;
  final int? updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'anilistId': anilistId,
    'sourceId': sourceId,
    'sourceName': sourceName,
    'mangaUrl': mangaUrl,
    'mangaTitle': mangaTitle,
    'thumbnailUrl': thumbnailUrl,
    'updatedAt': updatedAt ?? DateTime.now().millisecondsSinceEpoch,
  };

  factory MangaSourceBinding.fromJson(Map<String, dynamic> json) =>
      MangaSourceBinding(
        anilistId: (json['anilistId'] as num?)?.toInt() ?? 0,
        sourceId: (json['sourceId'] as num?)?.toInt() ?? 0,
        sourceName: '${json['sourceName'] ?? ''}',
        mangaUrl: '${json['mangaUrl'] ?? ''}',
        mangaTitle: '${json['mangaTitle'] ?? ''}',
        thumbnailUrl: json['thumbnailUrl'] as String?,
        updatedAt: (json['updatedAt'] as num?)?.toInt(),
      );
}

class MangaChapterProgress {
  const MangaChapterProgress({
    required this.pageIndex,
    required this.totalPages,
    required this.isRead,
    this.updatedAt,
  });

  final int pageIndex;
  final int totalPages;
  final bool isRead;
  final int? updatedAt;

  double get fraction => totalPages <= 1
      ? (isRead ? 1 : 0)
      : ((pageIndex + 1) / totalPages).clamp(0.0, 1.0).toDouble();

  Map<String, dynamic> toJson() => <String, dynamic>{
    'pageIndex': pageIndex,
    'totalPages': totalPages,
    'isRead': isRead,
    'updatedAt': updatedAt ?? DateTime.now().millisecondsSinceEpoch,
  };

  factory MangaChapterProgress.fromJson(Map<String, dynamic> json) =>
      MangaChapterProgress(
        pageIndex: (json['pageIndex'] as num?)?.toInt() ?? 0,
        totalPages: (json['totalPages'] as num?)?.toInt() ?? 0,
        isRead: json['isRead'] == true,
        updatedAt: (json['updatedAt'] as num?)?.toInt(),
      );
}

/// UI and notification preferences scoped to a single AniList work.
/// Keeping these separate from reader settings prevents a reader preset from
/// accidentally resetting the detail page layout when the work is reopened.
class MangaWorkPreferences {
  const MangaWorkPreferences({
    this.gridView = false,
    this.ascendingInList = true,
    this.scanlator,
    this.selectedTab = 0,
    this.notifyNewChapters = false,
    this.lastKnownChapterCount = 0,
    this.notificationSourceId,
  });

  final bool gridView;
  final bool ascendingInList;
  final String? scanlator;
  final int selectedTab;
  final bool notifyNewChapters;
  final int lastKnownChapterCount;
  final int? notificationSourceId;

  MangaWorkPreferences copyWith({
    bool? gridView,
    bool? ascendingInList,
    String? scanlator,
    bool clearScanlator = false,
    int? selectedTab,
    bool? notifyNewChapters,
    int? lastKnownChapterCount,
    int? notificationSourceId,
    bool clearNotificationSourceId = false,
  }) => MangaWorkPreferences(
    gridView: gridView ?? this.gridView,
    ascendingInList: ascendingInList ?? this.ascendingInList,
    scanlator: clearScanlator ? null : (scanlator ?? this.scanlator),
    selectedTab: selectedTab ?? this.selectedTab,
    notifyNewChapters: notifyNewChapters ?? this.notifyNewChapters,
    lastKnownChapterCount: lastKnownChapterCount ?? this.lastKnownChapterCount,
    notificationSourceId: clearNotificationSourceId
        ? null
        : (notificationSourceId ?? this.notificationSourceId),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'gridView': gridView,
    'ascendingInList': ascendingInList,
    'scanlator': scanlator,
    'selectedTab': selectedTab,
    'notifyNewChapters': notifyNewChapters,
    'lastKnownChapterCount': lastKnownChapterCount,
    'notificationSourceId': notificationSourceId,
  };

  factory MangaWorkPreferences.fromJson(Map<String, dynamic> json) =>
      MangaWorkPreferences(
        gridView: json['gridView'] == true,
        ascendingInList: json['ascendingInList'] != false,
        scanlator: json['scanlator'] is String
            ? (json['scanlator'] as String).trim().isEmpty
                  ? null
                  : json['scanlator'] as String
            : null,
        selectedTab: ((json['selectedTab'] as num?)?.toInt() ?? 0)
            .clamp(0, 3)
            .toInt(),
        notifyNewChapters: json['notifyNewChapters'] == true,
        lastKnownChapterCount:
            (json['lastKnownChapterCount'] as num?)?.toInt() ?? 0,
        notificationSourceId: (json['notificationSourceId'] as num?)?.toInt(),
      );
}

/// SharedPreferences-backed state used by the Manga detail page and reader.
/// Progress is scoped to (AniList work, Mihon source, chapter URL) so identical
/// chapter identifiers from unrelated sources cannot collide.
class MangaReadingStore {
  MangaReadingStore._();

  static final MangaReadingStore instance = MangaReadingStore._();
  static const String _bindingsKey = 'raven.manga.source_bindings.v1';
  static const String _progressKey = 'raven.manga.chapter_progress.v1';
  static const String _readerSettingsKey = 'raven.manga.reader_settings.v1';
  static const String _savedWorksKey = 'raven.manga.saved_works.v1';
  static const String _readingStatusesKey = 'raven.manga.reading_statuses.v1';
  static const String _lastGoodMangaSourceKey =
      'raven.manga.last_good_source.v1';
  static const String _workPreferencesKey = 'raven.manga.work_preferences.v1';
  static const String _pinnedMihonSourcesKey = 'raven.manga.pinned_sources.v1';
  static const String _cloudProgressKey = 'raven.manga.cloud_progress.v1';
  static const String _cloudBindingsKey = 'raven.manga.cloud_bindings.v1';
  Future<void> _writeTail = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final next = _writeTail.then<T>((_) => operation());
    _writeTail = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return next;
  }

  String _ownerKey(String key) {
    // Mihon source bindings, source priority and last-good source are
    // installation-specific. Remaining Manga state belongs to the account.
    if (!LibraryScope.enabled ||
        !LibraryScope.owner.startsWith('user:') ||
        key == _bindingsKey ||
        key == _lastGoodMangaSourceKey ||
        key == _pinnedMihonSourcesKey) {
      return key;
    }
    return '$key.laravel.${Uri.encodeComponent(LibraryScope.owner)}';
  }

  Future<String> _resolvedKey(String key) async {
    final scoped = _ownerKey(key);
    if (scoped == key) return key;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(scoped)) return scoped;

    // Preserve the legacy value as a recovery copy after the first account
    // claims it on this installation.
    final marker = 'raven.manga.legacy_claimed.${Uri.encodeComponent(key)}';
    final claimedBy = prefs.getString(marker);
    if (claimedBy == null || claimedBy == LibraryScope.owner) {
      final legacy = prefs.getString(key);
      if (legacy != null) await prefs.setString(scoped, legacy);
      await prefs.setString(marker, LibraryScope.owner);
    }
    return scoped;
  }

  Future<Map<String, dynamic>> _readMap(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final resolved = await _resolvedKey(key);
    final raw = prefs.getString(resolved);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _writeMap(String key, Map<String, dynamic> values) async {
    final prefs = await SharedPreferences.getInstance();
    final resolved = await _resolvedKey(key);
    await prefs.setString(resolved, jsonEncode(values));
    if (_ownerKey(key) != key) SyncRuntime.accountStateChanged();
  }

  int _nowUtcMs() => LibraryScope.nowUtcMs();

  String _portableUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null) return '';
    // Preserve a relative path exactly (including its leading slash) while
    // dropping query and fragment data that may contain provider credentials.
    if (!uri.hasScheme && !uri.hasAuthority) return uri.path;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
    ).toString();
  }

  String _portableProgressId(
    int anilistId,
    String sourceName,
    String chapterUrl,
  ) =>
      '$anilistId::${Uri.encodeComponent(sourceName.trim())}::$chapterUrl';

  Map<String, dynamic> _mergeTimestamped(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final merged = <String, dynamic>{...local};
    for (final entry in remote.entries) {
      final old = merged[entry.key];
      if (old is Map && entry.value is Map) {
        final oldMap = Map<String, dynamic>.from(old);
        final newMap = Map<String, dynamic>.from(entry.value as Map);
        final oldStamp =
            (oldMap['updatedAtUtc'] ?? oldMap['updatedAt'] ?? 0) as num;
        final newStamp =
            (newMap['updatedAtUtc'] ?? newMap['updatedAt'] ?? 0) as num;
        if (newStamp.toInt() >= oldStamp.toInt()) {
          merged[entry.key] = newMap;
        }
      } else if (old == null) {
        merged[entry.key] = entry.value;
      }
    }
    return merged;
  }

  Future<Map<String, dynamic>> exportAccountState() async {
    await _writeTail;
    final bindings = await _readMap(_bindingsKey);
    final rawProgress = await _readMap(_progressKey);
    final cloudProgress = await _readMap(_cloudProgressKey);
    final progress = <String, dynamic>{...cloudProgress};

    for (final entry in rawProgress.entries) {
      if (entry.value is! Map) continue;
      final first = entry.key.indexOf('::');
      final second = first < 0 ? -1 : entry.key.indexOf('::', first + 2);
      if (first < 1 || second < 0) continue;
      final anilistId = entry.key.substring(0, first);
      final chapterUrl = _portableUrl(entry.key.substring(second + 2));
      if (chapterUrl.isEmpty) continue;

      final binding = bindings[anilistId];
      final sourceName =
          binding is Map ? (binding['sourceName'] as String? ?? '') : '';
      final value = Map<String, dynamic>.from(entry.value as Map)
        ..['anilistId'] = int.tryParse(anilistId)
        ..['chapterUrl'] = chapterUrl
        ..['sourceName'] = sourceName;
      value.removeWhere((key, value) {
        final normalized = key.toLowerCase();
        return normalized == 'sourceid' ||
            normalized == 'localpath' ||
            normalized == 'filepath' ||
            normalized == 'path';
      });

      final stableKey = _portableProgressId(
        int.tryParse(anilistId) ?? 0,
        sourceName,
        chapterUrl,
      );
      final previous = progress[stableKey];
      final oldStamp = previous is Map
          ? ((previous['updatedAt'] ?? previous['updatedAtUtc'] ?? 0) as num)
                .toInt()
          : 0;
      final newStamp =
          ((value['updatedAt'] ?? value['updatedAtUtc'] ?? 0) as num).toInt();
      if (newStamp >= oldStamp) progress[stableKey] = value;
    }

    final savedRaw = await _readMap(_savedWorksKey);
    final saved = <String, dynamic>{};
    for (final entry in savedRaw.entries) {
      final value = entry.value;
      saved[entry.key] = value is Map
          ? Map<String, dynamic>.from(value)
          : <String, dynamic>{
              'saved': value == true,
              'updatedAtUtc': _nowUtcMs(),
            };
    }

    final statusRaw = await _readMap(_readingStatusesKey);
    final statuses = <String, dynamic>{};
    for (final entry in statusRaw.entries) {
      final value = entry.value;
      statuses[entry.key] = value is Map
          ? Map<String, dynamic>.from(value)
          : <String, dynamic>{
              'status': value,
              'updatedAtUtc': _nowUtcMs(),
            };
    }

    final workRaw = await _readMap(_workPreferencesKey);
    final workPreferences = <String, dynamic>{};
    for (final entry in workRaw.entries) {
      if (entry.value is! Map) continue;
      final wrapper = Map<String, dynamic>.from(entry.value as Map);
      final rawValue = wrapper['value'];
      final Map<String, dynamic> settings;
      if (rawValue is Map) {
        settings = Map<String, dynamic>.from(rawValue);
      } else {
        settings = Map<String, dynamic>.from(wrapper)
          ..remove('updatedAtUtc');
      }
      settings.remove('notificationSourceId');
      workPreferences[entry.key] = <String, dynamic>{
        'value': settings,
        'updatedAtUtc':
            (wrapper['updatedAtUtc'] as num?)?.toInt() ?? _nowUtcMs(),
      };
    }

    final portableBindings = <String, dynamic>{};
    for (final entry in bindings.entries) {
      if (entry.value is! Map) continue;
      final binding = Map<String, dynamic>.from(entry.value as Map);
      portableBindings[entry.key] = <String, dynamic>{
        'sourceName': binding['sourceName'],
        'mangaTitle': binding['mangaTitle'],
        'mangaUrl': _portableUrl((binding['mangaUrl'] as String?) ?? ''),
        'thumbnailUrl':
            _portableUrl((binding['thumbnailUrl'] as String?) ?? ''),
        'updatedAtUtc':
            (binding['updatedAt'] as num?)?.toInt() ?? _nowUtcMs(),
      };
    }

    final reader = await _readMap(_readerSettingsKey);
    reader.removeWhere((key, value) {
      final normalized = key.toLowerCase();
      return normalized.contains('path') ||
          normalized.contains('token') ||
          normalized.contains('secret') ||
          normalized.contains('sourceid') ||
          normalized.contains('password') ||
          normalized.contains('cookie');
    });

    return <String, dynamic>{
      'schema_version': 1,
      'progress': progress,
      'saved_works': saved,
      'reading_statuses': statuses,
      'work_preferences': workPreferences,
      'bindings': portableBindings,
      'reader_settings': reader,
    };
  }

  Future<void> applyAccountState(Map<String, dynamic> remote) =>
      _serialized(() async {
        final rawProgress = remote['progress'];
        if (rawProgress is Map) {
          final local = await _readMap(_cloudProgressKey);
          await _writeMap(
            _cloudProgressKey,
            _mergeTimestamped(
              local,
              Map<String, dynamic>.from(rawProgress),
            ),
          );
        }

        for (final entry in <String, String>{
          'saved_works': _savedWorksKey,
          'reading_statuses': _readingStatusesKey,
          'work_preferences': _workPreferencesKey,
        }.entries) {
          final raw = remote[entry.key];
          if (raw is Map) {
            final local = await _readMap(entry.value);
            await _writeMap(
              entry.value,
              _mergeTimestamped(local, Map<String, dynamic>.from(raw)),
            );
          }
        }

        final reader = remote['reader_settings'];
        if (reader is Map) {
          final local = await _readMap(_readerSettingsKey);
          await _writeMap(
            _readerSettingsKey,
            <String, dynamic>{
              ...Map<String, dynamic>.from(reader),
              ...local,
            },
          );
        }

        final bindings = remote['bindings'];
        if (bindings is Map) {
          final local = await _readMap(_cloudBindingsKey);
          await _writeMap(
            _cloudBindingsKey,
            _mergeTimestamped(local, Map<String, dynamic>.from(bindings)),
          );
        }
      });

  Future<MangaSourceBinding?> bindingFor(int anilistId) async {
    final values = await _readMap(_bindingsKey);
    final raw = values['$anilistId'];
    if (raw is! Map) return null;
    final binding = MangaSourceBinding.fromJson(Map<String, dynamic>.from(raw));
    if (binding.sourceId <= 0 || binding.mangaUrl.isEmpty) return null;
    return binding;
  }

  /// Portable cross-device binding hint. It deliberately contains no Mihon
  /// numeric source ID; the receiving installation resolves the name against
  /// its own installed-source catalogue and still requires an exact title hit.
  Future<Map<String, dynamic>?> portableBindingHintFor(int anilistId) async {
    final values = await _readMap(_cloudBindingsKey);
    final raw = values['$anilistId'];
    if (raw is! Map) return null;
    final hint = Map<String, dynamic>.from(raw);
    final sourceName = (hint['sourceName'] as String? ?? '').trim();
    final mangaUrl = (hint['mangaUrl'] as String? ?? '').trim();
    if (sourceName.isEmpty || mangaUrl.isEmpty) return null;
    return Map<String, dynamic>.unmodifiable(hint);
  }

  Future<void> saveBinding(MangaSourceBinding binding) => _serialized(() async {
    final values = await _readMap(_bindingsKey);
    values['${binding.anilistId}'] = binding.toJson();
    await _writeMap(_bindingsKey, values);

    final cloud = await _readMap(_cloudBindingsKey);
    cloud['${binding.anilistId}'] = <String, dynamic>{
      'sourceName': binding.sourceName.trim(),
      'mangaTitle': binding.mangaTitle.trim(),
      'mangaUrl': _portableUrl(binding.mangaUrl),
      'thumbnailUrl': _portableUrl(binding.thumbnailUrl ?? ''),
      'updatedAtUtc': binding.updatedAt ?? _nowUtcMs(),
    };
    await _writeMap(_cloudBindingsKey, cloud);
  });

  Future<void> removeBinding(int anilistId) => _serialized(() async {
    final values = await _readMap(_bindingsKey);
    values.remove('$anilistId');
    await _writeMap(_bindingsKey, values);

    final cloud = await _readMap(_cloudBindingsKey);
    cloud.remove('$anilistId');
    await _writeMap(_cloudBindingsKey, cloud);
  });

  /// Last successfully used manga source. New unbound works try it first,
  /// then continue through every other installed source if no exact title
  /// alias match is found. Existing per-work bindings remain authoritative.
  Future<int?> lastGoodMangaSourceId() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getInt(_lastGoodMangaSourceKey);
    return value != null && value > 0 ? value : null;
  }

  Future<void> rememberLastGoodMangaSourceId(int sourceId) =>
      _serialized(() async {
        if (sourceId <= 0) return;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_lastGoodMangaSourceKey, sourceId);
      });

  /// Forget the remembered provider so the next manga work performs a fresh
  /// ordered source sweep. This is the explicit "Auto Resolve" action in the
  /// source picker; ordinary title pins remain independent of this preference.
  Future<void> clearLastGoodMangaSourceId() => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_lastGoodMangaSourceKey);
  });

  String _progressId(int anilistId, int sourceId, String chapterUrl) =>
      '$anilistId::$sourceId::$chapterUrl';

  Future<Map<String, MangaChapterProgress>> progressForWork(
    int anilistId,
    int sourceId,
  ) async {
    final values = await _readMap(_progressKey);
    final cloud = await _readMap(_cloudProgressKey);
    final result = <String, MangaChapterProgress>{};
    final prefix = '$anilistId::$sourceId::';
    for (final entry in values.entries) {
      if (!entry.key.startsWith(prefix) || entry.value is! Map) continue;
      result[entry.key.substring(prefix.length)] =
          MangaChapterProgress.fromJson(
        Map<String, dynamic>.from(entry.value as Map),
      );
    }

    // A source-independent cloud snapshot can only be applied to the source
    // with the same stable name. Numeric Mihon IDs are device-local and are
    // deliberately never part of the portable identity.
    final binding = await bindingFor(anilistId);
    final sourceName = binding?.sourceName.trim() ?? '';
    if (sourceName.isEmpty) return result;

    for (final entry in cloud.entries) {
      if (!entry.key.startsWith('$anilistId::') || entry.value is! Map) {
        continue;
      }
      final raw = Map<String, dynamic>.from(entry.value as Map);
      if ((raw['sourceName'] as String? ?? '').trim() != sourceName) continue;
      final chapterUrl = raw['chapterUrl'];
      if (chapterUrl is! String || chapterUrl.isEmpty) continue;
      final candidate = MangaChapterProgress.fromJson(raw);
      final existing = result[chapterUrl];
      if (existing == null ||
          (candidate.updatedAt ?? 0) >= (existing.updatedAt ?? 0)) {
        result[chapterUrl] = candidate;
      }
    }
    return result;
  }

  Future<MangaChapterProgress?> progressForChapter(
    int anilistId,
    int sourceId,
    String chapterUrl,
  ) async {
    final values = await _readMap(_progressKey);
    final raw = values[_progressId(anilistId, sourceId, chapterUrl)];
    final local = raw is Map
        ? MangaChapterProgress.fromJson(Map<String, dynamic>.from(raw))
        : null;

    final binding = await bindingFor(anilistId);
    final sourceName = binding?.sourceName.trim() ?? '';
    if (sourceName.isEmpty) return local;

    final cloud = await _readMap(_cloudProgressKey);
    final safeChapterUrl = _portableUrl(chapterUrl);
    final stableKey = _portableProgressId(
      anilistId,
      sourceName,
      safeChapterUrl,
    );
    final stable = cloud[stableKey];
    final remote = stable is Map &&
            (stable['sourceName'] as String? ?? '').trim() == sourceName
        ? MangaChapterProgress.fromJson(Map<String, dynamic>.from(stable))
        : null;
    if (local == null) return remote;
    if (remote == null) return local;
    return (remote.updatedAt ?? 0) >= (local.updatedAt ?? 0)
        ? remote
        : local;
  }

  Future<void> saveProgress({
    required int anilistId,
    required int sourceId,
    required String chapterUrl,
    required int pageIndex,
    required int totalPages,
    bool? isRead,
  }) => _serialized(() async {
    final values = await _readMap(_progressKey);
    final id = _progressId(anilistId, sourceId, chapterUrl);
    final previous = values[id] is Map
        ? MangaChapterProgress.fromJson(
            Map<String, dynamic>.from(values[id] as Map),
          )
        : null;
    final stamp = _nowUtcMs();
    final next = MangaChapterProgress(
      pageIndex: pageIndex
          .clamp(0, totalPages > 0 ? totalPages - 1 : 0)
          .toInt(),
      totalPages: totalPages,
      isRead: isRead ?? previous?.isRead ?? false,
      updatedAt: stamp,
    ).toJson();
    values[id] = next;
    await _writeMap(_progressKey, values);

    final safeChapterUrl = _portableUrl(chapterUrl);
    if (safeChapterUrl.isNotEmpty) {
      final bindings = await _readMap(_bindingsKey);
      final binding = bindings['$anilistId'];
      final sourceName =
          binding is Map ? (binding['sourceName'] as String? ?? '').trim() : '';
      final cloud = await _readMap(_cloudProgressKey);
      cloud[_portableProgressId(anilistId, sourceName, safeChapterUrl)] =
          <String, dynamic>{
            ...next,
            'anilistId': anilistId,
            'chapterUrl': safeChapterUrl,
            'sourceName': sourceName,
          };
      await _writeMap(_cloudProgressKey, cloud);
    }
  });

  Future<void> setRead({
    required int anilistId,
    required int sourceId,
    required String chapterUrl,
    required bool isRead,
  }) => _serialized(() async {
    final values = await _readMap(_progressKey);
    final id = _progressId(anilistId, sourceId, chapterUrl);
    final previous = values[id] is Map
        ? MangaChapterProgress.fromJson(
            Map<String, dynamic>.from(values[id] as Map),
          )
        : null;
    final stamp = _nowUtcMs();
    final next = MangaChapterProgress(
      pageIndex: isRead ? (previous?.pageIndex ?? 0) : 0,
      totalPages: previous?.totalPages ?? 0,
      isRead: isRead,
      updatedAt: stamp,
    ).toJson();
    values[id] = next;
    await _writeMap(_progressKey, values);

    final safeChapterUrl = _portableUrl(chapterUrl);
    if (safeChapterUrl.isNotEmpty) {
      final bindings = await _readMap(_bindingsKey);
      final binding = bindings['$anilistId'];
      final sourceName =
          binding is Map ? (binding['sourceName'] as String? ?? '').trim() : '';
      final cloud = await _readMap(_cloudProgressKey);
      cloud[_portableProgressId(anilistId, sourceName, safeChapterUrl)] =
          <String, dynamic>{
            ...next,
            'anilistId': anilistId,
            'chapterUrl': safeChapterUrl,
            'sourceName': sourceName,
          };
      await _writeMap(_cloudProgressKey, cloud);
    }
  });

  Future<bool> isSaved(int anilistId) async {
    final values = await _readMap(_savedWorksKey);
    final raw = values['$anilistId'];
    return raw == true || (raw is Map && raw['saved'] == true);
  }

  /// Toggles the local Manga library entry and returns its new saved state.
  Future<bool> toggleSaved(int anilistId) => _serialized(() async {
    final values = await _readMap(_savedWorksKey);
    final key = '$anilistId';
    final raw = values[key];
    final saved = raw == true || (raw is Map && raw['saved'] == true);
    values[key] = <String, dynamic>{
      'saved': !saved,
      'updatedAtUtc': _nowUtcMs(),
    };
    await _writeMap(_savedWorksKey, values);
    return !saved;
  });

  Future<String> readingStatusFor(int anilistId) async {
    final values = await _readMap(_readingStatusesKey);
    final raw = values['$anilistId'];
    final status = raw is Map ? raw['status'] : raw;
    return status is String && status.isNotEmpty ? status : 'PLANNING';
  }

  Future<void> saveReadingStatus(int anilistId, String status) =>
      _serialized(() async {
        final values = await _readMap(_readingStatusesKey);
        values['$anilistId'] = <String, dynamic>{
          'status': status,
          'updatedAtUtc': _nowUtcMs(),
        };
        await _writeMap(_readingStatusesKey, values);
      });

  Future<MangaWorkPreferences> workPreferencesFor(int anilistId) async {
    // A route may be reopened immediately after dispose queued its final save.
    // Wait for queued writes before restoring preferences to avoid a stale read.
    await _writeTail;
    final values = await _readMap(_workPreferencesKey);
    final raw = values['$anilistId'];
    if (raw is! Map) return const MangaWorkPreferences();
    final wrapper = Map<String, dynamic>.from(raw);
    final value = wrapper['value'];
    final settings = value is Map
        ? Map<String, dynamic>.from(value)
        : wrapper;
    return MangaWorkPreferences.fromJson(settings);
  }

  /// Atomically merges a preference change with the latest stored value.
  /// This prevents a chapter refresh (which only changes the notification
  /// baseline) from overwriting a grid/order/tab choice made while it was in
  /// flight, and vice versa.
  Future<MangaWorkPreferences> updateWorkPreferences(
    int anilistId,
    MangaWorkPreferences Function(MangaWorkPreferences current) update,
  ) => _serialized(() async {
    final values = await _readMap(_workPreferencesKey);
    final raw = values['$anilistId'];
    final wrapper = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    final stored = wrapper['value'] is Map
        ? Map<String, dynamic>.from(wrapper['value'] as Map)
        : wrapper;
    final current = stored.isNotEmpty
        ? MangaWorkPreferences.fromJson(stored)
        : const MangaWorkPreferences();
    final next = update(current);
    // Keep notificationSourceId for this device's local scheduler. It is
    // excluded from the portable account snapshot by exportAccountState().
    values['$anilistId'] = <String, dynamic>{
      'value': next.toJson(),
      'updatedAtUtc': _nowUtcMs(),
    };
    await _writeMap(_workPreferencesKey, values);
    return next;
  });

  Future<void> saveWorkPreferences(
    int anilistId,
    MangaWorkPreferences preferences,
  ) async {
    await updateWorkPreferences(anilistId, (_) => preferences);
  }

  Future<List<int>> pinnedMihonSourceOrder() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_pinnedMihonSourcesKey) ?? const <String>[];
    final result = <int>[];
    final seen = <int>{};
    for (final item in raw) {
      final id = int.tryParse(item);
      if (id != null && id > 0 && seen.add(id)) result.add(id);
    }
    return result;
  }

  Future<Set<int>> pinnedMihonSourceIds() async =>
      (await pinnedMihonSourceOrder()).toSet();

  /// Toggle a source's pinned state; most recently pinned sources stay first.
  /// Returns true when the source is now pinned.
  Future<bool> togglePinnedMihonSource(int sourceId) => _serialized(() async {
    if (sourceId <= 0) return false;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_pinnedMihonSourcesKey) ?? const <String>[];
    final ids = <int>[];
    final seen = <int>{};
    for (final item in raw) {
      final id = int.tryParse(item);
      if (id != null && id > 0 && seen.add(id)) ids.add(id);
    }
    final pinned = !seen.contains(sourceId);
    if (pinned) {
      ids.insert(0, sourceId);
    } else {
      ids.remove(sourceId);
    }
    await prefs.setStringList(
      _pinnedMihonSourcesKey,
      ids.map((id) => id.toString()).toList(growable: false),
    );
    return pinned;
  });

  Future<Map<String, dynamic>> readerSettings() => _readMap(_readerSettingsKey);

  Future<void> saveReaderSettings(Map<String, dynamic> settings) =>
      _serialized(() => _writeMap(_readerSettingsKey, settings));
}
