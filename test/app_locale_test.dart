import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/models/translation.dart';

void main() {
  group('Translation.resolveAppLocale', () {
    test('uses the first supported device language in System mode', () {
      expect(
        Translation.resolveAppLocale(
          'system',
          const <Locale>[Locale('fr', 'FR'), Locale('hi', 'IN')],
        ),
        const Locale('hi'),
      );
    });

    test('falls back to English when the device language is unsupported', () {
      expect(
        Translation.resolveAppLocale(
          'system',
          const <Locale>[Locale('fr', 'FR'), Locale('de', 'DE')],
        ),
        const Locale('en'),
      );
    });

    test('uses English when no device locale is available', () {
      expect(
        Translation.resolveAppLocale('system', const <Locale>[]),
        const Locale('en'),
      );
    });

    test('respects a manually selected app language', () {
      expect(
        Translation.resolveAppLocale(
          'es',
          const <Locale>[Locale('ar', 'EG')],
        ),
        const Locale('es'),
      );
    });

    test('normalizes region-tagged manual language values', () {
      expect(
        Translation.resolveAppLocale(
          'hi-IN',
          const <Locale>[Locale('en', 'US')],
        ),
        const Locale('hi'),
      );
    });
  });
}
