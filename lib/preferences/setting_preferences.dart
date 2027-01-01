// ignore_for_file: constant_identifier_names
import 'package:raven23/constants/app_constants.dart';
import 'package:raven23/models/app_mode.dart';
import 'package:raven23/models/default_home.dart';

import '../functions/subtitle_style.dart';
import '../data/sync/account_state_local_store.dart';
import '../data/sync/library_scope.dart';
import '../data/sync/sync_runtime.dart';

class SettingsPreferences {

  Future<String> _accountKey(String key) =>
      AccountStateLocalStore.resolveLegacyKey(
        sharedPrefsSingleton,
        LibraryScope.owner,
        key,
      );

  Future<void> _saveAccountString(String key, String value) async {
    final resolved = await _accountKey(key);
    await sharedPrefsSingleton.setString(resolved, value);
    SyncRuntime.accountStateChanged();
  }

  Future<void> _saveAccountBool(String key, bool value) async {
    final resolved = await _accountKey(key);
    await sharedPrefsSingleton.setBool(resolved, value);
    SyncRuntime.accountStateChanged();
  }

  Future<void> _saveAccountInt(String key, int value) async {
    final resolved = await _accountKey(key);
    await sharedPrefsSingleton.setInt(resolved, value);
    SyncRuntime.accountStateChanged();
  }

  Future<void> _saveAccountDouble(String key, double value) async {
    final resolved = await _accountKey(key);
    await sharedPrefsSingleton.setDouble(resolved, value);
    SyncRuntime.accountStateChanged();
  }

  static const APP_MODE = 'app_mode';

  Future<void> setAppMode(AppMode mode) async {
    await sharedPrefsSingleton.setString(APP_MODE, mode.id);
  }

  Future<AppMode> getAppMode() async =>
      AppMode.fromId(sharedPrefsSingleton.getString(APP_MODE));

  static const ADULT_MODE_STATUS = 'adultStatus-v2';

  Future<void> setAdultMode(bool value) async {
    await _saveAccountBool(ADULT_MODE_STATUS, value);
  }

  Future<bool> getAdultMode() async {
    final key = await _accountKey(ADULT_MODE_STATUS);
    return sharedPrefsSingleton.getBool(key) ?? false;
  }

  static const COUNTRY_STATUS = 'US';

  Future<void> setCountryName(String countryName) async {
    await _saveAccountString(COUNTRY_STATUS, countryName);
  }

  Future<String> getCountryName() async {
    final key = await _accountKey(COUNTRY_STATUS);
    return sharedPrefsSingleton.getString(key) ?? 'US';
  }

  setDefaultHome(DefaultHome value) async {
    await value.save(sharedPrefsSingleton);
  }

  Future<DefaultHome> getDefaultHome() async =>
      DefaultHome.load(sharedPrefsSingleton);

  static const IMAGE_QUALITY_STATUS = 'w500/';
  Future<void> setImageQuality(String imageQuality) async {
    await _saveAccountString(IMAGE_QUALITY_STATUS, imageQuality);
  }

  Future<String> getImageQuality() async {
    final key = await _accountKey(IMAGE_QUALITY_STATUS);
    return sharedPrefsSingleton.getString(key) ?? 'w500/';
  }

  static const MATERIAL3_MODE_STATUS = 'materialStatus';

  Future<void> setMaterial3Mode(bool value) async {
    await _saveAccountBool(MATERIAL3_MODE_STATUS, value);
  }

  Future<bool> getMaterial3Mode() async {
    final key = await _accountKey(MATERIAL3_MODE_STATUS);
    return sharedPrefsSingleton.getBool(key) ?? false;
  }

  static const THEME_MODE_STATUS = 'themeStatusV2';

  Future<void> setThemeMode(String value) async {
    await _saveAccountString(THEME_MODE_STATUS, value);
  }

  Future<String> getThemeMode() async {
    final key = await _accountKey(THEME_MODE_STATUS);
    return sharedPrefsSingleton.getString(key) ?? 'amoled';
  }

  static const SEEK_PREFERENCE = 'seek';
  Future<void> setSeekDuration(int seekDuration) async {
    await sharedPrefsSingleton.setInt(SEEK_PREFERENCE, seekDuration);
  }

  Future<int> getSeekDuraion() async {
    return sharedPrefsSingleton.getInt(SEEK_PREFERENCE) ?? 5;
  }

  // 0 turns holding that edge of the player off.
  static const FAST_HOLD_SPEED = 'fast_hold_speed';
  setFastHoldSpeed(double speed) async {
    sharedPrefsSingleton.setDouble(FAST_HOLD_SPEED, speed);
  }

  Future<double> getFastHoldSpeed() async {
    return sharedPrefsSingleton.getDouble(FAST_HOLD_SPEED) ?? 2;
  }

  static const SLOW_HOLD_SPEED = 'slow_hold_speed';
  setSlowHoldSpeed(double speed) async {
    sharedPrefsSingleton.setDouble(SLOW_HOLD_SPEED, speed);
  }

  Future<double> getSlowHoldSpeed() async {
    return sharedPrefsSingleton.getDouble(SLOW_HOLD_SPEED) ?? .5;
  }

  // static const MIN_BUFFER_PREFERENCE = 'min_buffer';
  // setMinBufferDuration(int bufferDuration) async {
  //
  //   sharedPrefsSingleton.setInt(MIN_BUFFER_PREFERENCE, bufferDuration);
  // }

  // Future<int> getMinBuffer() async {
  //
  //   return sharedPrefsSingleton.getInt(MIN_BUFFER_PREFERENCE) ?? 120000;
  // }

  static const MAX_BUFFER_PREFERENCE = 'max_buffer';
  setMaxBufferDuration(int bufferDuration) async {
    sharedPrefsSingleton.setInt(MAX_BUFFER_PREFERENCE, bufferDuration);
  }

  Future<int> getMaxBuffer() async {
    return (sharedPrefsSingleton.getInt(MAX_BUFFER_PREFERENCE) ?? 120000).clamp(
      15000,
      180000,
    );
  }

  static const DEFAULT_VIDEO_QUALITY = 'video_quality';
  Future<void> setDefaultVideoQuality(int videoQuality) async {
    await _saveAccountInt(DEFAULT_VIDEO_QUALITY, videoQuality);
  }

  Future<int> getDefaultVideoQuality() async {
    final key = await _accountKey(DEFAULT_VIDEO_QUALITY);
    return sharedPrefsSingleton.getInt(key) ?? 0;
  }

  /// Independent VidKing Direct audio preference. An empty value means Auto.
  static const PREFERRED_VIDKING_AUDIO_LANGUAGE =
      'preferred_vidking_audio_language_v1';

  Future<void> setPreferredVidkingAudioLanguage(String language) async {
    await _saveAccountString(
      PREFERRED_VIDKING_AUDIO_LANGUAGE,
      language.trim().toLowerCase(),
    );
  }

  Future<String> getPreferredVidkingAudioLanguage() async {
    final key = await _accountKey(PREFERRED_VIDKING_AUDIO_LANGUAGE);
    return (sharedPrefsSingleton.getString(key) ?? '').trim().toLowerCase();
  }

  static const DEFAULT_SUBTITLE = 'default_subtitle_v2';
  static const DEFAULT_SUBTITLE_V3 = 'default_subtitle_v3';

  Future<void> setDefaultSubtitle(String language) async {
    final value = language.trim().toLowerCase();
    await _saveAccountString(DEFAULT_SUBTITLE_V3, value);
    final oldKey = await _accountKey(DEFAULT_SUBTITLE);
    await sharedPrefsSingleton.setString(oldKey, value);
  }

  Future<String> getSubLanguage() async {
    final currentKey = await _accountKey(DEFAULT_SUBTITLE_V3);
    final current = sharedPrefsSingleton.getString(currentKey);
    if (current != null) {
      return current.trim().toLowerCase();
    }

    // One-time migration: the previous hard-coded default was English. Move
    // users who only inherited that default to Arabic, while preserving any
    // language they explicitly chose (French, Italian, etc.).
    final previousKey = await _accountKey(DEFAULT_SUBTITLE);
    final previous = sharedPrefsSingleton.getString(previousKey);
    final migrated =
        previous == null ||
            previous.trim().isEmpty ||
            previous.trim().toLowerCase() == 'en'
        ? 'ar'
        : previous.trim().toLowerCase();
    await _saveAccountString(DEFAULT_SUBTITLE_V3, migrated);
    final oldKey = await _accountKey(DEFAULT_SUBTITLE);
    await sharedPrefsSingleton.setString(oldKey, migrated);
    return migrated;
  }

  static const DEFAULT_FULL_SCREEN = 'default_full_screen';
  setDefaultFullScreen(bool mode) async {
    sharedPrefsSingleton.setBool(DEFAULT_FULL_SCREEN, mode);
  }

  Future<bool> autoFullScreen() async {
    return sharedPrefsSingleton.getBool(DEFAULT_FULL_SCREEN) ?? true;
  }

  static const SUBTITLE_FOREGROUND_COLOR = 'subtitle_foreground_color';
  Future<void> setSubtitleForeground(String color) async {
    await _saveAccountString(SUBTITLE_FOREGROUND_COLOR, color);
  }

  Future<String> subtitleForeground() async {
    final key = await _accountKey(SUBTITLE_FOREGROUND_COLOR);
    return sharedPrefsSingleton.getString(key) ??
        serializeSubtitleColor(defaultSubtitleForegroundColor);
  }

  static const SUBTITLE_BACKGROUND_COLOR = 'subtitle_background_color';
  Future<void> setSubtitleBackground(String color) async {
    await _saveAccountString(SUBTITLE_BACKGROUND_COLOR, color);
  }

  Future<String> subtitleBackground() async {
    final key = await _accountKey(SUBTITLE_BACKGROUND_COLOR);
    return sharedPrefsSingleton.getString(key) ??
        serializeSubtitleColor(defaultSubtitleBackgroundColor);
  }

  static const SUBTITLE_FONT_SIZE = 'subtitle_font_size';
  Future<void> setSubtitleFont(int size) async {
    await _saveAccountInt(SUBTITLE_FONT_SIZE, size);
  }

  Future<int> subtitleFont() async {
    final key = await _accountKey(SUBTITLE_FONT_SIZE);
    return sharedPrefsSingleton.getInt(key) ?? defaultSubtitleFontSize;
  }

  static const SUBTITLE_STROKE_ENABLED = 'subtitle_stroke_enabled';
  static const SUBTITLE_STROKE_COLOR = 'subtitle_stroke_color';
  static const SUBTITLE_STROKE_SIZE = 'subtitle_stroke_size';

  Future<void> setSubtitleStrokeEnabled(bool value) async {
    await _saveAccountBool(SUBTITLE_STROKE_ENABLED, value);
  }

  Future<bool> subtitleStrokeEnabled() async {
    final key = await _accountKey(SUBTITLE_STROKE_ENABLED);
    return sharedPrefsSingleton.getBool(key) ?? defaultSubtitleStrokeEnabled;
  }

  Future<void> setSubtitleStrokeColor(String color) async {
    final normalized = serializeSubtitleColor(
      parseStoredSubtitleColor(color, fallback: defaultSubtitleStrokeColor),
    );
    await _saveAccountString(SUBTITLE_STROKE_COLOR, normalized);
  }

  Future<String> subtitleStrokeColor() async {
    final key = await _accountKey(SUBTITLE_STROKE_COLOR);
    return serializeSubtitleColor(
      parseStoredSubtitleColor(
        sharedPrefsSingleton.getString(key) ??
            serializeSubtitleColor(defaultSubtitleStrokeColor),
        fallback: defaultSubtitleStrokeColor,
      ),
    );
  }

  Future<void> setSubtitleStrokeSize(double size) async {
    await _saveAccountDouble(
      SUBTITLE_STROKE_SIZE,
      normalizeSubtitleStrokeSize(size),
    );
  }

  Future<double> subtitleStrokeSize() async {
    final key = await _accountKey(SUBTITLE_STROKE_SIZE);
    return normalizeSubtitleStrokeSize(
      sharedPrefsSingleton.getDouble(key) ?? defaultSubtitleStrokeSize,
    );
  }

  static const SUBTITLE_MODE = 'subtitle_mode';
  static const PLAYER_SUBTITLE_DEFAULTS_VERSION =
      'player_subtitle_defaults_version';
  static const PLAYER_SUBTITLE_FONT_SIZE_DEFAULTS_VERSION =
      'player_subtitle_font_size_defaults_version';

  /// Applies the new RAVEN23 subtitle defaults once for pre-release installs.
  /// Later user changes are preserved because the version marker is persisted.
  Future<void> applyPlayerSubtitleDefaultsIfNeeded() async {
    final currentVersion =
        sharedPrefsSingleton.getInt(PLAYER_SUBTITLE_DEFAULTS_VERSION) ?? 0;
    if (currentVersion < 2) {
      await sharedPrefsSingleton.setInt(
        SUBTITLE_FONT_SIZE,
        defaultSubtitleFontSize,
      );
      await sharedPrefsSingleton.setString(
        SUBTITLE_FOREGROUND_COLOR,
        serializeSubtitleColor(defaultSubtitleForegroundColor),
      );
      await sharedPrefsSingleton.setString(
        SUBTITLE_BACKGROUND_COLOR,
        serializeSubtitleColor(defaultSubtitleBackgroundColor),
      );
      await sharedPrefsSingleton.setString(
        SUBTITLE_TEXT_STYLE,
        defaultSubtitleTextStyle,
      );
      await sharedPrefsSingleton.setBool(SUBTITLE_MODE, false);
      await setDefaultSubtitle('ar');
      await sharedPrefsSingleton.setInt(PLAYER_SUBTITLE_DEFAULTS_VERSION, 2);
    }

    // Earlier releases persisted the inherited default size (12), making it
    // indistinguishable from a normal stored preference. Migrate that old
    // default once, but do not alter other user-selected text sizes.
    final sizeVersionKey = await _accountKey(
      PLAYER_SUBTITLE_FONT_SIZE_DEFAULTS_VERSION,
    );
    final sizeVersion = sharedPrefsSingleton.getInt(sizeVersionKey) ?? 0;
    if (sizeVersion < 1) {
      final sizeKey = await _accountKey(SUBTITLE_FONT_SIZE);
      final storedSize = sharedPrefsSingleton.getInt(sizeKey);
      if (storedSize == null || storedSize == 12) {
        await _saveAccountInt(SUBTITLE_FONT_SIZE, defaultSubtitleFontSize);
      }
      await sharedPrefsSingleton.setInt(sizeVersionKey, 1);
    }
  }

  Future<void> setSubtitleMode(bool mode) async {
    await _saveAccountBool(SUBTITLE_MODE, mode);
  }

  Future<bool> getSubtitleMode() async {
    final key = await _accountKey(SUBTITLE_MODE);
    return sharedPrefsSingleton.getBool(key) ?? false;
  }

  static const APP_LANGUAGE_CODE = 'en';

  Future<void> setAppLanguage(String lang) async {
    await _saveAccountString(APP_LANGUAGE_CODE, lang);
  }

  Future<String> getAppLang() async {
    final key = await _accountKey(APP_LANGUAGE_CODE);
    return sharedPrefsSingleton.getString(key) ?? 'system';
  }

  static const APP_COLOR_INDEX = 'appColorIndex';

  Future<void> setAppColorIndex(int index) async {
    await _saveAccountInt(APP_COLOR_INDEX, index);
  }

  Future<int> getAppColorIndex() async {
    final key = await _accountKey(APP_COLOR_INDEX);
    return sharedPrefsSingleton.getInt(key) ?? -1;
  }

  static const APP_CUSTOM_COLOR = 'appCustomColor';

  Future<void> setAppCustomColor(int value) async {
    await _saveAccountInt(APP_CUSTOM_COLOR, value);
  }

  Future<int?> getAppCustomColor() async {
    final key = await _accountKey(APP_CUSTOM_COLOR);
    return sharedPrefsSingleton.getInt(key);
  }

  static const STREAM_PROVIDER_ORDER = 'stream_provider_order_v1';
  static const _LEGACY_PROVIDER_PRECEDENCE = 'providerPrecedence-v14';

  Future<void> setStreamProviderOrder(List<String> providerCodes) async {
    await sharedPrefsSingleton.setStringList(
      STREAM_PROVIDER_ORDER,
      providerCodes,
    );
  }

  Future<List<String>> getStreamProviderOrder() async {
    final saved = sharedPrefsSingleton.getStringList(STREAM_PROVIDER_ORDER);
    if (saved != null) return _uniqueNonEmpty(saved);

    // Preserve the former static-provider preference on upgrade. Old entries
    // were stored as "code-displayName" tokens, while dynamic providers use
    // namespaced stable codes.
    final legacy = sharedPrefsSingleton.getString(_LEGACY_PROVIDER_PRECEDENCE);
    if (legacy == null || legacy.trim().isEmpty) return const [];

    final migrated = _uniqueNonEmpty(
      legacy.trim().split(RegExp(r'\s+')).map((entry) {
        final oldCode = entry.split('-').first.trim();
        if (oldCode.isEmpty) return '';
        return oldCode == 'vixsrc' ? 'direct:vixsrc' : 'scraper:$oldCode';
      }),
    );
    await setStreamProviderOrder(migrated);
    return migrated;
  }

  List<String> _uniqueNonEmpty(Iterable<String> values) {
    final unique = <String>{};
    for (final value in values) {
      final normalized = value.trim();
      if (normalized.isNotEmpty) unique.add(normalized);
    }
    return unique.toList(growable: false);
  }

  static const PLAYER_STYLE_INDEX = 'playerStyleIndex';

  setPlayerStyleIndex(int index) async {
    sharedPrefsSingleton.setInt(PLAYER_STYLE_INDEX, index);
  }

  Future<int> getPlayerStyleIndex() async {
    return sharedPrefsSingleton.getInt(PLAYER_STYLE_INDEX) ?? 2;
  }

  static const USE_PROXY = 'use_proxy';

  Future<void> setUseProxy(bool useProxy) async {
    await sharedPrefsSingleton.setBool(USE_PROXY, useProxy);
  }

  Future<bool> getUseProxy() async {
    return sharedPrefsSingleton.getBool(USE_PROXY) ?? false;
  }

  static const SUBTITLE_TEXT_STYLE = 'subtitle_text_style';

  Future<void> setSubtitleStyle(String value) async {
    await _saveAccountString(SUBTITLE_TEXT_STYLE, value);
  }

  Future<String> getSubtitleStyle() async {
    final key = await _accountKey(SUBTITLE_TEXT_STYLE);
    return sharedPrefsSingleton.getString(key) ?? defaultSubtitleTextStyle;
  }

  static const ENABLE_NEXT_EPISODE_BUTTON = 'enable_next_episode_button';

  setEnableNextEpisodeButton(bool value) {
    sharedPrefsSingleton.setBool(ENABLE_NEXT_EPISODE_BUTTON, value);
  }

  Future<bool> getEnableNextEpisodeButton() async {
    return sharedPrefsSingleton.getBool(ENABLE_NEXT_EPISODE_BUTTON) ?? false;
  }

  static const ENABLE_INTRODB_SKIP_BUTTONS = 'enable_introdb_skip_buttons';

  setEnableIntroDbSkipButtons(bool value) =>
      sharedPrefsSingleton.setBool(ENABLE_INTRODB_SKIP_BUTTONS, value);

  Future<bool> getEnableIntroDbSkipButtons() async =>
      sharedPrefsSingleton.getBool(ENABLE_INTRODB_SKIP_BUTTONS) ?? true;

  static const PLAYER_AMBIENT_GLOW_ENABLED = 'player_ambient_glow_enabled';

  setPlayerAmbientGlowEnabled(bool value) {
    sharedPrefsSingleton.setBool(PLAYER_AMBIENT_GLOW_ENABLED, value);
  }

  Future<bool> getPlayerAmbientGlowEnabled() async {
    return sharedPrefsSingleton.getBool(PLAYER_AMBIENT_GLOW_ENABLED) ?? true;
  }

  static const PLAYER_PLAYBACK_DEFAULTS_VERSION =
      'player_playback_defaults_version';

  /// Migrates old fallback values once, while preserving non-default choices.
  Future<void> applyPlayerPlaybackDefaultsIfNeeded() async {
    final version =
        sharedPrefsSingleton.getInt(PLAYER_PLAYBACK_DEFAULTS_VERSION) ?? 0;
    if (version >= 1) return;

    final savedSeek = sharedPrefsSingleton.getInt(SEEK_PREFERENCE);
    if (savedSeek == null || savedSeek == 10) {
      await setSeekDuration(5);
    }

    final savedTimeDisplay = sharedPrefsSingleton.getInt(PLAYER_STYLE_INDEX);
    if (savedTimeDisplay == null || savedTimeDisplay == 1) {
      await setPlayerStyleIndex(2);
    }

    final savedAmbientGlow =
        sharedPrefsSingleton.getBool(PLAYER_AMBIENT_GLOW_ENABLED);
    // A stored false is a deliberate opt-out. Older inherited defaults were
    // never persisted, so only an absent preference is promoted.
    if (savedAmbientGlow == null) {
      await setPlayerAmbientGlowEnabled(true);
    }

    await sharedPrefsSingleton.setInt(PLAYER_PLAYBACK_DEFAULTS_VERSION, 1);
  }

  static const STREAMING_DND = 'do_not_disturb_while_streaming';

  Future<void> setStreamingDnd(bool value) async {
    await sharedPrefsSingleton.setBool(STREAMING_DND, value);
  }

  Future<bool> getStreamingDnd() async =>
      sharedPrefsSingleton.getBool(STREAMING_DND) ?? false;

  static const AUTO_PIP_ON_LEAVE = 'auto_pip_on_leave';

  setAutoPipOnLeave(bool value) {
    sharedPrefsSingleton.setBool(AUTO_PIP_ON_LEAVE, value);
  }

  Future<bool> getAutoPipOnLeave() async {
    return sharedPrefsSingleton.getBool(AUTO_PIP_ON_LEAVE) ?? true;
  }

  /// First-party playback diagnostics consent is installation-local and never
  /// participates in account-state cloud synchronization.
  static const PLAYBACK_DIAGNOSTICS_CONSENT =
      'share_playback_diagnostics_v1';

  Future<void> setSharePlaybackDiagnostics(bool value) async {
    await sharedPrefsSingleton.setBool(PLAYBACK_DIAGNOSTICS_CONSENT, value);
  }

  Future<bool> getSharePlaybackDiagnostics() async =>
      sharedPrefsSingleton.getBool(PLAYBACK_DIAGNOSTICS_CONSENT) ?? false;

  bool hasSharePlaybackDiagnosticsChoice() =>
      sharedPrefsSingleton.containsKey(PLAYBACK_DIAGNOSTICS_CONSENT);

  static const AUTO_LOAD_SOURCES = 'auto_load_sources_v1';

  setAutoLoadSources(bool value) {
    sharedPrefsSingleton.setBool(AUTO_LOAD_SOURCES, value);
  }

  Future<bool> getAutoLoadSources() async {
    return sharedPrefsSingleton.getBool(AUTO_LOAD_SOURCES) ?? true;
  }

  static const RECENT_SEARCHES = 'recent_searches';

  Future<List<String>> getRecentSearches() async {
    final key = await AccountStateLocalStore.resolveLegacyKey(
      sharedPrefsSingleton,
      LibraryScope.owner,
      RECENT_SEARCHES,
    );
    return sharedPrefsSingleton.getStringList(key) ?? [];
  }

  Future<void> addRecentSearch(String searchTerm) async {
    List<String> searches = await getRecentSearches();

    // Remove if already exists (to move to top)
    searches.remove(searchTerm);

    // Add to beginning
    searches.insert(0, searchTerm);

    // Keep only last 10
    if (searches.length > 10) {
      searches = searches.sublist(0, 10);
    }

    final key = await AccountStateLocalStore.resolveLegacyKey(
      sharedPrefsSingleton,
      LibraryScope.owner,
      RECENT_SEARCHES,
    );
    await sharedPrefsSingleton.setStringList(key, searches);
    SyncRuntime.accountStateChanged();
  }

  Future<void> removeRecentSearch(String searchTerm) async {
    List<String> searches = await getRecentSearches();
    searches.remove(searchTerm);
    final key = await AccountStateLocalStore.resolveLegacyKey(
      sharedPrefsSingleton,
      LibraryScope.owner,
      RECENT_SEARCHES,
    );
    await sharedPrefsSingleton.setStringList(key, searches);
    SyncRuntime.accountStateChanged();
  }

  Future<void> clearRecentSearches() async {
    final key = await AccountStateLocalStore.resolveLegacyKey(
      sharedPrefsSingleton,
      LibraryScope.owner,
      RECENT_SEARCHES,
    );
    await sharedPrefsSingleton.setStringList(key, []);
    SyncRuntime.accountStateChanged();
  }
}
