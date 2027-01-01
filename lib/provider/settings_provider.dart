import 'package:flutter/material.dart';
import 'package:raven23/services/playback_diagnostics_runtime.dart';
import '../functions/subtitle_style.dart';
import '../data/sync/library_scope.dart';
import '../models/app_mode.dart';
import '../models/default_home.dart';
import '../preferences/setting_preferences.dart';
import '../services/analytics_service.dart';
import '../services/tmdb_connectivity.dart';
import '../video_providers/names.dart';

class SettingsProvider with ChangeNotifier {
  SettingsProvider() : _tmdbConnectivity = TmdbConnectivity.instance {
    _tmdbConnectivity.addListener(_onTmdbRouteChanged);
  }

  final TmdbConnectivity _tmdbConnectivity;

  void _onTmdbRouteChanged() {
    _settingsPreferences.setUseProxy(enableProxy);
    _trackSetting('Proxy Mode', enableProxy);
    notifyListeners();
  }

  void disableTmdbProxy() => _tmdbConnectivity.disableForSession();

  @override
  void dispose() {
    _tmdbConnectivity.removeListener(_onTmdbRouteChanged);
    super.dispose();
  }

  final SettingsPreferences _settingsPreferences = SettingsPreferences();

  AppMode _appMode = AppMode.automatic;
  AppMode get appMode => _appMode;

  Future<void> getCurrentAppMode() async {
    _appMode = await _settingsPreferences.getAppMode();
    notifyListeners();
  }

  set appMode(AppMode value) {
    if (_appMode == value) return;
    _appMode = value;
    _settingsPreferences.setAppMode(value);
    _trackSetting('App Mode', value.id);
    notifyListeners();
  }

  bool _isAdult = false;
  bool get isAdult => _isAdult;

  bool _isMaterial3Enabled = false;
  bool get isMaterial3Enabled => _isMaterial3Enabled;

  String _appTheme = 'amoled';
  String get appTheme => _appTheme;

  DefaultHome _defaultHome = DefaultHome.home;
  DefaultHome get defaultHome => _defaultHome;

  String _imageQuality = 'w500/';
  String get imageQuality => _imageQuality;

  String _defaultCountry = 'US';
  String get defaultCountry => _defaultCountry;

  int _defaultSeekDuration = 5;
  int get defaultSeekDuration => _defaultSeekDuration;

  // Legacy hold-speed preferences retained for migration compatibility.
  // They are not exposed until app-level long-press playback handling is implemented.
  double _fastHoldSpeed = 2;
  double get fastHoldSpeed => _fastHoldSpeed;

  double _slowHoldSpeed = .5;
  double get slowHoldSpeed => _slowHoldSpeed;

  int _playerTimeDisplay = 2;
  int get playerTimeDisplay => _playerTimeDisplay;

  // int _defaultMinBufferDuration = 120000;
  // int get defaultMinBufferDuration => _defaultMinBufferDuration;

  int _defaultMaxBufferDuration = 120000;
  int get defaultMaxBufferDuration => _defaultMaxBufferDuration;

  int _defaultVideoResolution = 0;
  int get defaultVideoResolution => _defaultVideoResolution;

  String _defaultSubtitleLanguage = 'ar';
  String get defaultSubtitleLanguage => _defaultSubtitleLanguage;

  String _preferredVidkingAudioLanguage = '';
  String get preferredVidkingAudioLanguage => _preferredVidkingAudioLanguage;

  bool _defaultViewMode = true;
  bool get defaultViewMode => _defaultViewMode;

  AnalyticsService? _analytics;
  bool _isHydrating = true;

  bool _sharePlaybackDiagnostics = false;
  bool get sharePlaybackDiagnostics => _sharePlaybackDiagnostics;

  Future<void> getSharePlaybackDiagnostics() async {
    _sharePlaybackDiagnostics =
        await _settingsPreferences.getSharePlaybackDiagnostics();
    notifyListeners();
  }

  /// Consent is local-only, explicit and independent from Mixpanel tracking.
  Future<void> setSharePlaybackDiagnostics(bool value) async {
    if (_sharePlaybackDiagnostics == value) return;
    _sharePlaybackDiagnostics = value;
    notifyListeners();
    if (!value) {
      PlaybackDiagnosticsRuntime.instance?.disableImmediately();
    }
    try {
      await _settingsPreferences.setSharePlaybackDiagnostics(value);
      await PlaybackDiagnosticsRuntime.instance?.onLocalConsentChanged(value);
    } catch (_) {
      // Fail closed if persisting an opt-in fails.
      if (value) {
        _sharePlaybackDiagnostics = false;
        notifyListeners();
      }
    }
  }

  AnalyticsService get analytics => _analytics ?? AnalyticsService.instance;

  /// Backward-compatible accessor used during migration.
  /// Prefer [analytics] for new code.
  AnalyticsService get mixpanel => analytics;

  /// Prevent persisted values loaded at startup from being reported as user
  /// changes. Call once all settings have been hydrated.
  void completeHydration() => _isHydrating = false;

  /// Reloads only portable preferences for the active account. Values are
  /// assigned directly so a cloud restore does not echo back as a new edit.
  Future<void> reloadAccountScopedValues({String? expectedOwner}) async {
    final owner = LibraryScope.owner;
    if (expectedOwner != null && expectedOwner != owner) return;

    final values = await Future.wait<Object?>(<Future<Object?>>[
      _settingsPreferences.getAppLang(),
      _settingsPreferences.getAdultMode(),
      _settingsPreferences.getCountryName(),
      _settingsPreferences.getImageQuality(),
      _settingsPreferences.getMaterial3Mode(),
      _settingsPreferences.getThemeMode(),
      _settingsPreferences.getSubLanguage(),
      _settingsPreferences.getSubtitleMode(),
      _settingsPreferences.getSubtitleStyle(),
      _settingsPreferences.subtitleFont(),
      _settingsPreferences.subtitleForeground(),
      _settingsPreferences.subtitleBackground(),
      _settingsPreferences.getAppCustomColor(),
      _settingsPreferences.getAppColorIndex(),
      _settingsPreferences.getDefaultVideoQuality(),
      _settingsPreferences.getPreferredVidkingAudioLanguage(),
      _settingsPreferences.subtitleStrokeEnabled(),
      _settingsPreferences.subtitleStrokeColor(),
      _settingsPreferences.subtitleStrokeSize(),
    ]);

    if (LibraryScope.owner != owner ||
        (expectedOwner != null && expectedOwner != owner)) {
      return;
    }

    _appLanguage = values[0] as String;
    _isAdult = values[1] as bool;
    _defaultCountry = values[2] as String;
    _imageQuality = values[3] as String;
    _isMaterial3Enabled = values[4] as bool;
    _appTheme = values[5] as String;
    _defaultSubtitleLanguage = values[6] as String;
    _fetchSpecificLangSubs = values[7] as bool;
    _subtitleTextStyle = normalizeSubtitleTextStyle(values[8] as String);
    _subtitleFontSize = normalizeSubtitleFontSize(values[9] as int);
    _subtitleForegroundColor = serializeSubtitleColor(
      parseStoredSubtitleColor(
        values[10] as String,
        fallback: defaultSubtitleForegroundColor,
      ),
    );
    _subtitleBackgroundColor = serializeSubtitleColor(
      parseStoredSubtitleColor(
        values[11] as String,
        fallback: defaultSubtitleBackgroundColor,
      ),
    );
    _customAppColor = values[12] as int? ?? 0;
    _appColorIndex = values[13] as int;
    _defaultVideoResolution = values[14] as int;
    _preferredVidkingAudioLanguage =
        (values[15] as String).trim().toLowerCase();
    _subtitleStrokeEnabled = values[16] as bool;
    _subtitleStrokeColor = serializeSubtitleColor(
      parseStoredSubtitleColor(
        values[17] as String,
        fallback: defaultSubtitleStrokeColor,
      ),
    );
    _subtitleStrokeSize = normalizeSubtitleStrokeSize(values[18] as double);
    notifyListeners();
  }

  void _trackSetting(String name, Object value) {
    if (!_isHydrating && _analytics?.isInitialized == true) {
      analytics.trackSettingsChange(
        settingName: name,
        newValue: value.toString(),
      );
    }
  }

  String _subtitleForegroundColor = serializeSubtitleColor(
    defaultSubtitleForegroundColor,
  );
  String get subtitleForegroundColor => _subtitleForegroundColor;

  String _subtitleBackgroundColor = serializeSubtitleColor(
    defaultSubtitleBackgroundColor,
  );
  String get subtitleBackgroundColor => _subtitleBackgroundColor;

  int _subtitleFontSize = defaultSubtitleFontSize;
  int get subtitleFontSize => _subtitleFontSize;

  bool _subtitleStrokeEnabled = defaultSubtitleStrokeEnabled;
  bool get subtitleStrokeEnabled => _subtitleStrokeEnabled;

  String _subtitleStrokeColor = serializeSubtitleColor(
    defaultSubtitleStrokeColor,
  );
  String get subtitleStrokeColor => _subtitleStrokeColor;

  double _subtitleStrokeSize = defaultSubtitleStrokeSize;
  double get subtitleStrokeSize => _subtitleStrokeSize;

  String _appLanguage = 'system';
  String get appLanguage => _appLanguage;

  bool _fetchSpecificLangSubs = false;
  bool get fetchSpecificLangSubs => _fetchSpecificLangSubs;

  int _appColorIndex = -1;
  int get appColorIndex => _appColorIndex;

  int _customAppColor = 0;
  int get customAppColor => _customAppColor;

  List<String> _streamProviderOrder = const [];
  List<String> get streamProviderOrder =>
      List.unmodifiable(_streamProviderOrder);

  bool get enableProxy => _tmdbConnectivity.proxyEnabled;

  String _subtitleTextStyle = defaultSubtitleTextStyle;
  String get subtitleTextStyle => _subtitleTextStyle;

  bool _enableNextEpisodeButton = false;
  bool get enableNextEpisodeButton => _enableNextEpisodeButton;

  bool _enableIntroDbSkipButtons = true;
  bool get enableIntroDbSkipButtons => _enableIntroDbSkipButtons;

  bool _playerAmbientGlowEnabled = true;
  bool get playerAmbientGlowEnabled => _playerAmbientGlowEnabled;

  bool _autoPipOnLeave = true;
  bool get autoPipOnLeave => _autoPipOnLeave;

  bool _doNotDisturbWhileStreaming = false;
  bool get doNotDisturbWhileStreaming => _doNotDisturbWhileStreaming;

  Future<void> getStreamingDnd() async {
    _doNotDisturbWhileStreaming = await _settingsPreferences.getStreamingDnd();
    notifyListeners();
  }

  set doNotDisturbWhileStreaming(bool value) {
    if (_doNotDisturbWhileStreaming == value) return;
    _doNotDisturbWhileStreaming = value;
    _settingsPreferences.setStreamingDnd(value);
    _trackSetting('Do Not Disturb While Streaming', value);
    notifyListeners();
  }

  bool _autoLoadSources = true;
  bool get autoLoadSources => _autoLoadSources;

  // theme change
  Future<void> getCurrentThemeMode() async {
    appTheme = await _settingsPreferences.getThemeMode();
  }

  set appTheme(String value) {
    _appTheme = value;
    _settingsPreferences.setThemeMode(value);
    _trackSetting('App Theme', value);
    notifyListeners();
  }

  // material theme change
  Future<void> getCurrentMaterial3Mode() async {
    isMaterial3Enabled = await _settingsPreferences.getMaterial3Mode();
  }

  set isMaterial3Enabled(bool value) {
    _isMaterial3Enabled = value;
    _settingsPreferences.setMaterial3Mode(value);
    _trackSetting('Material 3', value);
    notifyListeners();
  }

  // adult preference change
  Future<void> getCurrentAdultMode() async {
    isAdult = await _settingsPreferences.getAdultMode();
  }

  set isAdult(bool value) {
    _isAdult = value;
    _settingsPreferences.setAdultMode(value);
    _trackSetting('Adult Mode', value);
    notifyListeners();
  }

  // screen preference
  Future<void> getCurrentDefaultScreen() async {
    _defaultHome = await _settingsPreferences.getDefaultHome();
    notifyListeners();
  }

  set defaultHome(DefaultHome value) {
    _defaultHome = value;
    _settingsPreferences.setDefaultHome(value);
    _trackSetting('Default Screen', value.id);
    notifyListeners();
  }

  // image preference
  Future<void> getCurrentImageQuality() async {
    imageQuality = await _settingsPreferences.getImageQuality();
  }

  set imageQuality(String value) {
    _imageQuality = value;
    _settingsPreferences.setImageQuality(value);
    _trackSetting('Image Quality', value);
    notifyListeners();
  }

  // watch country
  Future<void> getCurrentWatchCountry() async {
    defaultCountry = await _settingsPreferences.getCountryName();
  }

  set defaultCountry(String value) {
    _defaultCountry = value;
    _settingsPreferences.setCountryName(value);
    _trackSetting('Default Country', value);
    notifyListeners();
  }

  // analytics (Mixpanel)
  Future<void> initMixpanel() async {
    _analytics = await AnalyticsService.init();
    notifyListeners();
  }

  Future<void> applyPlayerPlaybackDefaultsIfNeeded() =>
      _settingsPreferences.applyPlayerPlaybackDefaultsIfNeeded();

  Future<void> getSeekDuration() async {
    defaultSeekDuration = await _settingsPreferences.getSeekDuraion();
  }

  set defaultSeekDuration(int value) {
    _defaultSeekDuration = value;
    _settingsPreferences.setSeekDuration(value);
    _trackSetting('Seek Duration', value);
    notifyListeners();
  }

  Future<void> getHoldSpeeds() async {
    _fastHoldSpeed = await _settingsPreferences.getFastHoldSpeed();
    _slowHoldSpeed = await _settingsPreferences.getSlowHoldSpeed();
    notifyListeners();
  }

  set fastHoldSpeed(double value) {
    _fastHoldSpeed = value;
    _settingsPreferences.setFastHoldSpeed(value);
    _trackSetting('Fast Hold Speed', value);
    notifyListeners();
  }

  set slowHoldSpeed(double value) {
    _slowHoldSpeed = value;
    _settingsPreferences.setSlowHoldSpeed(value);
    _trackSetting('Slow Hold Speed', value);
    notifyListeners();
  }

  Future<void> getViewMode() async {
    defaultViewMode = await _settingsPreferences.autoFullScreen();
  }

  set defaultViewMode(bool value) {
    _defaultViewMode = value;
    _settingsPreferences.setDefaultFullScreen(value);
    _trackSetting('Auto Fullscreen', value);
    notifyListeners();
  }

  // Future<void> getMinBufferDuration() async {
  //   defaultMinBufferDuration = await videoPlayerPreferences.getMinBuffer();
  // }

  // set defaultMinBufferDuration(int value) {
  //   _defaultMinBufferDuration = value;
  //   videoPlayerPreferences.setMinBufferDuration(value);
  //   notifyListeners();
  // }

  Future<void> getMaxBufferDuration() async {
    defaultMaxBufferDuration = await _settingsPreferences.getMaxBuffer();
  }

  set defaultMaxBufferDuration(int value) {
    _defaultMaxBufferDuration = value.clamp(15000, 180000);
    _settingsPreferences.setMaxBufferDuration(_defaultMaxBufferDuration);
    _trackSetting('Max Buffer Duration', _defaultMaxBufferDuration);
    notifyListeners();
  }

  Future<void> getVideoResolution() async {
    defaultVideoResolution = await _settingsPreferences
        .getDefaultVideoQuality();
  }

  set defaultVideoResolution(int value) {
    _defaultVideoResolution = value;
    _settingsPreferences.setDefaultVideoQuality(value);
    _trackSetting('Default Video Resolution', value);
    notifyListeners();
  }

  Future<void> getSubtitleLanguage() async {
    defaultSubtitleLanguage = await _settingsPreferences.getSubLanguage();
  }

  set defaultSubtitleLanguage(String value) {
    _defaultSubtitleLanguage = value;
    _settingsPreferences.setDefaultSubtitle(value);
    _trackSetting('Subtitle Language', value);
    notifyListeners();
  }

  Future<void> getPreferredVidkingAudioLanguage() async {
    _preferredVidkingAudioLanguage = await _settingsPreferences
        .getPreferredVidkingAudioLanguage();
  }

  set preferredVidkingAudioLanguage(String value) {
    final normalized = value.trim().toLowerCase();
    if (_preferredVidkingAudioLanguage == normalized) return;
    _preferredVidkingAudioLanguage = normalized;
    _settingsPreferences.setPreferredVidkingAudioLanguage(normalized);
    _trackSetting(
      'Preferred VidKing Audio Language',
      normalized.isEmpty ? 'Auto' : normalized,
    );
    notifyListeners();
  }

  Future<void> getForegroundSubtitleColor() async {
    subtitleForegroundColor = await _settingsPreferences.subtitleForeground();
  }

  set subtitleForegroundColor(String value) {
    _subtitleForegroundColor = serializeSubtitleColor(
      parseStoredSubtitleColor(value, fallback: defaultSubtitleForegroundColor),
    );
    _settingsPreferences.setSubtitleForeground(_subtitleForegroundColor);
    _trackSetting('Subtitle Foreground', _subtitleForegroundColor);
    notifyListeners();
  }

  Future<void> getBackgroundSubtitleColor() async {
    subtitleBackgroundColor = await _settingsPreferences.subtitleBackground();
  }

  set subtitleBackgroundColor(String value) {
    _subtitleBackgroundColor = serializeSubtitleColor(
      parseStoredSubtitleColor(value, fallback: defaultSubtitleBackgroundColor),
    );
    _settingsPreferences.setSubtitleBackground(_subtitleBackgroundColor);
    _trackSetting('Subtitle Background', _subtitleBackgroundColor);
    notifyListeners();
  }

  Future<void> getSubtitleSize() async {
    subtitleFontSize = await _settingsPreferences.subtitleFont();
  }

  set subtitleFontSize(int value) {
    _subtitleFontSize = normalizeSubtitleFontSize(value);
    _settingsPreferences.setSubtitleFont(_subtitleFontSize);
    _trackSetting('Subtitle Font Size', _subtitleFontSize);
    notifyListeners();
  }

  set subtitleStrokeEnabled(bool value) {
    if (_subtitleStrokeEnabled == value) return;
    _subtitleStrokeEnabled = value;
    _settingsPreferences.setSubtitleStrokeEnabled(value);
    _trackSetting('Subtitle Stroke', value);
    notifyListeners();
  }

  set subtitleStrokeColor(String value) {
    _subtitleStrokeColor = serializeSubtitleColor(
      parseStoredSubtitleColor(value, fallback: defaultSubtitleStrokeColor),
    );
    _settingsPreferences.setSubtitleStrokeColor(_subtitleStrokeColor);
    _trackSetting('Subtitle Stroke Color', _subtitleStrokeColor);
    notifyListeners();
  }

  set subtitleStrokeSize(double value) {
    _subtitleStrokeSize = normalizeSubtitleStrokeSize(value);
    _settingsPreferences.setSubtitleStrokeSize(_subtitleStrokeSize);
    _trackSetting('Subtitle Stroke Size', _subtitleStrokeSize);
    notifyListeners();
  }

  Future<void> getAppLanguage() async {
    appLanguage = await _settingsPreferences.getAppLang();
  }

  set appLanguage(String value) {
    _appLanguage = value;
    _settingsPreferences.setAppLanguage(value);
    _trackSetting('App Language', value);
    notifyListeners();
  }

  Future<void> applyPlayerSubtitleDefaultsIfNeeded() =>
      _settingsPreferences.applyPlayerSubtitleDefaultsIfNeeded();

  Future<void> getSubtitleMode() async {
    fetchSpecificLangSubs = await _settingsPreferences.getSubtitleMode();
  }

  set fetchSpecificLangSubs(bool value) {
    _fetchSpecificLangSubs = value;
    _settingsPreferences.setSubtitleMode(value);
    _trackSetting('Specific Subtitle Language', value);
    notifyListeners();
  }

  Future<void> getAppColorIndex() async {
    appColorIndex = await _settingsPreferences.getAppColorIndex();
  }

  set appColorIndex(int value) {
    _appColorIndex = value;
    _settingsPreferences.setAppColorIndex(value);
    _trackSetting('App Color', value);
    notifyListeners();
  }

  Future<void> getCustomAppColor() async {
    final stored = await _settingsPreferences.getAppCustomColor();
    if (stored != null) {
      _customAppColor = stored;
    }
  }

  set customAppColor(int value) {
    _customAppColor = value;
    _settingsPreferences.setAppCustomColor(value);
    _trackSetting('Custom App Color', value.toRadixString(16));
    notifyListeners();
  }

  Future<void> getStreamProviderOrder() async {
    _streamProviderOrder = await _settingsPreferences.getStreamProviderOrder();
  }

  List<VideoProvider> orderStreamProviders(
    Iterable<VideoProvider> availableProviders,
  ) {
    return VideoProviderOrder.apply(availableProviders, _streamProviderOrder);
  }

  void setStreamProviderOrder(Iterable<VideoProvider> providers) {
    final codes = <String>{};
    for (final provider in providers) {
      codes.add(provider.codeName);
    }
    final value = codes.toList(growable: false);
    if (_sameOrder(_streamProviderOrder, value)) return;
    _streamProviderOrder = value;
    _settingsPreferences.setStreamProviderOrder(value);
    _trackSetting('Stream Provider Order', value.join(','));
    notifyListeners();
  }

  bool _sameOrder(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  Future<void> getPlayerTimeStyle() async {
    playerTimeDisplay = await _settingsPreferences.getPlayerStyleIndex();
  }

  set playerTimeDisplay(int value) {
    _playerTimeDisplay = value;
    _settingsPreferences.setPlayerStyleIndex(value);
    _trackSetting('Player Time Display', value);
    notifyListeners();
  }

  Future<void> getUseProxyMode() async {
    // Previous versions allowed manual enabling. Never trust that saved flag;
    // each launch must establish whether the proxy is actually needed.
    await _settingsPreferences.setUseProxy(false);
  }

  Future<void> getSubtitleStyle() async {
    subtitleTextStyle = await _settingsPreferences.getSubtitleStyle();
  }

  set subtitleTextStyle(String value) {
    _subtitleTextStyle = normalizeSubtitleTextStyle(value);
    _settingsPreferences.setSubtitleStyle(_subtitleTextStyle);
    _trackSetting('Subtitle Text Style', _subtitleTextStyle);
    notifyListeners();
  }

  Future<void> getEnableNextEpisodeButton() async {
    enableNextEpisodeButton = await _settingsPreferences
        .getEnableNextEpisodeButton();
  }

  set enableNextEpisodeButton(bool value) {
    _enableNextEpisodeButton = value;
    _settingsPreferences.setEnableNextEpisodeButton(value);
    _trackSetting('Next Episode Button', value);
    notifyListeners();
  }

  Future<void> getIntroDbSettings() async {
    enableIntroDbSkipButtons = await _settingsPreferences
        .getEnableIntroDbSkipButtons();
  }

  set enableIntroDbSkipButtons(bool value) {
    _enableIntroDbSkipButtons = value;
    _settingsPreferences.setEnableIntroDbSkipButtons(value);
    _trackSetting('IntroDB Skip Buttons', value);
    notifyListeners();
  }

  Future<void> getPlayerAmbientGlowEnabled() async {
    playerAmbientGlowEnabled = await _settingsPreferences
        .getPlayerAmbientGlowEnabled();
  }

  set playerAmbientGlowEnabled(bool value) {
    if (_playerAmbientGlowEnabled == value) return;
    _playerAmbientGlowEnabled = value;
    _settingsPreferences.setPlayerAmbientGlowEnabled(value);
    _trackSetting('Player Ambient Glow', value);
    notifyListeners();
  }

  Future<void> getAutoPipOnLeave() async {
    autoPipOnLeave = await _settingsPreferences.getAutoPipOnLeave();
  }

  set autoPipOnLeave(bool value) {
    if (_autoPipOnLeave == value) return;
    _autoPipOnLeave = value;
    _settingsPreferences.setAutoPipOnLeave(value);
    _trackSetting('Auto Picture in Picture', value);
    notifyListeners();
  }

  Future<void> getAutoLoadSources() async {
    autoLoadSources = await _settingsPreferences.getAutoLoadSources();
  }

  set autoLoadSources(bool value) {
    _autoLoadSources = value;
    _settingsPreferences.setAutoLoadSources(value);
    _trackSetting('Auto Load Sources', value);
    notifyListeners();
  }
}
