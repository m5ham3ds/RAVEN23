import 'package:flutter/material.dart';

import '../../design/app_palette.dart';

/// Blocks the app shell when Laravel publishes a maintenance window.
class MaintenanceScreen extends StatelessWidget {
  const MaintenanceScreen({
    required this.message,
    this.television = false,
    super.key,
  });

  final String message;
  final bool television;

  @override
  Widget build(BuildContext context) {
    final arabic = Localizations.localeOf(context).languageCode == 'ar';
    final resolvedMessage = message.trim().isNotEmpty
        ? message.trim()
        : arabic
            ? 'نعمل حاليًا على تحسين الخدمة. يرجى المحاولة لاحقًا.'
            : 'We are improving the service. Please try again later.';
    final palette = AppPalette.of(context);

    return Scaffold(
      backgroundColor: palette.page,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Padding(
              padding: EdgeInsets.all(television ? 48 : 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.construction_rounded,
                    size: television ? 76 : 60,
                    color: const Color(0xFFFF0000),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'RAVEN23',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: television ? 30 : 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    arabic ? 'التطبيق في وضع الصيانة' : 'RAVEN23 is under maintenance',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: television ? 25 : 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    resolvedMessage,
                    textAlign: TextAlign.center,
                    textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: television ? 19 : 16,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
