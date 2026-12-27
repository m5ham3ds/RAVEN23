import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:raven23/catalog/media_item.dart';
import 'package:raven23/constants/app_constants.dart';
import 'package:raven23/constants/theme_data.dart';
import 'package:raven23/mobile/widgets/continue_sheet.dart';
import 'package:raven23/mobile/widgets/title_sheet.dart';
import 'package:raven23/models/app_colors.dart';
import 'package:raven23/models/movie.dart';
import 'package:raven23/models/recently_watched.dart';
import 'package:raven23/provider/app_dependency_provider.dart';
import 'package:raven23/provider/playlist_provider.dart';
import 'package:raven23/provider/settings_provider.dart';
import 'support/tv_localization.dart';

final _movie = MediaItem.fromMovie(
  Movie(id: 23, title: 'Test movie', releaseDate: '2024-01-01'),
);

Widget _app(Future<void> Function(BuildContext) openSheet) => MultiProvider(
  providers: [
    ChangeNotifierProvider(create: (_) => SettingsProvider()),
    ChangeNotifierProvider(
      create: (_) => AppDependencyProvider()
        ..displayWatchNowButton = true
        ..displayDownloadButton = true,
    ),
    ChangeNotifierProvider(create: (_) => PlaylistProvider()),
  ],
  child: Builder(
    builder: (context) => MaterialApp(
      theme: Styles.themeData(
        appThemeMode: 'dark',
        isM3Enabled: true,
        lightDynamicColor: null,
        darkDynamicColor: null,
        context: context,
        appColor: AppColorsList().appColors(true).first,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => openSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  initializeTvTranslations();

  setUp(() async {
    dotenv.testLoad(fileInput: 'TMDB_API_KEY=key\nRAVEN23_API_URL=x');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  testWidgets('title long-press sheet places Download below Save to a list', (
    tester,
  ) async {
    await tester.pumpWidget(_app((context) => showTitleSheet(context, _movie)));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final save = find.text(tr('playlist_save_to'));
    final download = find.text(tr('download_action'));
    expect(save, findsOneWidget);
    expect(download, findsOneWidget);
    expect(
      tester.getTopLeft(download).dy,
      greaterThan(tester.getBottomRight(save).dy),
    );
  });

  testWidgets(
    'Continue Watching sheet places Download below Resume and before Details',
    (tester) async {
      final watchedMovie = MediaItem.fromRecentMovie(
        RecentMovie(
          backdropPath: null,
          dateTime: '2026-12-20',
          elapsed: 900,
          id: 23,
          posterPath: null,
          releaseYear: 2024,
          remaining: 1800,
          title: 'Test movie',
        ),
      );

      await tester.pumpWidget(
        _app((context) => showContinueSheet(context, watchedMovie)),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final resume = find.text(tr('resume_title'));
      final download = find.text(tr('download_action'));
      final details = find.text(tr('details'));
      final remove = find.text(tr('remove_from_row'));
      expect(resume, findsOneWidget);
      expect(download, findsOneWidget);
      expect(details, findsOneWidget);
      expect(remove, findsOneWidget);
      expect(
        tester.getTopLeft(download).dy,
        greaterThan(tester.getBottomRight(resume).dy),
      );
      expect(
        tester.getTopLeft(details).dy,
        greaterThan(tester.getBottomRight(download).dy),
      );
    },
  );
}
