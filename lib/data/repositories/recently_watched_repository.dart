import 'package:dio/dio.dart';
import '../../core/storage/kv_store.dart';
import '../../core/time/server_clock.dart';
import '../sync/sync_cursor.dart';
import '../sync/sync_transport.dart';

class RecentSyncResult {
  RecentSyncResult({
    required this.data,
    required this.uploads,
    required this.full,
    required Future<void> Function() save,
  }) : _save = save;

  final Map<String, dynamic> data;
  final Map<String, dynamic> uploads;
  final bool full;
  final Future<void> Function() _save;

  int get revision => data['snapshot_revision'] as int;
  Future<void> saveCursor() => _save();
}

class RecentlyWatchedRepository {
  RecentlyWatchedRepository(Dio dio, this.store, this.clock)
      : _transport = SyncTransport(dio, clock);

  static const _contractVersion = 2;
  static const _pageLimit = 200;

  final KvStore store;
  final ServerClock clock;
  final SyncTransport _transport;

  Future<RecentSyncResult> sync(
    String owner, {
    List<Map<String, dynamic>> movies = const [],
    List<Map<String, dynamic>> episodes = const [],
  }) async {
    final cursor = SyncCursor.load(store, owner, 'recent');
    final now =
        DateTime.fromMillisecondsSinceEpoch(clock.nowUtcMs(), isUtc: true);
    var full = cursor.needsFullPull(now);
    Map<String, dynamic>? snapshot;

    // A new device, an expired cursor, or a retained-tombstone boundary needs
    // a complete read before any local writes can safely be sent.
    for (var recovery = 0; recovery < 2; recovery++) {
      final sinceRevision = full ? 0 : (cursor.serverRevision ?? 0);
      final payload = <String, dynamic>{
        'sync_contract_version': _contractVersion,
        'since_revision': sinceRevision,
        'limit': _pageLimit,
        'movies': full
            ? <Map<String, dynamic>>[]
            : movies.map((row) => Map<String, dynamic>.from(row)).toList(),
        'episodes': full
            ? <Map<String, dynamic>>[]
            : episodes.map((row) => Map<String, dynamic>.from(row)).toList(),
      };

      try {
        final first = await _transport.post(
          'sync/recently-watched',
          payload,
          owner: owner,
        );
        _validatePage(first);
        snapshot = await _collectSnapshot(
          owner: owner,
          first: first,
          sinceRevision: sinceRevision,
        );
        break;
      } on DioException catch (error) {
        if (recovery != 0 || !_requiresFullSnapshot(error)) rethrow;
        full = true;
      }
    }

    if (snapshot == null) {
      throw const FormatException('The recently-watched snapshot was not received.');
    }

    final uploadBody = snapshot['uploads'];
    if (uploadBody is! Map) {
      throw const FormatException('Missing recently-watched upload acknowledgements.');
    }
    final uploads = <String, dynamic>{
      'movies': _mapRows(uploadBody['movies']),
      'episodes': _mapRows(uploadBody['episodes']),
    };

    final snapshotRevision = snapshot['snapshot_revision'] as int;
    final serverTime = snapshot['server_time_utc'] as int;
    final isFull = full || snapshot['full'] == true;
    final next = cursor.advance(
      snapshotRevision,
      serverTime,
      full: isFull,
      now: DateTime.fromMillisecondsSinceEpoch(clock.nowUtcMs(), isUtc: true),
    );

    return RecentSyncResult(
      data: snapshot,
      uploads: uploads,
      full: isFull,
      save: () async {
        final acknowledgement = await _transport.postAcknowledgement(
          'sync/recently-watched/ack',
          {
            'sync_contract_version': _contractVersion,
            'snapshot_revision': snapshotRevision,
          },
          owner: owner,
        );
        if (acknowledgement['success'] != true ||
            acknowledgement['sync_contract_version'] != _contractVersion ||
            acknowledgement['acknowledged_revision'] != snapshotRevision) {
          throw const FormatException('The recently-watched ACK was not accepted.');
        }
        // The local cursor represents only a snapshot that the server has
        // acknowledged for this device. Never advance it before this point.
        await next.save(store, owner, 'recent');
      },
    );
  }

  Future<Map<String, dynamic>> uploadOnly(
    String owner, {
    List<Map<String, dynamic>> movies = const [],
    List<Map<String, dynamic>> episodes = const [],
  }) async {
    final response = await _transport.post(
      'sync/recently-watched',
      <String, dynamic>{
        'sync_contract_version': _contractVersion,
        'upload_only': true,
        'movies': movies.map((row) => Map<String, dynamic>.from(row)).toList(),
        'episodes':
            episodes.map((row) => Map<String, dynamic>.from(row)).toList(),
      },
      owner: owner,
    );
    if (response['success'] != true ||
        response['upload_only'] != true ||
        response['sync_contract_version'] != _contractVersion ||
        response['uploads'] is! Map) {
      throw const FormatException('Invalid recently-watched upload-only response.');
    }
    final uploads = response['uploads'] as Map;
    return <String, dynamic>{
      'movies': _mapRows(uploads['movies']),
      'episodes': _mapRows(uploads['episodes']),
    };
  }


  Future<Map<String, dynamic>> _collectSnapshot({
    required String owner,
    required Map<String, dynamic> first,
    required int sinceRevision,
  }) async {
    final movies = <Map<String, dynamic>>[];
    final episodes = <Map<String, dynamic>>[];
    final snapshotId = first['snapshot_id'] as String;
    final revision = first['snapshot_revision'] as int;
    final serverTime = first['server_time_utc'] as int;
    var page = first;

    while (true) {
      movies.addAll(_mapRows(page['movies']));
      episodes.addAll(_mapRows(page['episodes']));
      if (page['has_more'] == false) break;

      final cursor = page['next_cursor'];
      if (cursor is! String || cursor.isEmpty) {
        throw const FormatException('The recently-watched page cursor is missing.');
      }

      page = await _transport.post(
        'sync/recently-watched',
        {
          'sync_contract_version': _contractVersion,
          'since_revision': sinceRevision,
          'limit': _pageLimit,
          'cursor': cursor,
        },
        owner: owner,
      );
      _validatePage(
        page,
        expectedSnapshotId: snapshotId,
        expectedRevision: revision,
        expectedServerTime: serverTime,
      );
    }

    return <String, dynamic>{
      ...first,
      'movies': movies,
      'episodes': episodes,
      'has_more': false,
      'next_cursor': null,
    };
  }

  void _validatePage(
    Map<String, dynamic> page, {
    String? expectedSnapshotId,
    int? expectedRevision,
    int? expectedServerTime,
  }) {
    if (page['sync_contract_version'] != _contractVersion ||
        page['success'] != true ||
        page['server_revision'] is! int ||
        page['snapshot_revision'] is! int ||
        page['server_revision'] != page['snapshot_revision'] ||
        page['server_time_utc'] is! int ||
        page['snapshot_id'] is! String ||
        (page['snapshot_id'] as String).isEmpty ||
        page['movies'] is! List ||
        page['episodes'] is! List ||
        page['uploads'] is! Map ||
        page['has_more'] is! bool ||
        page['ack_required'] != true ||
        page['minimum_retained_revision'] is! int ||
        page['full'] is! bool) {
      throw const FormatException('Invalid recently-watched v2 snapshot page.');
    }

    if (expectedSnapshotId != null &&
        (page['snapshot_id'] != expectedSnapshotId ||
            page['snapshot_revision'] != expectedRevision ||
            page['server_time_utc'] != expectedServerTime)) {
      throw const FormatException('Recently-watched pages do not share one snapshot.');
    }

    if (page['has_more'] == true) {
      final cursor = page['next_cursor'];
      if (cursor is! String || cursor.isEmpty) {
        throw const FormatException('The recently-watched page cursor is invalid.');
      }
    }
  }

  List<Map<String, dynamic>> _mapRows(Object? value) {
    if (value is! List || value.any((row) => row is! Map)) {
      throw const FormatException('Invalid recently-watched rows.');
    }
    return value
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  bool _requiresFullSnapshot(DioException error) {
    if (SyncTransport.revisionAhead(error)) return true;
    if (error.response?.statusCode != 409) return false;
    final body = error.response?.data;
    if (body is! Map) return false;
    return const {
      'full_sync_required',
      'ack_required',
      'sync_contract_upgrade_required',
      'cursor_expired',
      'cursor_invalid',
    }.contains(body['code']);
  }
}
