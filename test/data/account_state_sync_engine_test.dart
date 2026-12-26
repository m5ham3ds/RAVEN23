import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:raven23/core/storage/kv_store.dart';
import 'package:raven23/data/sources/laravel_api.dart';
import 'package:raven23/data/sync/account_state_local_store.dart';
import 'package:raven23/data/sync/account_state_sync_engine.dart';

class _LocalStore extends AccountStateLocalStore {
  int applyCalls = 0;

  @override
  Future<Map<String, dynamic>> load(String owner, String collection) async =>
      <String, dynamic>{
        'schema_version': 1,
        'mobile': <String>['local-entry'],
        'tv': <String>[],
      };

  @override
  Map<String, dynamic> merge(
    String collection,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
    Map<String, dynamic>? lastSynced,
  ) {
    final mobile = <String>{
      ...((local['mobile'] as List?)?.whereType<String>() ?? const <String>[]),
      ...((remote['mobile'] as List?)?.whereType<String>() ?? const <String>[]),
    }.toList();
    return <String, dynamic>{
      'schema_version': 1,
      'mobile': mobile,
      'tv': <String>[],
    };
  }

  @override
  Future<void> apply(
    String owner,
    String collection,
    Map<String, dynamic> payload,
  ) async {
    applyCalls++;
  }
}

class _JsonAdapter implements HttpClientAdapter {
  _JsonAdapter(this.handler);

  final Future<Map<String, dynamic>> Function(RequestOptions) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = await handler(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'global source priority lanes never enter account preference sync',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'raven23.source_priorities.v1.movies': <String>[
          'repo::movie-first',
          'repo::movie-second',
        ],
        'raven23.source_backups.v1.movies': <String>['repo::movie-backup'],
        'themeStatusV2': 'dark',
      });
      final preferences = await SharedPreferences.getInstance();
      const primary = <String>['repo::movie-first', 'repo::movie-second'];
      const backup = <String>['repo::movie-backup'];
      final localStore = AccountStateLocalStore();

      final local = await localStore.load('user:42', 'account_preferences');
      expect(local, containsPair('theme_mode', 'dark'));
      expect(local.keys, isNot(contains('source_priorities')));
      expect(local.keys, isNot(contains('source_backups')));
      expect(local.keys, isNot(contains('raven23.source_priorities.v1.movies')));

      final merged = localStore.merge(
        'account_preferences',
        <String, dynamic>{
          ...local,
          'source_priorities': <String>['attacker::replacement'],
          'source_backups': <String>['attacker::backup'],
          'raven23.source_priorities.v1.movies': <String>['attacker::key'],
        },
        <String, dynamic>{
          'schema_version': 1,
          'theme_mode': 'amoled',
          'source_priorities': <String>['remote::replacement'],
          'source_backups': <String>['remote::backup'],
          'raven23.source_priorities.v1.movies': <String>['remote::key'],
        },
        null,
      );
      expect(merged['theme_mode'], 'dark');
      expect(merged.keys, isNot(contains('source_priorities')));
      expect(merged.keys, isNot(contains('source_backups')));
      expect(merged.keys, isNot(contains('raven23.source_priorities.v1.movies')));

      await localStore.apply('user:42', 'account_preferences', <String, dynamic>{
        'schema_version': 1,
        'theme_mode': 'amoled',
        'source_priorities': <String>['remote::replacement'],
        'source_backups': <String>['remote::backup'],
      });
      expect(
        preferences.getStringList('raven23.source_priorities.v1.movies'),
        primary,
      );
      expect(
        preferences.getStringList('raven23.source_backups.v1.movies'),
        backup,
      );
      expect(AccountStateSyncEngine.collections, <String>[
        'search_history',
        'manga_state',
        'account_preferences',
      ]);
    },
  );

  test(
    'upload-only account-state sends local differences without a pull or local apply',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final preferences = await SharedPreferences.getInstance();
      final store = KvStore(preferences);
      final localStore = _LocalStore();
      final requests = <RequestOptions>[];
      final dio = Dio(BaseOptions(baseUrl: 'https://backend.example/api/v1/'));
      dio.httpClientAdapter = _JsonAdapter((request) async {
        requests.add(request);
        final body = Map<String, dynamic>.from(request.data as Map);
        expect(body, containsPair('upload_only', true));
        expect(body, contains('base_payload'));
        expect(body, contains('payload'));
        expect(body, isNot(contains('since_revision')));
        return <String, dynamic>{
          'success': true,
          'upload_only': true,
          'collection': body['collection'],
          'server_revision': 4,
          'server_time_utc': 1766620800000,
          'payload': null,
          'changed': true,
          'full': false,
          'conflict': true,
          'replayed': false,
        };
      });

      final engine = AccountStateSyncEngine(
        api: LaravelApi(dio),
        store: store,
        localStore: localStore,
      );

      await engine.uploadOnly('user:42', () => true);

      expect(requests, hasLength(AccountStateSyncEngine.collections.length));
      expect(
        requests.every((request) =>
            request.method == 'POST' &&
            request.path.endsWith('/sync/account-state')),
        isTrue,
      );
      expect(localStore.applyCalls, 0);
      for (final collection in AccountStateSyncEngine.collections) {
        expect(
          store.getInt('sync.user:42.account_state.$collection.revision'),
          4,
        );
        expect(
          store.getJson('sync.user:42.account_state.$collection.base'),
          isNotNull,
        );
      }
      dio.close(force: true);
    },
  );

  test(
    'does not advance account-state base after optimistic-lock retries are exhausted',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final preferences = await SharedPreferences.getInstance();
      final store = KvStore(preferences);
      final localStore = _LocalStore();
      var pushCount = 0;
      final dio = Dio(BaseOptions(baseUrl: 'https://backend.example/api/v1/'));
      dio.httpClientAdapter = _JsonAdapter((request) async {
        final body = Map<String, dynamic>.from(request.data as Map);
        if (body.containsKey('since_revision')) {
          return <String, dynamic>{
            'success': true,
            'collection': 'search_history',
            'server_revision': 0,
            'payload': <String, dynamic>{},
            'changed': false,
            'full': true,
            'conflict': false,
            'replayed': false,
          };
        }

        pushCount++;
        return <String, dynamic>{
          'success': true,
          'collection': 'search_history',
          'server_revision': pushCount,
          'payload': <String, dynamic>{
            'mobile': <String>['remote-entry-$pushCount'],
            'tv': <String>[],
          },
          'changed': true,
          'full': false,
          'conflict': true,
          'replayed': false,
        };
      });

      final engine = AccountStateSyncEngine(
        api: LaravelApi(dio),
        store: store,
        localStore: localStore,
      );

      await expectLater(
        engine.sync('user:42', () => true),
        throwsA(isA<StateError>()),
      );
      expect(pushCount, 4);
      expect(localStore.applyCalls, 0);
      expect(
        store.getJson('sync.user:42.account_state.search_history.base'),
        isNull,
      );
      expect(
        store.getInt('sync.user:42.account_state.search_history.revision'),
        isNull,
      );
      dio.close(force: true);
    },
  );
}
