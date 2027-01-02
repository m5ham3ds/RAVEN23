import 'package:raven23/core/cache/cache_policy.dart';
import 'package:raven23/data/models/auth_requests.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/data/models/announcement.dart';
import 'package:raven23/data/repositories/announcement_repository.dart';
import 'package:raven23/models/in_app_message_payload.dart';
import 'package:raven23/presentation/notifications/in_app_message_controller.dart';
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

  test('a support reply announcement is presented and acknowledged without Push', () async {
    await signIn();
    const announcementId = '4e08b9e4-9ef6-4b90-9c7c-4b8a37f55d22';
    h.adapter.enqueueJson({
      'success': true,
      'data': {
        'items': [
          {
            'id': announcementId,
            'title': 'New reply to your RAVEN23 support request',
            'body': 'RAVEN23 Support replied to request RV-8C8F5001. Open Contact Support in your account to read the response.',
            'category': 'info',
            'read_at': null,
          },
        ],
      },
    });
    h.adapter.enqueueJson({
      'success': true,
      'data': {'id': announcementId, 'read': true},
    });

    final shown = <InAppMessagePayload>[];
    final controller = InAppMessageController(
      AnnouncementRepository(h.dio),
      h.preferences,
      (payload, acknowledge) async {
        shown.add(payload);
        await acknowledge();
        return true;
      },
      currentOwner: () => 'user:7',
    );
    addTearDown(controller.dispose);

    await controller.boot();

    expect(shown, hasLength(1));
    expect(shown.single.id, announcementId);
    expect(shown.single.isAnnouncement, isTrue);
    expect(shown.single.displayType, 'modal');
    expect(shown.single.title, contains('support request'));

    final requests = h.adapter.requests;
    final feedRequest = requests.singleWhere(
      (request) => request.method == 'GET' && request.uri.path.endsWith('/user/announcements'),
    );
    expect(feedRequest.extra['authRequired'], isTrue);
    expect(feedRequest.extra['sessionOwner'], 'user:7');
    final receiptRequest = requests.singleWhere(
      (request) => request.method == 'POST' && request.uri.path.endsWith('/user/announcements/$announcementId/read'),
    );
    expect(receiptRequest.extra['authRequired'], isTrue);
    expect(receiptRequest.extra['sessionOwner'], 'user:7');
    expect(requests.any((request) => request.uri.path.contains('/push/messages/')), isFalse);
  });

  test('a support status notice is shown and acknowledged without Push', () async {
    await signIn();
    const announcementId = 'c3a25f66-ccf8-4ec7-8518-a230c2f79f42';
    h.adapter.enqueueJson({
      'success': true,
      'data': {
        'items': [
          {
            'id': announcementId,
            'title': 'Your RAVEN23 support request status changed',
            'body': 'RAVEN23 Support updated request RV-8C8F5001. Status: in progress. Open Contact Support in your account for details.',
            'category': 'info',
            'read_at': null,
          },
        ],
      },
    });
    h.adapter.enqueueJson({
      'success': true,
      'data': {'id': announcementId, 'read': true},
    });

    final shown = <InAppMessagePayload>[];
    final controller = InAppMessageController(
      AnnouncementRepository(h.dio),
      h.preferences,
      (payload, acknowledge) async {
        shown.add(payload);
        await acknowledge();
        return true;
      },
      currentOwner: () => 'user:7',
    );
    addTearDown(controller.dispose);

    await controller.boot();

    expect(shown, hasLength(1));
    expect(shown.single.id, announcementId);
    expect(shown.single.isAnnouncement, isTrue);
    expect(shown.single.displayType, 'modal');
    expect(shown.single.title, contains('status changed'));
    expect(shown.single.body, contains('in progress'));

    final requests = h.adapter.requests;
    expect(
      requests.any((request) =>
          request.method == 'POST' &&
          request.uri.path.endsWith('/user/announcements/$announcementId/read') &&
          request.extra['sessionOwner'] == 'user:7'),
      isTrue,
    );
    expect(requests.any((request) => request.uri.path.contains('/push/messages/')), isFalse);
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
