import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/functions/player_subtitle_configuration.dart';
import 'package:raven23/functions/subtitle_style.dart';

void main() {
  test('new default subtitle style matches the requested player settings', () {
    final configuration = buildPlayerSubtitleConfiguration(
      backgroundColor: serializeSubtitleColor(defaultSubtitleBackgroundColor),
      foregroundColor: serializeSubtitleColor(defaultSubtitleForegroundColor),
      fontSize: defaultSubtitleFontSize,
      textStyle: defaultSubtitleTextStyle,
      strokeEnabled: defaultSubtitleStrokeEnabled,
      strokeColor: serializeSubtitleColor(defaultSubtitleStrokeColor),
      strokeSize: defaultSubtitleStrokeSize,
    );

    expect(defaultSubtitleFontSize, 15);
    expect(defaultSubtitleStrokeEnabled, isTrue);
    expect(defaultSubtitleStrokeSize, 1.0);
    expect(configuration.outlineEnabled, isTrue);
    expect(configuration.outlineColor, defaultSubtitleStrokeColor);
    expect(configuration.outlineSize, defaultSubtitleStrokeSize);
    expect(configuration.backgroundColor, Colors.transparent);
    expect(configuration.fontColor, Colors.white);
    expect(configuration.fontSize, 15);
    expect(configuration.fontFamily, 'FigtreeSB');
  });
  test('builds the configured subtitle appearance', () {
    final configuration = buildPlayerSubtitleConfiguration(
      backgroundColor: 'Color(0x80112233)',
      foregroundColor: 'Color(0xffabcdef)',
      fontSize: 24,
      textStyle: 'bold',
      strokeEnabled: true,
      strokeColor: '0xff123456',
      strokeSize: 3.5,
    );

    expect(configuration.backgroundColor, const Color(0x80112233));
    expect(configuration.fontColor, const Color(0xffabcdef));
    expect(configuration.fontSize, 24);
    expect(configuration.fontFamily, 'FigtreeSB');
    expect(configuration.outlineEnabled, isTrue);
    expect(configuration.outlineColor, const Color(0xff123456));
    expect(configuration.outlineSize, 3.5);
  });

  test('uses safe defaults for invalid persisted values', () {
    final configuration = buildPlayerSubtitleConfiguration(
      backgroundColor: 'invalid',
      foregroundColor: '',
      fontSize: 17,
      textStyle: 'unknown',
      strokeEnabled: false,
      strokeColor: 'invalid',
      strokeSize: 100,
    );

    expect(configuration.backgroundColor, Colors.transparent);
    expect(configuration.fontColor, Colors.white);
    expect(configuration.fontFamily, 'FigtreeSB');
    expect(configuration.outlineColor, defaultSubtitleStrokeColor);
    expect(configuration.outlineSize, maximumSubtitleStrokeSize);
  });

  test('reads colors persisted by current Flutter Color.toString', () {
    const selectedColor = Color(0xff443a49);

    expect(
      parseStoredSubtitleColor(
        selectedColor.toString(),
        fallback: Colors.white,
      ),
      selectedColor,
    );
  });

  test('serializes colors without depending on Color.toString', () {
    expect(serializeSubtitleColor(const Color(0x80443a49)), '0x80443a49');
  });

  test('clamps invalid persisted font sizes', () {
    final tooSmall = buildPlayerSubtitleConfiguration(
      backgroundColor: '0x73000000',
      foregroundColor: '0xffffffff',
      fontSize: -1,
      textStyle: 'regular',
      strokeEnabled: false,
      strokeColor: serializeSubtitleColor(defaultSubtitleStrokeColor),
      strokeSize: defaultSubtitleStrokeSize,
    );
    final tooLarge = buildPlayerSubtitleConfiguration(
      backgroundColor: '0x73000000',
      foregroundColor: '0xffffffff',
      fontSize: 100,
      textStyle: 'regular',
      strokeEnabled: false,
      strokeColor: serializeSubtitleColor(defaultSubtitleStrokeColor),
      strokeSize: defaultSubtitleStrokeSize,
    );

    expect(tooSmall.fontSize, minimumSubtitleFontSize);
    expect(tooLarge.fontSize, maximumSubtitleFontSize);
  });

  test('maps light subtitle text to the light app font', () {
    final configuration = buildPlayerSubtitleConfiguration(
      backgroundColor: Colors.black45.toString(),
      foregroundColor: Colors.white.toString(),
      fontSize: 17,
      textStyle: 'light',
      strokeEnabled: false,
      strokeColor: serializeSubtitleColor(defaultSubtitleStrokeColor),
      strokeSize: defaultSubtitleStrokeSize,
    );

    expect(configuration.fontFamily, 'FigtreeLight');
  });
}
