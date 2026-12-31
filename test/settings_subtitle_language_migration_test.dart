import 'package:raven23/constants/app_constants.dart';
import 'package:raven23/preferences/setting_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  test('applies the new subtitle defaults once for pre-release installs', () async {
    await sharedPrefsSingleton.setInt(
      SettingsPreferences.SUBTITLE_FONT_SIZE,
      17,
    );
    await sharedPrefsSingleton.setString(
      SettingsPreferences.SUBTITLE_BACKGROUND_COLOR,
      '0x73000000',
    );
    await sharedPrefsSingleton.setString(
      SettingsPreferences.SUBTITLE_TEXT_STYLE,
      'regular',
    );
    await sharedPrefsSingleton.setBool(SettingsPreferences.SUBTITLE_MODE, true);
    await sharedPrefsSingleton.setString(
      SettingsPreferences.DEFAULT_SUBTITLE_V3,
      'fr',
    );

    final preferences = SettingsPreferences();
    await preferences.applyPlayerSubtitleDefaultsIfNeeded();

    expect(await preferences.subtitleFont(), 15);
    expect(await preferences.subtitleForeground(), '0xffffffff');
    expect(await preferences.subtitleBackground(), '0x00000000');
    expect(await preferences.getSubtitleStyle(), 'bold');
    expect(await preferences.getSubLanguage(), 'ar');
    expect(await preferences.getSubtitleMode(), isFalse);
    expect(await preferences.getAppColorIndex(), -1);

    // The one-time initializer must not overwrite a later user selection.
    await preferences.setSubtitleFont(22);
    await preferences.applyPlayerSubtitleDefaultsIfNeeded();
    expect(await preferences.subtitleFont(), 22);
  });


  test('migrates playback defaults once and preserves later selections', () async {
    await sharedPrefsSingleton.setInt(SettingsPreferences.SEEK_PREFERENCE, 10);
    await sharedPrefsSingleton.setInt(SettingsPreferences.PLAYER_STYLE_INDEX, 1);

    final preferences = SettingsPreferences();
    await preferences.applyPlayerPlaybackDefaultsIfNeeded();

    expect(await preferences.getSeekDuraion(), 5);
    expect(await preferences.getPlayerStyleIndex(), 2);
    expect(await preferences.getPlayerAmbientGlowEnabled(), isTrue);
    expect(await preferences.getMaxBuffer(), 120000);

    await preferences.setSeekDuration(15);
    await preferences.setPlayerStyleIndex(1);
    await preferences.setPlayerAmbientGlowEnabled(false);
    await preferences.applyPlayerPlaybackDefaultsIfNeeded();

    expect(await preferences.getSeekDuraion(), 15);
    expect(await preferences.getPlayerStyleIndex(), 1);
    expect(await preferences.getPlayerAmbientGlowEnabled(), isFalse);
  });

  test('preserves an explicitly disabled ambient glow preference', () async {
    await sharedPrefsSingleton.setBool(
      SettingsPreferences.PLAYER_AMBIENT_GLOW_ENABLED,
      false,
    );
    final preferences = SettingsPreferences();
    await preferences.applyPlayerPlaybackDefaultsIfNeeded();
    expect(await preferences.getPlayerAmbientGlowEnabled(), isFalse);
  });

  test('fresh installs receive the requested player defaults', () async {
    final preferences = SettingsPreferences();
    await preferences.applyPlayerPlaybackDefaultsIfNeeded();

    expect(await preferences.getSeekDuraion(), 5);
    expect(await preferences.getPlayerStyleIndex(), 2);
    expect(await preferences.getPlayerAmbientGlowEnabled(), isTrue);
    expect(await preferences.getMaxBuffer(), 120000);
  });

  test('uses Arabic as the new default and persists the migration', () async {
    final preferences = SettingsPreferences();
    expect(await preferences.getSubLanguage(), 'ar');
    expect(
      sharedPrefsSingleton.getString(SettingsPreferences.DEFAULT_SUBTITLE_V3),
      'ar',
    );
  });

  test('uses 15 as the Player Settings text-size default', () async {
    final preferences = SettingsPreferences();
    expect(await preferences.subtitleFont(), 15);
  });

  test('preserves a saved text size when the default changes', () async {
    await sharedPrefsSingleton.setInt(
      SettingsPreferences.PLAYER_SUBTITLE_DEFAULTS_VERSION,
      2,
    );
    await sharedPrefsSingleton.setInt(SettingsPreferences.SUBTITLE_FONT_SIZE, 19);

    final preferences = SettingsPreferences();
    await preferences.applyPlayerSubtitleDefaultsIfNeeded();

    expect(await preferences.subtitleFont(), 19);
  });

  test('migrates the inherited old default size 12 to 15', () async {
    await sharedPrefsSingleton.setInt(
      SettingsPreferences.PLAYER_SUBTITLE_DEFAULTS_VERSION,
      2,
    );
    await sharedPrefsSingleton.setInt(SettingsPreferences.SUBTITLE_FONT_SIZE, 12);

    final preferences = SettingsPreferences();
    await preferences.applyPlayerSubtitleDefaultsIfNeeded();

    expect(await preferences.subtitleFont(), 15);
  });

  test('migrates the previous inherited English default to Arabic', () async {
    await sharedPrefsSingleton.setString(
      SettingsPreferences.DEFAULT_SUBTITLE,
      'en',
    );
    final preferences = SettingsPreferences();
    expect(await preferences.getSubLanguage(), 'ar');
    expect(
      sharedPrefsSingleton.getString(SettingsPreferences.DEFAULT_SUBTITLE),
      'ar',
    );
  });

  test('preserves a previously selected non-English subtitle language', () async {
    await sharedPrefsSingleton.setString(
      SettingsPreferences.DEFAULT_SUBTITLE,
      'fr',
    );
    final preferences = SettingsPreferences();
    expect(await preferences.getSubLanguage(), 'fr');
  });

  test('preserves the explicit Any language choice', () async {
    final preferences = SettingsPreferences();
    await preferences.setDefaultSubtitle('');
    expect(await preferences.getSubLanguage(), '');
  });

  test('does not overwrite a language already saved in version three', () async {
    await sharedPrefsSingleton.setString(
      SettingsPreferences.DEFAULT_SUBTITLE_V3,
      'it',
    );
    final preferences = SettingsPreferences();
    expect(await preferences.getSubLanguage(), 'it');
  });
}
