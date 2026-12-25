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
