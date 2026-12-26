import 'dart:async';

import 'package:raven23/models/offline_download.dart';
import 'package:raven23/functions/video_utils.dart';
import 'package:raven23/provider/offline_download_provider.dart';
import 'package:raven23/screens/common/downloads_screen.dart';
import 'package:raven23/screens/common/download_selection_sheets.dart';
import 'package:raven23/services/offline_download_service.dart';
import 'package:raven23/video_providers/names.dart';
import 'package:raven23/video_providers/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  group('offlineEnqueueErrorMessage', () {
    test('names the title when it is already downloaded', () {
      final error = PlatformException(
        code: 'ALREADY_DOWNLOADED',
        message: 'This title is already downloaded.',
      );

      expect(isAlreadyDownloaded(error), isTrue);
      expect(
        offlineEnqueueErrorMessage(error, title: 'Example'),
        'Example is already downloaded. Watch it in Downloads.',
      );
    });

    test('never shows the raw platform exception', () {
      final message = offlineEnqueueErrorMessage(
        PlatformException(code: 'ENQUEUE_FAILED', message: 'boom'),
        title: 'Example',
      );

      expect(message, isNot(contains('PlatformException')));
      expect(isAlreadyDownloaded(StateError('boom')), isFalse);
    });
  });

  group('download source identity', () {
    final provider = VideoProvider.scraper(id: 'original', name: 'Provider');
    final links = [
      RegularVideoLinks(
          url: 'https://example.test/one', quality: '720p', server: 'one'),
      RegularVideoLinks(
          url: 'https://example.test/two', quality: '720p', server: 'two'),
    ];
    test(
        'saves API quality and server independently of duplicate display labels',
        () {
      final source = OfflineDownloadSource.forSelection(
        provider: provider,
        apiBaseUrl: 'https://api.test/api/v2',
        links: links,
        url: 'https://example.test/two',
      )!;
      expect(source.toMap(), containsPair('providerId', 'original'));
      expect(source.toMap(), containsPair('server', 'two'));
      expect(source.toMap(), containsPair('quality', '720p'));
      final request = OfflineDownloadRequest(
        id: 'movie_42',
        url: links.last.url!,
        format: 'hls',
        title: 'Movie',
        mediaType: 'movie',
        quality: '720p · two',
        source: source,
      );
      expect(request.toMap()['source'], source.toMap());
    });
    test('does not invent recovery metadata for missing or ambiguous sources',
        () {
      for (final candidates in [
        <RegularVideoLinks>[],
        [links.first, links.first]
      ]) {
        expect(
            OfflineDownloadSource.forSelection(
                provider: provider,
                apiBaseUrl: 'https://api.test',
                links: candidates,
                url: links.first.url!),
            isNull);
      }
      final vixLink = RegularVideoLinks(
        url: 'https://cdn.vixsrc.to/master.m3u8?token=old',
        quality: 'auto',
        isM3U8: true,
      );
      final vixSource = OfflineDownloadSource.forSelection(
        provider: VideoProvider.directVixSrc,
        apiBaseUrl: 'https://api.test',
        links: [vixLink],
        url: vixLink.url!,
      );
      expect(vixSource, isNotNull);
      expect(vixSource!.resolverType, 'vixsrc');
      expect(vixSource.providerId, 'vixsrc');
      expect(vixSource.apiBaseUrl, 'https://vixsrc.to');
      expect(vixSource.quality, 'auto');
      expect(
        OfflineDownloadSource.forSelection(
          provider: VideoProvider.directVixSrc,
          apiBaseUrl: 'https://api.test',
          links: [vixLink, vixLink],
          url: vixLink.url!,
        ),
        isNull,
      );
    });
  });

  group('OfflineStorageSnapshot', () {
    test('requires the estimate plus a 200 MiB safety reserve', () {
      const reserve = OfflineStorageSnapshot.minimumReserveBytes;
      expect(
        const OfflineStorageSnapshot(
          availableBytes: reserve,
          totalBytes: 2 * 1024 * 1024 * 1024,
        ).hasRoomFor(null),
        isFalse,
      );
      expect(
        const OfflineStorageSnapshot(
          availableBytes: reserve + 100 * 1024 * 1024 + 1,
          totalBytes: 2 * 1024 * 1024 * 1024,
        ).hasRoomFor(100 * 1024 * 1024),
        isTrue,
      );
    });
  });

  group('OfflineDownload', () {
    test('decodes progress, metadata, and state from the platform map', () {
      final item = OfflineDownload.fromMap({
        'id': 'movie_42',
        'title': 'Example',
        'subtitle': 'Director cut',
        'mediaType': 'movie',
        'quality': '1080p',
        'state': 'downloading',
        'progress': 47.5,
        'bytesDownloaded': 1024,
        'contentLength': 4096,
        'estimatedDownloadBytes': 8192,
        'createdAt': 1234,
        'posterUrl': 'https://example.test/poster.jpg',
        'streamIdentity': {
          'server': 'Sova',
          'providerCode': 'unified:sova',
          'quality': '1080p',
        },
      });

      expect(item.id, 'movie_42');
      expect(item.streamIdentity['server'], 'Sova');
      expect(item.streamIdentity['quality'], '1080p');
      expect(item.state, OfflineDownloadState.downloading);
      expect(item.progress, 47.5);
      expect(item.isActive, isTrue);
      expect(item.isComplete, isFalse);
      expect(item.createdAt.millisecondsSinceEpoch, 1234);
      expect(item.totalBytes, 4096);
      expect(item.estimatedDownloadBytes, 8192);
      expect(item.totalBytesIsEstimated, isFalse);
      expect(item.subtitleRequested, isFalse);
      expect(item.seasonEpisodes, isEmpty);
    });

    test('restores full episode and season metadata from the native snapshot', () {
      final item = OfflineDownload.fromMap({
        'id': 'tv_7_s2_e3',
        'title': 'Example show',
        'mediaType': 'episode',
        'state': 'completed',
        'seasonNumber': 2,
        'episodeNumber': 3,
        'subtitleRequested': true,
        'subtitleStatus': 'ready',
        'seriesPosterPath': '/series.jpg',
        'seriesBackdropPath': '/backdrop.jpg',
        'seasonEpisodes': [
          {
            'episodeId': 703,
            'episodeName': 'A New Adventure',
            'episodeNumber': 3,
            'seasonNumber': 2,
            'stillPath': '/episode.jpg',
            'runtime': 25,
            'overview': 'A full episode summary.',
            'voteAverage': 8.4,
          },
        ],
        'allSeasons': [
          {
            'seasonNumber': 2,
            'seasonName': 'Season Two',
            'episodeCount': 12,
            'posterPath': '/season.jpg',
            'overview': 'Season summary.',
          },
        ],
      });

      expect(item.subtitleRequested, isTrue);
      expect(item.subtitleStatus, 'ready');
      expect(item.seriesPosterPath, '/series.jpg');
      expect(item.seriesBackdropPath, '/backdrop.jpg');
      expect(item.seasonEpisodes.single['stillPath'], '/episode.jpg');
      expect(item.seasonEpisodes.single['voteAverage'], 8.4);
      expect(item.allSeasons.single['seasonName'], 'Season Two');
    });

    test('normalizes invalid platform progress', () {
      final item = OfflineDownload.fromMap({
        'id': 'movie_1',
        'progress': 140,
        'state': 'completed',
      });

      expect(item.progress, 100);
      expect(item.isComplete, isTrue);
    });

    test('estimates adaptive stream size while content length is unknown', () {
      final item = OfflineDownload.fromMap({
        'id': 'movie_2',
        'progress': 25,
        'bytesDownloaded': 50 * 1024 * 1024,
        'contentLength': -1,
        'state': 'downloading',
      });

      expect(item.totalBytes, 200 * 1024 * 1024);
      expect(item.totalBytesIsEstimated, isTrue);
    });

    test('serializes automatic audio, expected duration, and selected external subtitle', () {
      const request = OfflineDownloadRequest(
        id: 'tv_7_s1_e2',
        url: 'https://example.test/master.m3u8',
        format: 'hls',
        title: 'Example show',
        mediaType: 'episode',
        quality: '1080p',
        maxVideoHeight: 1080,
        selectedVideoHeight: 1080,
        audioLanguages: ['ja', 'en'],
        expectedDurationMs: 1_320_000,
        estimatedDownloadBytes: 80 * 1024 * 1024,
        subtitleTrackName: 'Arabic',
        subtitleTrackFormat: 'srt',
        subtitleTrackContent: 'WEBVTT\\n\\n00:00:01.000 --> 00:00:02.000\\nمرحبا',
      );

      final payload = request.toMap();
      expect(payload['audioLanguages'], ['ja', 'en']);
      expect(payload['maxVideoHeight'], 1080);
      expect(payload['selectedVideoHeight'], 1080);
      expect(payload['expectedDurationMs'], 1_320_000);
      expect(payload['estimatedDownloadBytes'], 80 * 1024 * 1024);
      expect(payload['subtitleTrackName'], 'Arabic');
      expect(payload['subtitleTrackFormat'], 'srt');
      expect(payload['subtitleTrackContent'], contains('WEBVTT'));
    });

    test('serializes the full season and episode metadata for offline cards', () {
      const request = OfflineDownloadRequest(
        id: 'tv_7_s2_e3',
        url: 'https://example.test/episode.mp4',
        format: 'mp4',
        title: 'Example show',
        mediaType: 'episode',
        quality: '720p',
        seasonEpisodes: [
          {
            'episodeId': 703,
            'episodeName': 'A New Adventure',
            'episodeNumber': 3,
            'seasonNumber': 2,
            'stillPath': '/episode.jpg',
            'runtime': 25,
            'overview': 'A full episode summary.',
            'voteAverage': 8.4,
          },
        ],
        allSeasons: [
          {
            'seasonNumber': 2,
            'seasonName': 'Season Two',
            'episodeCount': 12,
            'posterPath': '/season.jpg',
            'overview': 'Season summary.',
          },
        ],
        seriesPosterPath: '/series.jpg',
        seriesBackdropPath: '/backdrop.jpg',
      );

      final payload = request.toMap();
      expect(payload['seasonEpisodes'], hasLength(1));
      expect((payload['seasonEpisodes'] as List).single['voteAverage'], 8.4);
      expect((payload['allSeasons'] as List).single['seasonName'], 'Season Two');
      expect(payload['seriesPosterPath'], '/series.jpg');
      expect(payload['seriesBackdropPath'], '/backdrop.jpg');
    });

    test('serializes the canonical export title independently of display subtitle', () {
      const request = OfflineDownloadRequest(
        id: 'tv_7_s1_e2',
        url: 'https://example.test/master.m3u8',
        format: 'hls',
        title: 'ONE PIECE',
        subtitle: 'S02 • E07 The Adventure Begins • From Server Alpha',
        exportTitle: 'ONE PIECE',
        mediaType: 'episode',
        quality: '1080p',
        seasonNumber: 2,
        episodeNumber: 7,
      );

      final payload = request.toMap();
      expect(payload['title'], 'ONE PIECE');
      expect(payload['exportTitle'], 'ONE PIECE');
      expect(payload['seasonNumber'], 2);
      expect(payload['episodeNumber'], 7);
      expect(payload['subtitle'], contains('The Adventure Begins'));
    });

    test('encodes every source field needed by the native downloader', () {
      const request = OfflineDownloadRequest(
        id: 'tv_7_s1_e2',
        url: 'https://example.test/master.m3u8',
        format: 'hls',
        title: 'Example show',
        subtitle: 'S01 • E02',
        mediaType: 'episode',
        quality: '720p',
        maxVideoHeight: 720,
        headers: {'Referer': 'https://provider.test/'},
        streamIdentity: {
          'server': 'Jett',
          'providerCode': 'unified:jett',
          'sourceProviderCode': 'unified:sources',
          'sourceKey': 'source-key-720',
          'quality': '720p',
          'format': 'hls',
        },
      );

      expect(request.toMap(), containsPair('format', 'hls'));
      expect(
        request.toMap()['streamIdentity'],
        containsPair('server', 'Jett'),
      );
      expect(request.toMap(), containsPair('maxVideoHeight', 720));
      expect(
        request.toMap()['headers'],
        {'Referer': 'https://provider.test/'},
      );
    });
  });

  testWidgets('native save result map is decoded as a successful copy', (tester) async {
    const channel = MethodChannel('com.m5ham3ds.raven23/stream_downloads');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'saveCopy') {
        return <String, Object?>{
          'saved': true,
          'videoUri': 'content://media/external/video/media/1',
          'subtitleSaved': true,
          'subtitleUri': 'content://media/external/file/2',
          'copiedDirectlyFromCache': true,
        };
      }
      return null;
    });
    expect(
      await OfflineDownloadService.instance.saveCopy('movie_1'),
      isTrue,
    );
    expect(calls.single.method, 'saveCopy');
    expect(calls.single.arguments, {'id': 'movie_1'});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('streaming and downloads share provider header inference', () {
    expect(
      VideoUtils.inferVideoHeaders(
          'https://vixsrc.to/playlist/123')?['referer'],
      'https://vixsrc.to/',
    );
    expect(
      VideoUtils.inferVideoHeaders('https://cdn.example.test/master.m3u8'),
      isNull,
    );
  });

  group('OfflineDownloadProvider', () {
    test('loads, sorts, and receives live progress updates', () async {
      final gateway = _FakeGateway([
        _download('older', createdAt: 1),
        _download('newer', createdAt: 2),
      ]);
      final provider = OfflineDownloadProvider(service: gateway);

      await provider.initialize();
      expect(provider.downloads.map((item) => item.id), ['newer', 'older']);

      gateway.emit([
        _download(
          'newer',
          createdAt: 2,
          state: OfflineDownloadState.downloading,
          progress: 60,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);

      expect(provider.downloads.single.progress, 60);
      expect(provider.downloads.single.isActive, isTrue);
      provider.dispose();
    });

    test('forwards queue controls to the platform gateway', () async {
      final gateway = _FakeGateway(const []);
      final provider = OfflineDownloadProvider(service: gateway);
      await provider.initialize();

      await provider.pause('a');
      await provider.resume('a');
      await provider.retry('a');
      await provider.remove('a');

      expect(
          gateway.operations, ['pause:a', 'resume:a', 'retry:a', 'remove:a']);
      provider.dispose();
    });
  });

  testWidgets('downloads page displays progress and exposes pause control',
      (tester) async {
    final gateway = _FakeGateway([
      _download(
        'movie_9',
        createdAt: 10,
        state: OfflineDownloadState.downloading,
        progress: 42,
        bytesDownloaded: 42 * 1024 * 1024,
        contentLength: 100 * 1024 * 1024,
        networkRateBytesPerSecond: 2 * 1024 * 1024,
      ),
    ]);
    final provider = OfflineDownloadProvider(service: gateway);
    await provider.initialize();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );

    expect(find.text('movie_9'), findsOneWidget);
    expect(find.textContaining('42%'), findsOneWidget);
    expect(find.text('Downloading'), findsOneWidget);
    expect(find.text('100.0 MB'), findsOneWidget);
    expect(find.text('2.0 MB/s'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('download-actions-movie_9')));
    await tester.pumpAndSettle();
    expect(find.text('Pause download'), findsOneWidget);
    expect(find.text('Delete download'), findsOneWidget);
    await tester.tap(find.text('Pause download'));
    await tester.pumpAndSettle();

    expect(gateway.operations, contains('pause:movie_9'));
    provider.dispose();
  });

  testWidgets('completed download exposes external player and save actions',
      (tester) async {
    final gateway = _FakeGateway([
      _download(
        'movie_10',
        createdAt: 10,
        state: OfflineDownloadState.completed,
        progress: 100,
        bytesDownloaded: 100 * 1024 * 1024,
        contentLength: 100 * 1024 * 1024,
      ),
    ]);
    final provider = OfflineDownloadProvider(service: gateway);
    await provider.initialize();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('download-actions-movie_10')));
    await tester.pumpAndSettle();
    expect(find.text('Open with another player'), findsOneWidget);
    expect(find.text('Save a copy'), findsOneWidget);

    await tester.tap(find.text('Open with another player'));
    await tester.pumpAndSettle();
    expect(gateway.operations, contains('openExternal:movie_10'));
    provider.dispose();
  });

  testWidgets('save copy requires confirmation before writing to DCIM', (tester) async {
    final gateway = _FakeGateway([
      _download(
        'movie_save_confirm',
        createdAt: 1,
        state: OfflineDownloadState.completed,
        progress: 100,
        bytesDownloaded: 1024,
        contentLength: 1024,
      ),
    ]);
    final provider = OfflineDownloadProvider(service: gateway);
    await provider.initialize();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('download-actions-movie_save_confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save a copy'));
    await tester.pumpAndSettle();

    expect(find.text('Save video to your phone?'), findsOneWidget);
    expect(find.textContaining('DCIM/RAVEN23/MOVIES'), findsOneWidget);
    expect(gateway.operations, isNot(contains('saveCopy:movie_save_confirm')));

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(gateway.operations, contains('saveCopy:movie_save_confirm'));
    provider.dispose();
  });

  testWidgets('canceling delete confirmation keeps the downloaded video', (tester) async {
    final gateway = _FakeGateway([
      _download(
        'movie_delete_confirm',
        createdAt: 2,
        state: OfflineDownloadState.completed,
        progress: 100,
        bytesDownloaded: 1024,
        contentLength: 1024,
      ),
    ]);
    final provider = OfflineDownloadProvider(service: gateway);
    await provider.initialize();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('download-actions-movie_delete_confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete download'));
    await tester.pumpAndSettle();

    expect(find.text('Delete download?'), findsOneWidget);
    expect(gateway.operations, isNot(contains('remove:movie_delete_confirm')));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(gateway.operations, isNot(contains('remove:movie_delete_confirm')));
    expect(provider.downloadForId('movie_delete_confirm'), isNotNull);
    provider.dispose();
  });

  testWidgets('status chips are neutral, except a failure in the error colour',
      (tester) async {
    final gateway = _FakeGateway([
      _download(
        'movie_11',
        createdAt: 11,
        state: OfflineDownloadState.completed,
        progress: 100,
      ),
      _download('movie_12', createdAt: 12, state: OfflineDownloadState.failed),
    ]);
    final provider = OfflineDownloadProvider(service: gateway);
    await provider.initialize();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: DownloadsScreen()),
      ),
    );

    final colors =
        Theme.of(tester.element(find.byType(DownloadsScreen))).colorScheme;
    final downloaded = tester.widget<Text>(find.text('Downloaded'));
    final failed = tester.widget<Text>(find.text('Failed'));
    expect(downloaded.style?.color, isNot(colors.primary));
    expect(failed.style?.color, colors.error);
    provider.dispose();
  });

  testWidgets('download sheets return the selected provider and resolution',
      (tester) async {
    VideoProvider? selectedProvider;
    String? selectedResolution;
    final providers = [
      VideoProvider.scraper(id: 'alpha', name: 'Provider Alpha'),
      VideoProvider.directVixSrc,
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () async {
                    selectedProvider =
                        await DownloadSelectionSheets.showProvider(
                      context,
                      providers: providers,
                    );
                  },
                  child: const Text('Select provider'),
                ),
                TextButton(
                  onPressed: () async {
                    selectedResolution =
                        await DownloadSelectionSheets.showResolution(
                      context,
                      resolutions: const ['1080p', '720p'],
                      providerName: 'Provider Alpha',
                      estimatedSizes: const {
                        '1080p': 1610612736,
                        '720p': null,
                      },
                    );
                  },
                  child: const Text('Select resolution'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Select provider'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Provider Alpha'));
    await tester.pumpAndSettle();
    expect(selectedProvider?.codeName, 'scraper:alpha');

    await tester.tap(find.text('Select resolution'));
    await tester.pumpAndSettle();
    // Translated strings come back as their keys in tests.
    expect(find.text('download_from_provider'), findsOneWidget);
    expect(find.text('~1.5 GB'), findsOneWidget);
    expect(find.text('size_unknown'), findsOneWidget);
    await tester.tap(find.text('720p'));
    await tester.pumpAndSettle();
    expect(selectedResolution, '720p');
  });
}

OfflineDownload _download(
  String id, {
  required int createdAt,
  OfflineDownloadState state = OfflineDownloadState.queued,
  double progress = 0,
  int bytesDownloaded = 0,
  int contentLength = -1,
  double networkRateBytesPerSecond = 0,
}) {
  return OfflineDownload(
    id: id,
    title: id,
    mediaType: 'movie',
    quality: '720p',
    state: state,
    progress: progress,
    bytesDownloaded: bytesDownloaded,
    contentLength: contentLength,
    createdAt: DateTime.fromMillisecondsSinceEpoch(createdAt),
    networkRateBytesPerSecond: networkRateBytesPerSecond,
  );
}

class _FakeGateway implements OfflineDownloadGateway {
  _FakeGateway(this.items);

  List<OfflineDownload> items;
  final operations = <String>[];
  final _events = StreamController<List<OfflineDownload>>.broadcast();

  void emit(List<OfflineDownload> downloads) => _events.add(downloads);

  @override
  Stream<List<OfflineDownload>> get downloadEvents => _events.stream;

  @override
  Future<List<OfflineDownload>> getDownloads() async => items;

  @override
  Future<OfflineStorageSnapshot> getStorageSnapshot() async =>
      const OfflineStorageSnapshot(
        availableBytes: 4 * 1024 * 1024 * 1024,
        totalBytes: 8 * 1024 * 1024 * 1024,
      );

  @override
  Future<void> enqueue(OfflineDownloadRequest request) async {
    operations.add('enqueue:${request.id}');
  }

  @override
  Future<void> pause(String id) async => operations.add('pause:$id');

  @override
  Future<void> remove(String id) async => operations.add('remove:$id');

  @override
  Future<void> resume(String id) async => operations.add('resume:$id');

  @override
  Future<void> retry(String id) async => operations.add('retry:$id');

  @override
  Future<OfflineExportProgress> getExportProgress(String id) async =>
      const OfflineExportProgress(state: 'idle');

  @override
  Future<String> prepareForPlayback(String id) async {
    operations.add('prepareForPlayback:$id');
    return '/tmp/$id.mp4';
  }

  @override
  Future<void> openExternal(String id) async =>
      operations.add('openExternal:$id');

  @override
  Future<bool> saveCopy(String id) async {
    operations.add('saveCopy:$id');
    return true;
  }
}
