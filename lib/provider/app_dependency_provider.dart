import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../constants/api_constants.dart';
import '../models/occasional_theme.dart';
import '../models/banner_ad.dart';
import '../preferences/app_dependency_preferences.dart';
import '../models/banner_ads_config.dart';
import '../models/adsterra_playback_ads_config.dart';
import '../models/vast_preroll_config.dart';

class AppDependencyProvider extends ChangeNotifier {
  final AppDependencies _preferences = AppDependencies();
  final math.Random _random = math.Random();

  List<String> _raven23ApiInstances = const <String>[];
  List<String> get raven23APIInstances =>
      List<String>.unmodifiable(_raven23ApiInstances);

  String _raven23APIUrl = raven23ApiUrl;
  String get configuredRaven23APIURL => _raven23APIUrl.trim().isNotEmpty
      ? _raven23APIUrl.trim()
      : raven23ApiUrl;
  String get raven23APIURLV2 => configuredRaven23APIURL;

  String get raven23APIURL {
    if (_raven23ApiInstances.isNotEmpty) {
      if (_raven23ApiInstances.length == 1) {
        return _raven23ApiInstances.first;
      }
      return _raven23ApiInstances[
          _random.nextInt(_raven23ApiInstances.length)];
    }
    return _raven23APIUrl.trim().isNotEmpty
        ? _raven23APIUrl.trim()
        : raven23ApiUrl;
  }

  String _raven23Logo = 'default';
  String get raven23Logo => _raven23Logo;

  bool _displayWatchNowButton = true;
  bool get displayWatchNowButton => _displayWatchNowButton;

  bool _displayDownloadButton = true;
  bool get displayDownloadButton => _displayDownloadButton;

  bool _displayLiveTV = true;
  bool get displayLiveTV => _displayLiveTV;

  /// Asks viewers to turn off their ad blocker when Play or Download starts.
  bool _adBlockGateEnabled = false;
  bool get adBlockGateEnabled => _adBlockGateEnabled;

  Map<String, BannerDisplayConfig> _bannerConfigs = const {};

  BannerDisplayConfig bannerConfigFor(String key) =>
      _bannerConfigs[key] ?? BannerDisplayConfig(key: key);

  bool isBannerEnabled(String key, String placement) {
    final config = bannerConfigFor(key);
    return config.enabled && config.appliesTo(placement);
  }

  void setBannerConfigs(Map<String, BannerDisplayConfig> configs) {
    _bannerConfigs = Map.unmodifiable(configs);
    notifyListeners();
  }

  String _bannerAdNetwork = 'adsterra';
  String get bannerAdNetwork => _bannerAdNetwork;

  Map<String, String> _bannerAdNetworkOverrides = const {};

  void setBannerAdNetworkOverrides(Map<String, String> overrides) {
    if (mapEquals(_bannerAdNetworkOverrides, overrides)) return;
    _bannerAdNetworkOverrides = Map.unmodifiable(overrides);
    notifyListeners();
  }

  /// A slot can migrate independently. TV uses only its own `_tv` override.
  /// The global `none` value remains the emergency switch for every banner.
  BannerAdsConfig? bannerAdsForPlacement(String placement,
      {bool television = false}) {
    if (_bannerAdNetwork == 'none') return null;
    final name = television ? '${placement}_tv' : placement;
    final override = _bannerAdNetworkOverrides[name];
    final network =
        override == null ? bannerNetwork : AdNetwork.parse(override);
    if (network == null) return null;
    final config = bannerAdsFor(network);
    return config.enabled && (!television || config.tvEnabled) ? config : null;
  }

  /// The network `banner_ad_network` selects; null for `none` and unknown
  /// values. Names published before Adsterra (`native`, `unity`, `startio`)
  /// still select Adsterra.
  AdNetwork? get bannerNetwork =>
      const {'native', 'unity', 'startio'}.contains(_bannerAdNetwork)
          ? AdNetwork.adsterra
          : AdNetwork.parse(_bannerAdNetwork);

  /// Every network's banner catalog, whichever one is selected.
  Map<AdNetwork, BannerAdsConfig> _bannerAds = const {};

  BannerAdsConfig bannerAdsFor(AdNetwork network) =>
      _bannerAds[network] ?? BannerAdsConfig(network: network);

  /// The selected network's catalog, once its own switch is on.
  BannerAdsConfig? get activeBannerAds {
    final network = bannerNetwork;
    if (network == null) return null;
    final config = bannerAdsFor(network);
    return config.enabled ? config : null;
  }

  /// Selected catalogs, including networks serving individual slot overrides.
  Iterable<BannerAdsConfig> get activeBannerCatalogs sync* {
    if (_bannerAdNetwork == 'none') return;
    final networks = {
      bannerNetwork,
      ..._bannerAdNetworkOverrides.values.map(AdNetwork.parse),
    };
    for (final network in networks) {
      if (network == null) continue;
      final catalog = bannerAdsFor(network);
      if (catalog.enabled) yield catalog;
    }
  }

  AdsterraPlaybackAdsConfig _adsterraPlaybackAds =
      const AdsterraPlaybackAdsConfig();
  AdsterraPlaybackAdsConfig get adsterraPlaybackAds => _adsterraPlaybackAds;

  void setAdsterraPlaybackAdsConfig(AdsterraPlaybackAdsConfig config) {
    _adsterraPlaybackAds = config;
    notifyListeners();
  }

  /// Clickadu's, Monetag's and ExoClick's popup catalogs, whichever is selected.
  Map<AdNetwork, PopunderAdsConfig> _popunderAds = const {};

  PopunderAdsConfig popunderAdsFor(AdNetwork network) =>
      _popunderAds[network] ?? PopunderAdsConfig(network);

  void setPopunderAdsConfig(PopunderAdsConfig config) {
    _popunderAds = Map.unmodifiable({..._popunderAds, config.network: config});
    notifyListeners();
  }

  /// Which network serves the stream-found popup; null serves none. The
  /// Social Bar before the loader stays with Adsterra.
  AdNetwork? _playbackPopunderNetwork = AdNetwork.adsterra;
  AdNetwork? get playbackPopunderNetwork => _playbackPopunderNetwork;

  void setPlaybackPopunderNetwork(AdNetwork? network) {
    if (_playbackPopunderNetwork == network) return;
    _playbackPopunderNetwork = network;
    notifyListeners();
  }

  /// Which network serves the popup on Android TV; null serves none. Follows
  /// [playbackPopunderNetwork] until TV gets its own.
  AdNetwork? _tvPlaybackPopunderNetwork;
  bool _tvFollowsPlaybackPopunderNetwork = true;
  AdNetwork? get tvPlaybackPopunderNetwork => _tvFollowsPlaybackPopunderNetwork
      ? _playbackPopunderNetwork
      : _tvPlaybackPopunderNetwork;

  void setTvPlaybackPopunderNetwork(AdNetwork? network,
      {bool followMobile = false}) {
    if (_tvFollowsPlaybackPopunderNetwork == followMobile &&
        _tvPlaybackPopunderNetwork == network) {
      return;
    }
    _tvFollowsPlaybackPopunderNetwork = followMobile;
    _tvPlaybackPopunderNetwork = network;
    notifyListeners();
  }

  /// Minimum minutes between visible stream-found popups; zero allows every
  /// playback. Shared by all popup networks on phones.
  int _playbackPopupFrequencyMinutes = 0;
  int get playbackPopupFrequencyMinutes => _playbackPopupFrequencyMinutes;

  void setPlaybackPopupFrequencyMinutes(int minutes) {
    final normalized = minutes < 0 ? 0 : minutes;
    if (_playbackPopupFrequencyMinutes == normalized) return;
    _playbackPopupFrequencyMinutes = normalized;
    notifyListeners();
  }

  /// Popup browser behavior, shared by every network and trigger.
  bool _playbackPopupAutoClose = false;
  bool get playbackPopupAutoClose => _playbackPopupAutoClose;
  bool _playbackPopupExternalBrowserOnTap = true;
  bool get playbackPopupExternalBrowserOnTap =>
      _playbackPopupExternalBrowserOnTap;

  void setPlaybackPopupBrowserBehavior({
    required bool autoClose,
    required bool externalBrowserOnTap,
  }) {
    if (_playbackPopupAutoClose == autoClose &&
        _playbackPopupExternalBrowserOnTap == externalBrowserOnTap) {
      return;
    }
    _playbackPopupAutoClose = autoClose;
    _playbackPopupExternalBrowserOnTap = externalBrowserOnTap;
    notifyListeners();
  }

  /// The interval on Android TV; null follows [playbackPopupFrequencyMinutes].
  int? _tvPlaybackPopupFrequencyMinutes;
  int get tvPlaybackPopupFrequencyMinutes =>
      _tvPlaybackPopupFrequencyMinutes ?? _playbackPopupFrequencyMinutes;

  void setTvPlaybackPopupFrequencyMinutes(int? minutes) {
    final normalized = minutes == null || minutes >= 0 ? minutes : 0;
    if (_tvPlaybackPopupFrequencyMinutes == normalized) return;
    _tvPlaybackPopupFrequencyMinutes = normalized;
    notifyListeners();
  }

  /// Each popup trigger's own switch and interval ([PlaybackAdStage.triggers]),
  /// served on phones by the selected network. A missing trigger is
  /// unpublished: switches then keep the stream-found popup, and the others
  /// stay off.
  Map<PlaybackAdStage, PopupTriggerConfig> _popupTriggers = const {};
  PopupTriggerConfig? popupTrigger(PlaybackAdStage stage) =>
      _popupTriggers[stage];

  void setPopupTrigger(
    PlaybackAdStage stage, {
    required bool enabled,
    required int frequencyMinutes,
    int minWatchSeconds = 0,
  }) {
    final config = (
      enabled: enabled,
      frequencyMinutes: frequencyMinutes < 0 ? 0 : frequencyMinutes,
      minWatch: Duration(seconds: minWatchSeconds < 0 ? 0 : minWatchSeconds),
    );
    if (_popupTriggers[stage] == config) return;
    _popupTriggers = Map.unmodifiable({..._popupTriggers, stage: config});
    notifyListeners();
  }

  /// Unpublishes [stage]; see [popupTrigger].
  void clearPopupTrigger(PlaybackAdStage stage) {
    if (!_popupTriggers.containsKey(stage)) return;
    _popupTriggers = Map.unmodifiable({..._popupTriggers}..remove(stage));
    notifyListeners();
  }

  /// Whether a player-exit popup earned in a session that ended without
  /// leaving the player (the app was closed from the player) opens on the next
  /// launch, and for how long such a popup stays owed.
  ({bool enabled, Duration maxAge}) _playerExitRelaunch =
      (enabled: false, maxAge: const Duration(hours: 24));
  ({bool enabled, Duration maxAge}) get playerExitRelaunch =>
      _playerExitRelaunch;

  void setPlayerExitRelaunch({required bool enabled, required int maxHours}) {
    final config = (
      enabled: enabled,
      maxAge: Duration(hours: maxHours < 0 ? 0 : maxHours),
    );
    if (_playerExitRelaunch == config) return;
    _playerExitRelaunch = config;
    notifyListeners();
  }

  /// Remote Config has been applied at least once this session, from the
  /// values stored on the device or a fetch.
  bool _remoteConfigApplied = false;
  bool get remoteConfigApplied => _remoteConfigApplied;

  void markRemoteConfigApplied() {
    if (_remoteConfigApplied) return;
    _remoteConfigApplied = true;
    notifyListeners();
  }

  /// Everything that decides a playback ad. A change closes an active one.
  ({
    AdNetwork? network,
    AdsterraPlaybackAdsConfig adsterra,
    Map<AdNetwork, PopunderAdsConfig> popunders,
    int popupFrequencyMinutes,
    AdNetwork? tvNetwork,
    int tvPopupFrequencyMinutes,
  }) get playbackAdsSelection => (
        network: _playbackPopunderNetwork,
        adsterra: _adsterraPlaybackAds,
        popunders: _popunderAds,
        popupFrequencyMinutes: _playbackPopupFrequencyMinutes,
        tvNetwork: tvPlaybackPopunderNetwork,
        tvPopupFrequencyMinutes: tvPlaybackPopupFrequencyMinutes,
      );

  VastPrerollConfig _vastPreroll = const VastPrerollConfig();
  VastPrerollConfig get vastPreroll => _vastPreroll;

  void setVastPrerollConfig(VastPrerollConfig config) {
    if (config == _vastPreroll) return;
    _vastPreroll = config;
    notifyListeners();
  }

  // Only the selected network's own switch and catalog can activate network
  // requests.
  bool get isNetworkBannerActive => activeBannerAds != null;

  void setBannerAdsConfig(BannerAdsConfig config) {
    if (bannerAdsFor(config.network) == config) return;
    _bannerAds = Map.unmodifiable({..._bannerAds, config.network: config});
    notifyListeners();
  }

  HostedBannerMode _hostedBannerMode = HostedBannerMode.stack;
  HostedBannerMode get hostedBannerMode => _hostedBannerMode;
  bool get isHostedBannerActive =>
      _hostedBannerMode != HostedBannerMode.off && _bannerAdNetwork != 'none';

  void setHostedBannerMode(HostedBannerMode mode) {
    if (_hostedBannerMode == mode) return;
    _hostedBannerMode = mode;
    notifyListeners();
  }

  void setBannerAdNetwork(String network) {
    final sanitized = network.trim().toLowerCase();
    if (_bannerAdNetwork == sanitized) return;
    _bannerAdNetwork = sanitized;
    notifyListeners();
  }

  bool _maintenanceMode = false;
  bool get maintenanceMode => _maintenanceMode;

  String _maintenanceMessage = '';
  String get maintenanceMessage => _maintenanceMessage;

  void setMaintenanceConfiguration({
    required bool enabled,
    required String message,
  }) {
    final normalizedMessage = message.trim();
    if (_maintenanceMode == enabled &&
        _maintenanceMessage == normalizedMessage) {
      return;
    }
    _maintenanceMode = enabled;
    _maintenanceMessage = normalizedMessage;
    notifyListeners();
  }

  bool _isForcedUpdate = false;
  bool get isForcedUpdate => _isForcedUpdate;

  String _latestAppVersion = '';
  String get latestAppVersion => _latestAppVersion;

  int _latestBuildNumber = 0;
  int get latestBuildNumber => _latestBuildNumber;

  int _minimumBuildNumber = 0;
  int get minimumBuildNumber => _minimumBuildNumber;

  String _appDownloadUrl = '';
  String get appDownloadUrl => _appDownloadUrl;

  /// Split-APK links keyed by ABI; see [AppUpdateService.resolveDownloadUrl].
  Map<String, String> _abiDownloadUrls = const {};
  Map<String, String> get abiDownloadUrls => _abiDownloadUrls;

  String _changeLog = '';
  String get changeLog => _changeLog;

  String _tmdbProxy = '';
  String get tmdbProxy => _tmdbProxy;

  /// The Telegram channel Home invites people to join; null hides the invite.
  Uri? _telegramChannelUrl;
  Uri? get telegramChannelUrl => _telegramChannelUrl;

  /// Takes an `https://t.me/...` link (or a `tg:` one); anything else, empty
  /// included, turns the invite off.
  void setTelegramChannelUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    final valid = uri != null &&
        (((uri.scheme == 'https' || uri.scheme == 'http') &&
                uri.host.isNotEmpty) ||
            uri.scheme == 'tg');
    final url = valid ? uri : null;
    if (_telegramChannelUrl == url) return;
    _telegramChannelUrl = url;
    notifyListeners();
  }

  OccasionalThemeCatalog _occasionalThemeCatalog =
      const OccasionalThemeCatalog.disabled();
  bool _usesLocalOccasionalThemeCatalog = false;
  String _selectedOccasionalThemeId = 'automatic';
  bool _occasionalThemeEnabled = true;
  bool _occasionalEffectsEnabled = true;
  bool _ambientModeEnabled = false;
  int _nextAmbientScopeId = 0;
  final Map<int, Color?> _ambientScopes = <int, Color?>{};
  int _nextEffectSuppressionId = 0;
  final Set<int> _effectSuppressionScopes = <int>{};
  Timer? _occasionalThemeBoundaryTimer;

  OccasionalThemeCatalog get occasionalThemeCatalog => _occasionalThemeCatalog;
  String get selectedOccasionalThemeId => _selectedOccasionalThemeId;
  bool get occasionalThemeEnabled => _occasionalThemeEnabled;
  bool get occasionalEffectsEnabled => _occasionalEffectsEnabled;
  bool get ambientModeEnabled => _ambientModeEnabled;
  Color? get activeAmbientColor {
    if (!_ambientModeEnabled || activeOccasionalTheme != null) return null;
    for (final color in _ambientScopes.values.toList().reversed) {
      if (color != null) return color;
    }
    return null;
  }

  List<OccasionalTheme> get availableOccasionalThemes =>
      _occasionalThemeCatalog.themes
          .where((theme) => theme.enabled && theme.userSelectable)
          .toList(growable: false);
  OccasionalTheme? get activeOccasionalTheme => !_occasionalThemeEnabled
      ? null
      : _occasionalThemeCatalog.resolve(
          selectedThemeId: _selectedOccasionalThemeId,
        );
  bool get shouldShowOccasionalEffects {
    final theme = activeOccasionalTheme;
    return theme != null &&
        _occasionalThemeCatalog.effectsEnabled &&
        _occasionalEffectsEnabled &&
        _effectSuppressionScopes.isEmpty &&
        theme.effect.enabled &&
        theme.effect.type != OccasionalEffectType.none;
  }

  String get effectiveLogoUrl {
    final occasionalLogo = activeOccasionalTheme?.logoUrl.trim() ?? '';
    if (occasionalLogo.isNotEmpty) return occasionalLogo;
    return _raven23Logo == 'default' ? '' : _raven23Logo.trim();
  }

  Future<void> getFQUrl() async {
    final instances = await _preferences.getRaven23ApiInstances();
    final url = await _preferences.getRaven23ApiURL();
    _raven23ApiInstances = instances
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    _raven23APIUrl = url.trim().isNotEmpty ? url.trim() : raven23ApiUrl;
    notifyListeners();
  }

  set raven23APIURL(String value) {
    final normalized = value.trim().isEmpty ? raven23ApiUrl : value.trim();
    if (_raven23APIUrl == normalized) return;
    _raven23APIUrl = normalized;
    _preferences.setRaven23APIUrl(normalized);
    notifyListeners();
  }

  set raven23APIInstances(List<String> values) {
    final normalized = values
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    if (listEquals(_raven23ApiInstances, normalized)) return;
    _raven23ApiInstances = normalized;
    _preferences.setRaven23APIInstances(normalized);
    notifyListeners();
  }

  void setRaven23ApiConfig({
    List<String>? instances,
    String? url,
  }) {
    var changed = false;
    if (instances != null) {
      final normalizedInstances = instances
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      if (!listEquals(_raven23ApiInstances, normalizedInstances)) {
        _raven23ApiInstances = normalizedInstances;
        _preferences.setRaven23APIInstances(normalizedInstances);
        changed = true;
      }
    }
    if (url != null) {
      final normalizedUrl = url.trim().isEmpty ? raven23ApiUrl : url.trim();
      if (_raven23APIUrl != normalizedUrl) {
        _raven23APIUrl = normalizedUrl;
        _preferences.setRaven23APIUrl(normalizedUrl);
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
    }
  }

  Future<void> getRAVEN23Logo() async {
    raven23Logo = await _preferences.getRAVEN23Logo();
  }

  set raven23Logo(String value) {
    final normalized = value.trim().isEmpty ? 'default' : value.trim();
    if (_raven23Logo == normalized) return;
    _raven23Logo = normalized;
    _preferences.setRAVEN23Url(normalized);
    notifyListeners();
  }

  set displayWatchNowButton(bool value) {
    _displayWatchNowButton = value;
    notifyListeners();
  }

  set displayDownloadButton(bool value) {
    _displayDownloadButton = value;
    notifyListeners();
  }

  set displayLiveTV(bool value) {
    _displayLiveTV = value;
    notifyListeners();
  }

  set adBlockGateEnabled(bool value) {
    if (_adBlockGateEnabled == value) return;
    _adBlockGateEnabled = value;
    notifyListeners();
  }

  set isForcedUpdate(bool value) {
    _isForcedUpdate = value;
    notifyListeners();
  }

  Future<void> getUpdateConfiguration() async {
    final config = _preferences.getUpdateConfiguration();
    _isForcedUpdate = config['forced'] as bool;
    _latestAppVersion = config['latestVersion'] as String;
    _latestBuildNumber = config['latestBuild'] as int;
    _minimumBuildNumber = config['minimumBuild'] as int;
    _appDownloadUrl = config['downloadUrl'] as String;
    _abiDownloadUrls = config['abiDownloadUrls'] as Map<String, String>;
    _changeLog = config['changeLog'] as String;
    notifyListeners();
  }

  void setUpdateConfiguration({
    required bool forced,
    required String latestVersion,
    required int latestBuild,
    required int minimumBuild,
    required String downloadUrl,
    Map<String, String> abiDownloadUrls = const {},
    required String changeLog,
  }) {
    final normalizedVersion = latestVersion.trim();
    final normalizedDownloadUrl = downloadUrl.trim();
    final normalizedAbiUrls = Map<String, String>.unmodifiable({
      for (final entry in abiDownloadUrls.entries)
        if (entry.value.trim().isNotEmpty) entry.key: entry.value.trim(),
    });
    if (_isForcedUpdate == forced &&
        _latestAppVersion == normalizedVersion &&
        _latestBuildNumber == latestBuild &&
        _minimumBuildNumber == minimumBuild &&
        _appDownloadUrl == normalizedDownloadUrl &&
        mapEquals(_abiDownloadUrls, normalizedAbiUrls) &&
        _changeLog == changeLog) {
      return;
    }
    _isForcedUpdate = forced;
    _latestAppVersion = normalizedVersion;
    _latestBuildNumber = latestBuild;
    _minimumBuildNumber = minimumBuild;
    _appDownloadUrl = normalizedDownloadUrl;
    _abiDownloadUrls = normalizedAbiUrls;
    _changeLog = changeLog;
    _preferences.setUpdateConfiguration(
      forced: forced,
      latestVersion: normalizedVersion,
      latestBuild: latestBuild,
      minimumBuild: minimumBuild,
      downloadUrl: normalizedDownloadUrl,
      abiDownloadUrls: normalizedAbiUrls,
      changeLog: changeLog,
    );
    notifyListeners();
  }

  Future<void> getTmdbProxy() async {
    tmdbProxy = await _preferences.getTmdbProxy();
  }

  set tmdbProxy(String value) {
    _tmdbProxy = value;
    _preferences.setTmdbProxy(value);
    notifyListeners();
  }

  Future<void> getOccasionalTheme({bool preserveSelection = false}) async {
    final storedCatalog = OccasionalThemeCatalog.tryFromJsonString(
      await _preferences.getOccasionalTheme(),
    );
    _usesLocalOccasionalThemeCatalog =
        storedCatalog == null || !storedCatalog.enabled;
    _occasionalThemeCatalog = _usesLocalOccasionalThemeCatalog
        ? OccasionalThemeCatalog.localDefaults()
        : storedCatalog!;
    _selectedOccasionalThemeId =
        (await _preferences.getOccasionalThemeSelection()).trim().toLowerCase();
    _occasionalThemeEnabled = await _preferences.getOccasionalThemeEnabled();
    _occasionalEffectsEnabled =
        await _preferences.getOccasionalEffectsEnabled();
    if (!preserveSelection) _normalizeOccasionalThemeSelection(persist: true);
    _scheduleOccasionalThemeBoundary();
    notifyListeners();
  }

  Future<void> getAmbientMode() async {
    _ambientModeEnabled = await _preferences.getAmbientModeEnabled();
    notifyListeners();
  }

  set ambientModeEnabled(bool value) {
    if (_ambientModeEnabled == value) return;
    _ambientModeEnabled = value;
    _preferences.setAmbientModeEnabled(value);
    notifyListeners();
  }

  int pushAmbientScope() {
    final id = ++_nextAmbientScopeId;
    _ambientScopes[id] = null;
    return id;
  }

  void updateAmbientScope(int id, Color color) {
    if (!_ambientScopes.containsKey(id) || _ambientScopes[id] == color) return;
    _ambientScopes[id] = color;
    notifyListeners();
  }

  void popAmbientScope(int id) {
    if (!_ambientScopes.containsKey(id)) return;
    final wasActive = activeAmbientColor;
    _ambientScopes.remove(id);
    if (wasActive == activeAmbientColor) return;
    notifyListeners();
  }

  int suppressOccasionalEffects() {
    final id = ++_nextEffectSuppressionId;
    final wasSuppressed = _effectSuppressionScopes.isNotEmpty;
    _effectSuppressionScopes.add(id);
    if (!wasSuppressed) notifyListeners();
    return id;
  }

  void releaseOccasionalEffectsSuppression(int id) {
    if (!_effectSuppressionScopes.remove(id)) return;
    if (_effectSuppressionScopes.isEmpty) notifyListeners();
  }

  set occasionalThemeCatalog(OccasionalThemeCatalog value) =>
      applyOccasionalThemeCatalog(value);

  /// Provider switches may temporarily omit a theme the user chose. Resolve
  /// the current catalog normally while keeping that preference for its return.
  void applyOccasionalThemeCatalog(OccasionalThemeCatalog value,
      {bool preserveSelection = false}) {
    // Bootstrap payloads can contain an empty/disabled default catalog when
    // Firebase or the remote seasonal configuration is unavailable. Keep the
    // built-in catalog visible in that case instead of hiding the two settings
    // rows after startup hydration. An enabled remote catalog still wins.
    if (!value.enabled) {
      _usesLocalOccasionalThemeCatalog = true;
      _occasionalThemeCatalog = OccasionalThemeCatalog.localDefaults();
      if (!preserveSelection) {
        _normalizeOccasionalThemeSelection(persist: true);
      }
      _scheduleOccasionalThemeBoundary();
      notifyListeners();
      return;
    }

    _usesLocalOccasionalThemeCatalog = false;
    _occasionalThemeCatalog = value;
    _preferences.setOccasionalTheme(value.toJsonString());
    if (!preserveSelection) _normalizeOccasionalThemeSelection(persist: true);
    _scheduleOccasionalThemeBoundary();
    notifyListeners();
  }

  /// Applies a remotely supplied catalog only when it is structurally valid.
  /// Invalid updates leave the persisted/active catalog untouched so built-in
  /// occasion presets continue to provide the fallback experience.
  bool applyRemoteOccasionalTheme(String json) {
    final catalog = OccasionalThemeCatalog.tryFromJsonString(json);
    if (catalog == null) return false;
    // A disabled/empty remote value must not hide the local seasonal settings
    // when Firebase is intentionally disabled in the development build.
    if (catalog.enabled) {
      occasionalThemeCatalog = catalog;
    } else {
      // Keep local defaults in memory only. Persisting their computed date
      // windows would freeze this year's event boundaries across app upgrades.
      _usesLocalOccasionalThemeCatalog = true;
      _occasionalThemeCatalog = OccasionalThemeCatalog.localDefaults();
      _normalizeOccasionalThemeSelection(persist: true);
      _scheduleOccasionalThemeBoundary();
      notifyListeners();
    }
    return true;
  }

  void selectOccasionalTheme(String id) {
    final normalized = id.trim().toLowerCase();
    if (normalized != 'automatic' &&
        !availableOccasionalThemes.any((theme) => theme.id == normalized)) {
      return;
    }
    if (_selectedOccasionalThemeId == normalized) return;
    _selectedOccasionalThemeId = normalized;
    _preferences.setOccasionalThemeSelection(normalized);
    notifyListeners();
  }

  set occasionalThemeEnabled(bool value) {
    if (_occasionalThemeEnabled == value) return;
    _occasionalThemeEnabled = value;
    _preferences.setOccasionalThemeEnabled(value);
    notifyListeners();
  }

  set occasionalEffectsEnabled(bool value) {
    if (_occasionalEffectsEnabled == value) return;
    _occasionalEffectsEnabled = value;
    _preferences.setOccasionalEffectsEnabled(value);
    notifyListeners();
  }

  void _normalizeOccasionalThemeSelection({required bool persist}) {
    final valid = _selectedOccasionalThemeId == 'automatic' ||
        (_occasionalThemeCatalog.allowUserSelection &&
            availableOccasionalThemes
                .any((theme) => theme.id == _selectedOccasionalThemeId));
    if (valid) return;
    _selectedOccasionalThemeId = 'automatic';
    if (persist) {
      _preferences.setOccasionalThemeSelection('automatic');
    }
  }

  void _scheduleOccasionalThemeBoundary() {
    _occasionalThemeBoundaryTimer?.cancel();
    final now = DateTime.now().toUtc();
    DateTime? boundary;
    for (final theme in _occasionalThemeCatalog.themes) {
      if (!theme.enabled) continue;
      DateTime? candidate;
      if (theme.startsAt != null && now.isBefore(theme.startsAt!.toUtc())) {
        candidate = theme.startsAt!.toUtc();
      } else if (theme.isActiveAt(now) && theme.endsAt != null) {
        candidate = theme.endsAt!.toUtc().add(
              const Duration(milliseconds: 1),
            );
      }
      if (candidate != null &&
          (boundary == null || candidate.isBefore(boundary))) {
        boundary = candidate;
      }
    }
    if (boundary == null) return;
    _occasionalThemeBoundaryTimer = Timer(boundary.difference(now), () {
      if (_usesLocalOccasionalThemeCatalog) {
        // Recompute recurring seasonal dates for the current year rather than
        // leaving the locally generated catalog tied to the previous year.
        _occasionalThemeCatalog = OccasionalThemeCatalog.localDefaults();
      }
      _normalizeOccasionalThemeSelection(persist: true);
      _scheduleOccasionalThemeBoundary();
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _occasionalThemeBoundaryTimer?.cancel();
    super.dispose();
  }
}
