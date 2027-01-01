import 'package:flutter/material.dart';

class Translation {
  static const all = [Locale('en'), Locale('es'), Locale('ar'), Locale('hi')];

  /// Resolves the saved language choice. In System mode, the first supported
  /// language in the device's preferred locale list wins; English is the
  /// deterministic fallback when none of the device languages is supported.
  static Locale resolveAppLocale(
    String preference,
    Iterable<Locale> deviceLocales,
  ) {
    final normalized = preference.trim().toLowerCase();
    final requestedCode = normalized == 'system'
        ? null
        : normalized.split(RegExp(r'[-_]')).first;

    if (requestedCode != null) {
      for (final supported in all) {
        if (supported.languageCode == requestedCode) return supported;
      }
      return const Locale('en');
    }

    for (final deviceLocale in deviceLocales) {
      final deviceCode = deviceLocale.languageCode.toLowerCase();
      for (final supported in all) {
        if (supported.languageCode == deviceCode) return supported;
      }
    }

    return const Locale('en');
  }
}
