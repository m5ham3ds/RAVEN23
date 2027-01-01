import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:raven23/constants/app_constants.dart';
import 'package:raven23/data/sync/library_scope.dart';
import 'package:raven23/functions/subtitle_style.dart';
import 'package:raven23/preferences/setting_preferences.dart';
import 'package:raven23/provider/settings_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reloads portable settings when the active account changes', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    LibraryScope.enabled = true;
    LibraryScope.activate('user:42');

    final preferences = SettingsPreferences();
    await preferences.setAppLanguage('fr');
    await preferences.setThemeMode('dark');
    await preferences.setMaterial3Mode(true);
    await preferences.setAdultMode(true);
    await preferences.setCountryName('GB');
    await preferences.setImageQuality('w780/');
    await preferences.setDefaultSubtitle('fr');
    await preferences.setSubtitleMode(true);
    await preferences.setSubtitleStyle(defaultSubtitleTextStyle);
    await preferences.setSubtitleFont(28);
    await preferences.setSubtitleForeground('0xFFFFFFFF');
    await preferences.setSubtitleBackground('0xAA000000');
    await preferences.setSubtitleStrokeEnabled(true);
    await preferences.setSubtitleStrokeColor('0xff102030');
    await preferences.setSubtitleStrokeSize(3.5);
    await preferences.setAppCustomColor(0xFF123456);
    await preferences.setAppColorIndex(2);
    await preferences.setDefaultVideoQuality(3);
    await preferences.setPreferredVidkingAudioLanguage('ja');

    final provider = SettingsProvider();
    addTearDown(provider.dispose);
    var notifications = 0;
    provider.addListener(() => notifications++);

    await provider.reloadAccountScopedValues(expectedOwner: 'user:42');
    expect(provider.appLanguage, 'fr');
    expect(provider.appTheme, 'dark');
    expect(provider.isMaterial3Enabled, isTrue);
    expect(provider.isAdult, isTrue);
    expect(provider.defaultCountry, 'GB');
    expect(provider.imageQuality, 'w780/');
    expect(provider.defaultSubtitleLanguage, 'fr');
    expect(provider.fetchSpecificLangSubs, isTrue);
    expect(provider.subtitleTextStyle, defaultSubtitleTextStyle);
    expect(provider.subtitleFontSize, 28);
    expect(provider.subtitleStrokeEnabled, isTrue);
    expect(provider.subtitleStrokeColor, '0xff102030');
    expect(provider.subtitleStrokeSize, 3.5);
    expect(provider.customAppColor, 0xFF123456);
    expect(provider.appColorIndex, 2);
    expect(provider.defaultVideoResolution, 3);
    expect(provider.preferredVidkingAudioLanguage, 'ja');
    expect(notifications, 1);

    LibraryScope.activate('user:77');
    notifications = 0;
    await provider.reloadAccountScopedValues(expectedOwner: 'user:77');
    expect(provider.appLanguage, 'system');
    expect(provider.appTheme, 'amoled');
    expect(provider.isMaterial3Enabled, isFalse);
    expect(provider.isAdult, isFalse);
    expect(provider.defaultCountry, 'US');
    expect(provider.imageQuality, 'w500/');
    expect(provider.defaultSubtitleLanguage, 'ar');
    expect(provider.fetchSpecificLangSubs, isFalse);
    expect(provider.subtitleStrokeEnabled, isTrue);
    expect(provider.subtitleStrokeColor, '0xff000000');
    expect(provider.subtitleStrokeSize, 1.0);
    expect(provider.customAppColor, 0);
    expect(provider.appColorIndex, -1);
    expect(provider.defaultVideoResolution, 0);
    expect(provider.preferredVidkingAudioLanguage, '');
    expect(notifications, 1);

    LibraryScope.activate('user:42');
    await provider.reloadAccountScopedValues(expectedOwner: 'user:42');
    expect(provider.appLanguage, 'fr');
    expect(provider.appTheme, 'dark');
    expect(provider.subtitleStrokeEnabled, isTrue);
    expect(provider.subtitleStrokeColor, '0xff102030');
    expect(provider.subtitleStrokeSize, 3.5);
    expect(provider.appColorIndex, 2);
    expect(provider.defaultVideoResolution, 3);

    expect(
      sharedPrefsSingleton.getString(SettingsPreferences.THEME_MODE_STATUS),
      isNull,
    );
    LibraryScope.activate('guest');
    LibraryScope.enabled = false;
  });
}
