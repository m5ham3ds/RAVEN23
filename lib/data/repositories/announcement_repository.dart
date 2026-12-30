import 'package:dio/dio.dart';
import 'package:raven23/core/cache/cache_policy.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/core/error/failure.dart';
import 'package:raven23/core/network/interceptors/error_interceptor.dart';
import '../models/announcement.dart';

class AnnouncementRepository {
  AnnouncementRepository(this.dio, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final Dio dio;
  final DateTime Function() _now;
  final Map<String?, List<Announcement>> _cachedByOwner = {};
  final Map<String?, DateTime> _expiresAtByOwner = {};
  final Map<String?, Future<Result<List<Announcement>>>> _inFlightByOwner = {};

  Future<Result<List<Announcement>>> fetchActive({String? owner}) {
    final cached = _cachedByOwner[owner];
    final expiresAt = _expiresAtByOwner[owner];
    if (cached != null &&
        expiresAt != null &&
        _now().isBefore(expiresAt)) {
      return Future.value(Result.ok(_active(cached)));
    }

    return _inFlightByOwner.putIfAbsent(owner, () {
      return _fetch(owner).whenComplete(() {
        _inFlightByOwner.remove(owner);
      });
    });
  }

  List<Announcement> _active(List<Announcement> messages) =>
      List.unmodifiable(messages.where((message) => message.isActive(_now())));

  Future<Result<List<Announcement>>> _fetch(String? owner) async {
    try {
      final response = await dio.get<dynamic>(
        'user/announcements',
        options: Options(extra: {
          'authRequired': true,
          if (owner != null) 'sessionOwner': owner,
          'cachePolicy': CachePolicy.noStore,
        }),
      );
      final body = response.data;
      final data = body is Map ? body['data'] : null;
      // Retain the preview envelope as a migration fallback; production uses
      // Laravel's authenticated {data: {items: [...]}} response.
      final items =
          data is Map ? data['items'] : (body is Map ? body['messages'] : null);
      if (body is! Map || body['success'] != true || items is! List) {
        return const Result.err(
            Failure.unknown(message: 'Invalid announcement response.'));
      }

      final messages = <Announcement>[];
      for (final row in items) {
        try {
          final json = Map<String, dynamic>.from(row as Map);
          final readAt = json['read_at'];
          if (readAt != null && '$readAt'.trim().isNotEmpty) continue;
          messages.add(Announcement.fromJson(json));
        } catch (_) {
          // A malformed or already-read message must not hide valid notices.
        }
      }

      final snapshot = List<Announcement>.unmodifiable(messages);
      _cachedByOwner[owner] = snapshot;
      _expiresAtByOwner[owner] = _now().add(const Duration(minutes: 2));
      return Result.ok(_active(snapshot));
    } on DioException catch (error) {
      return Result.err(failureForDio(error));
    } catch (_) {
      return const Result.err(
          Failure.unknown(message: 'Announcements unavailable.'));
    }
  }

  Future<bool> markRead(String id, {required String owner}) async {
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(id)) {
      return false;
    }

    try {
      final response = await dio.post<dynamic>(
        'user/announcements/${Uri.encodeComponent(id)}/read',
        options: Options(extra: {
          'authRequired': true,
          'sessionOwner': owner,
          'cachePolicy': CachePolicy.noStore,
        }),
      );
      final body = response.data;
      return body is Map && body['success'] == true;
    } catch (_) {
      // Local presentation remains deduplicated if the read receipt is offline.
      return false;
    }
  }
}
