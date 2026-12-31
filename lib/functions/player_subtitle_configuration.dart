import 'package:better_player_plus/better_player_plus.dart';

import 'subtitle_style.dart';

/// Builds a Better Player subtitle appearance from the persisted app settings.
BetterPlayerSubtitlesConfiguration buildPlayerSubtitleConfiguration({
  required String backgroundColor,
  required String foregroundColor,
  required int fontSize,
  required String textStyle,
  required bool strokeEnabled,
  required String strokeColor,
  required double strokeSize,
}) {
  return BetterPlayerSubtitlesConfiguration(
    backgroundColor: parseStoredSubtitleColor(
      backgroundColor,
      fallback: defaultSubtitleBackgroundColor,
    ),
    fontColor: parseStoredSubtitleColor(
      foregroundColor,
      fallback: defaultSubtitleForegroundColor,
    ),
    fontFamily: subtitleFontFamily(textStyle),
    outlineEnabled: strokeEnabled,
    outlineColor: parseStoredSubtitleColor(
      strokeColor,
      fallback: defaultSubtitleStrokeColor,
    ),
    outlineSize: normalizeSubtitleStrokeSize(strokeSize),
    fontSize: normalizeSubtitleFontSize(fontSize).toDouble(),
  );
}
