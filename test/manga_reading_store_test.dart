import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/data/sync/library_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:raven23/manga/ui/manga_reading_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MangaReadingStore store;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LibraryScope.enabled = false;
    LibraryScope.activate('guest');
    store = MangaReadingStore.instance;
  });

  group('MangaReadingStore', () {
    test('persists a work-to-source binding', () async {
      const binding = MangaSourceBinding(
        anilistId: 101,
        sourceId: 9001,
        sourceName: 'Example Manga',
        mangaUrl: 'https://source.example/title/solo-leveling',
        mangaTitle: 'Solo Leveling',
        thumbnailUrl: 'https://source.example/cover.jpg',
      );
      await store.saveBinding(binding);
      final restored = await store.bindingFor(101);
      expect(restored?.sourceId, 9001);
      expect(restored?.mangaUrl, binding.mangaUrl);
      expect(restored?.mangaTitle, 'Solo Leveling');
    });

    test(
      'stores a portable source hint without copying the local Mihon ID',
      () async {
        LibraryScope.enabled = true;
        LibraryScope.activate('user:42');
        await store.saveBinding(
          const MangaSourceBinding(
            anilistId: 101,
            sourceId: 9001,
            sourceName: 'Example Manga',
            mangaUrl: 'https://source.example/title/solo-leveling?token=private',
            mangaTitle: 'Solo Leveling',
          ),
        );

        final preferences = await SharedPreferences.getInstance();
        await preferences.remove('raven.manga.source_bindings.v1');

        expect(await store.bindingFor(101), isNull);
        final hint = await store.portableBindingHintFor(101);
        expect(hint?['sourceName'], 'Example Manga');
        expect(hint?['mangaTitle'], 'Solo Leveling');
        expect(hint?['mangaUrl'], 'https://source.example/title/solo-leveling');
        expect(hint, isNot(contains('sourceId')));

        LibraryScope.activate('user:77');
        await store.applyAccountState(<String, dynamic>{
          'schema_version': 1,
          'bindings': <String, dynamic>{
            '101': <String, dynamic>{
              'sourceName': 'Manga Provider',
              'mangaTitle': 'Solo Leveling',
              'mangaUrl': '/series/solo-leveling',
              'thumbnailUrl': '/cover.jpg',
              'updatedAtUtc': 1766620801000,
            },
          },
        });
        final otherOwnerHint = await store.portableBindingHintFor(101);
        expect(otherOwnerHint?['sourceName'], 'Manga Provider');
        expect(otherOwnerHint, isNot(contains('sourceId')));
      },
    );

    test(
      'marking read writes the same portable progress key as page progress',
      () async {
        await store.saveBinding(
          const MangaSourceBinding(
            anilistId: 101,
            sourceId: 9001,
            sourceName: 'Example Manga',
            mangaUrl: '/title/solo-leveling',
            mangaTitle: 'Solo Leveling',
          ),
        );
        await store.setRead(
          anilistId: 101,
          sourceId: 9001,
          chapterUrl: '/chapter/1',
          isRead: true,
        );

        final snapshot = await store.exportAccountState();
        final progress = Map<String, dynamic>.from(snapshot['progress'] as Map);
        expect(progress, contains('101::Example%20Manga::/chapter/1'));
        expect(progress, isNot(contains('101::/chapter/1')));
        final chapter = Map<String, dynamic>.from(
          progress['101::Example%20Manga::/chapter/1'] as Map,
        );
        expect(chapter['sourceName'], 'Example Manga');
        expect(chapter['isRead'], isTrue);
      },
    );

    test('scopes chapter progress by work, source and chapter URL', () async {
      await store.saveProgress(
        anilistId: 101,
        sourceId: 9001,
        chapterUrl: '/chapter/1',
        pageIndex: 7,
        totalPages: 20,
      );
      await store.saveProgress(
        anilistId: 101,
        sourceId: 9002,
        chapterUrl: '/chapter/1',
        pageIndex: 2,
        totalPages: 12,
      );
      final first = await store.progressForChapter(101, 9001, '/chapter/1');
      final second = await store.progressForChapter(101, 9002, '/chapter/1');
      expect(first?.pageIndex, 7);
      expect(second?.pageIndex, 2);
      expect(first?.isRead, isFalse);
    });

    test(
      'serializes concurrent progress writes without losing chapters',
      () async {
        await Future.wait<void>([
          for (var index = 0; index < 32; index++)
            store.saveProgress(
              anilistId: 101,
              sourceId: 9001,
              chapterUrl: '/chapter/$index',
              pageIndex: index,
              totalPages: 40,
            ),
        ]);
        final restored = await store.progressForWork(101, 9001);
        expect(restored, hasLength(32));
        expect(restored['/chapter/31']?.pageIndex, 31);
      },
    );

    test('persists Manga library membership and reading status', () async {
      expect(await store.isSaved(101), isFalse);
      expect(await store.toggleSaved(101), isTrue);
      expect(await store.isSaved(101), isTrue);
      expect(await store.toggleSaved(101), isFalse);
      expect(await store.isSaved(101), isFalse);

      expect(await store.readingStatusFor(101), 'PLANNING');
      await store.saveReadingStatus(101, 'READING');
      expect(await store.readingStatusFor(101), 'READING');
    });

    test('marking unread resets stale read position', () async {
      await store.saveProgress(
        anilistId: 101,
        sourceId: 9001,
        chapterUrl: '/chapter/1',
        pageIndex: 19,
        totalPages: 20,
        isRead: true,
      );
      await store.setRead(
        anilistId: 101,
        sourceId: 9001,
        chapterUrl: '/chapter/1',
        isRead: false,
      );
      final restored = await store.progressForChapter(101, 9001, '/chapter/1');
      expect(restored?.isRead, isFalse);
      expect(restored?.pageIndex, 0);
    });

    test('persists the last successfully used manga source', () async {
      expect(await store.lastGoodMangaSourceId(), isNull);
      await store.rememberLastGoodMangaSourceId(9002);
      expect(await store.lastGoodMangaSourceId(), 9002);
      await store.rememberLastGoodMangaSourceId(0);
      expect(await store.lastGoodMangaSourceId(), 9002);
      await store.clearLastGoodMangaSourceId();
      expect(await store.lastGoodMangaSourceId(), isNull);
    });

    test(
      'persists view, order, selected tab and notification preferences per work',
      () async {
        await store.updateWorkPreferences(
          101,
          (current) => current.copyWith(
            gridView: true,
            ascendingInList: true,
            scanlator: 'Team X',
            selectedTab: 2,
            notifyNewChapters: true,
            lastKnownChapterCount: 18,
            notificationSourceId: 9001,
          ),
        );

        final restored = await store.workPreferencesFor(101);
        expect(restored.gridView, isTrue);
        expect(restored.ascendingInList, isTrue);
        expect(restored.scanlator, 'Team X');
        expect(restored.selectedTab, 2);
        expect(restored.notifyNewChapters, isTrue);
        expect(restored.lastKnownChapterCount, 18);
        expect(restored.notificationSourceId, 9001);

        final otherWork = await store.workPreferencesFor(202);
        expect(otherWork.gridView, isFalse);
        expect(otherWork.selectedTab, 0);
      },
    );

    test('restoring preferences waits for a queued final route save', () async {
      final pending = store.updateWorkPreferences(
        101,
        (current) => current.copyWith(
          gridView: true,
          ascendingInList: false,
          selectedTab: 3,
        ),
      );
      final restored = store.workPreferencesFor(101);
      await pending;
      final value = await restored;
      expect(value.gridView, isTrue);
      expect(value.ascendingInList, isFalse);
      expect(value.selectedTab, 3);
    });

    test(
      'atomic preference updates preserve fields changed by other operations',
      () async {
        await store.updateWorkPreferences(
          101,
          (current) => current.copyWith(gridView: true, ascendingInList: false),
        );
        await store.updateWorkPreferences(
          101,
          (current) => current.copyWith(lastKnownChapterCount: 22),
        );
        final restored = await store.workPreferencesFor(101);
        expect(restored.gridView, isTrue);
        expect(restored.ascendingInList, isFalse);
        expect(restored.lastKnownChapterCount, 22);
      },
    );

    test('keeps pinned Mihon sources in user-selected order', () async {
      expect(await store.togglePinnedMihonSource(9002), isTrue);
      expect(await store.togglePinnedMihonSource(9001), isTrue);
      expect(await store.pinnedMihonSourceOrder(), <int>[9001, 9002]);
      expect(await store.pinnedMihonSourceIds(), <int>{9001, 9002});
      expect(await store.togglePinnedMihonSource(9002), isFalse);
      expect(await store.pinnedMihonSourceOrder(), <int>[9001]);
    });

    test('exports portable Manga state without device-local provider IDs', () async {
      await store.saveBinding(
        const MangaSourceBinding(
          anilistId: 101,
          sourceId: 9001,
          sourceName: 'Example Manga',
          mangaUrl: 'https://source.example/series/solo-leveling?session=private',
          mangaTitle: 'Solo Leveling',
          thumbnailUrl: 'https://source.example/cover.jpg',
        ),
      );
      await store.saveProgress(
        anilistId: 101,
        sourceId: 9001,
        chapterUrl: 'https://source.example/series/chapter-1?token=private',
        pageIndex: 8,
        totalPages: 20,
      );
      await store.toggleSaved(101);
      await store.saveReadingStatus(101, 'READING');
      await store.updateWorkPreferences(
        101,
        (current) => current.copyWith(
          gridView: true,
          notifyNewChapters: true,
          notificationSourceId: 9001,
        ),
      );

      final snapshot = await store.exportAccountState();
      final progress = Map<String, dynamic>.from(
        snapshot['progress'] as Map,
      );
      final stableKey =
          '101::Example%20Manga::https://source.example/series/chapter-1';
      expect(progress, contains(stableKey));
      final chapter = Map<String, dynamic>.from(progress[stableKey] as Map);
      expect(chapter['pageIndex'], 8);
      expect(chapter['chapterUrl'], 'https://source.example/series/chapter-1');
      expect(chapter['sourceName'], 'Example Manga');
      expect(chapter, isNot(contains('sourceId')));

      final bindings = Map<String, dynamic>.from(
        snapshot['bindings'] as Map,
      );
      final binding = Map<String, dynamic>.from(bindings['101'] as Map);
      expect(binding, isNot(contains('sourceId')));
      expect(
        binding['mangaUrl'],
        'https://source.example/series/solo-leveling',
      );

      final saved = Map<String, dynamic>.from(snapshot['saved_works'] as Map);
      expect((saved['101'] as Map)['saved'], isTrue);
      final statuses =
          Map<String, dynamic>.from(snapshot['reading_statuses'] as Map);
      expect((statuses['101'] as Map)['status'], 'READING');
      final workPreferences =
          Map<String, dynamic>.from(snapshot['work_preferences'] as Map);
      final settings = Map<String, dynamic>.from(
        (workPreferences['101'] as Map)['value'] as Map,
      );
      expect(settings['gridView'], isTrue);
      expect(settings, isNot(contains('notificationSourceId')));
    });

    test('restores portable chapter progress for the matching source name', () async {
      await store.saveBinding(
        const MangaSourceBinding(
          anilistId: 101,
          sourceId: 7777,
          sourceName: 'Manga Provider',
          mangaUrl: 'https://provider.example/title',
          mangaTitle: 'Example title',
        ),
      );
      await store.applyAccountState(<String, dynamic>{
        'schema_version': 1,
        'progress': <String, dynamic>{
          '101::Manga%20Provider::/chapter/1': <String, dynamic>{
            'anilistId': 101,
            'chapterUrl': '/chapter/1',
            'sourceName': 'Manga Provider',
            'pageIndex': 11,
            'totalPages': 30,
            'isRead': false,
            'updatedAt': 1766620800000,
          },
        },
      });

      final restored = await store.progressForChapter(
        101,
        7777,
        '/chapter/1',
      );
      expect(restored?.pageIndex, 11);
      expect(restored?.totalPages, 30);
      expect(
        (await store.progressForWork(101, 7777))['/chapter/1']?.pageIndex,
        11,
      );
    });
  });
}
