import 'package:raven23/core/cache/cache_policy.dart';
import 'package:raven23/data/models/auth_requests.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/data/models/announcement.dart';
import 'package:raven23/data/repositories/announcement_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/session_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SessionHarness h;

  setUp(() async => h = await SessionHarness.create());
  tearDown(() => h.dispose());

  Future<void> signIn({int id = 7}) async {
    h.adapter.enqueueJson(authFixture(id: id));
    expect(
      await h.session.signIn(
        const LoginRequest(email: 'announcements@example.com', password: 'password'),
      ),
      isA<Ok>(),
    );
  }

  test('reads authenticated unread announcements using the Laravel contract', () async {
    await signIn();
    const unreadId = '4e08b9e4-9ef6-4b90-9c7c-4b8a37f55d22';
    const readId = 'd08f6f6b-ffae-45cc-8e1e-9f99b2f2f55a';
    h.adapter.enqueueJson({
      'success': true,
      'data': {
        'items': [
          {
            'id': unreadId,
            'title': 'Welcome',
            'body': null,
            'category': 'update',
            'read_at': null,
          },
          {
            'id': readId,
            'title': 'Already read',
            'body': 'Do not display again',
            'read_at': '2026-12-30T12:00:00Z',
          },
        ],
      },
    });

    final result = await AnnouncementRepository(h.dio).fetchActive(owner: 'user:7');
    expect(result, isA<Ok<List<Announcement>>>());
    final messages = result.getOrElse((_) => []);
    expect(messages.map((message) => message.id), [unreadId]);

    final payload = messages.single.toPayload();
    expect(payload.title, 'Welcome');
    expect(payload.body, '');
    expect(payload.displayType, 'modal');
    expect(payload.isAnnouncement, isTrue);

    final request = h.adapter.requests.last;
    expect(request.uri.path, endsWith('/user/announcements'));
    expect(request.extra['authRequired'], isTrue);
    expect(request.extra['sessionOwner'], 'user:7');
    expect(request.extra['cachePolicy'], CachePolicy.noStore);
  });

  test('in-memory cache is isolated by account owner', () async {
    await signIn();
    final repository = AnnouncementRepository(h.dio);
    h.adapter.enqueueJson({
      'success': true,
      'data': {
        'items': [
          {'id': 42, 'title': 'Account A', 'read_at': null},
        ],
      },
    });
    expect((await repository.fetchActive(owner: 'user:7'))
        .getOrElse((_) => []).single.title, 'Account A');
    expect((await repository.fetchActive(owner: 'user:7'))
        .getOrElse((_) => []).single.title, 'Account A');
    expect(h.adapter.requests.where((request) => request.uri.path.endsWith('/user/announcements')).length, 1);

    await signIn(id: 8);
    h.adapter.enqueueJson({
      'success': true,
      'data': {
        'items': [
          {'id': 43, 'title': 'Account B', 'read_at': null},
        ],
      },
    });
    expect((await repository.fetchActive(owner: 'user:8'))
        .getOrElse((_) => []).single.title, 'Account B');
    expect(h.adapter.requests.where((request) => request.uri.path.endsWith('/user/announcements')).length, 2);
    expect(h.adapter.requests.last.extra['sessionOwner'], 'user:8');
  });

  test('markRead acknowledges the announcement through the authenticated route', () async {
    await signIn();
    const id = '4e08b9e4-9ef6-4b90-9c7c-4b8a37f55d22';
    h.adapter.enqueueJson({
      'success': true,
      'data': {'id': id, 'read': true},
    });

    final result = await AnnouncementRepository(h.dio)
        .markRead(id, owner: 'user:7');

    expect(result, isTrue);
    final request = h.adapter.requests.last;
    expect(request.method, 'POST');
    expect(request.uri.path, endsWith('/user/announcements/$id/read'));
    expect(request.extra['authRequired'], isTrue);
    expect(request.extra['sessionOwner'], 'user:7');
    expect(request.extra['cachePolicy'], CachePolicy.noStore);
  });

  test('bad envelopes and offline requests retry without poisoning the cache', () async {
    await signIn();
    final repository = AnnouncementRepository(h.dio);
    h.adapter.enqueueJson({
      'success': true,
      'data': {'items': 'broken'},
    });
    expect(await repository.fetchActive(), isA<Err>());

    h.adapter.enqueueError();
    expect(await repository.fetchActive(), isA<Err>());

    h.adapter.enqueueJson({
      'success': true,
      'data': {
        'items': [
          {'id': 8, 'title': 'Recovered', 'read_at': null},
        ],
      },
    });
    expect(
      (await repository.fetchActive(owner: 'user:7')).getOrElse((_) => []).single.title,
      'Recovered',
    );
    expect(h.adapter.requests.where((request) => request.uri.path.endsWith('/user/announcements')).length, 3);
  });
}
