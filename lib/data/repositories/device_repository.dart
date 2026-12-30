import 'package:dio/dio.dart';
import 'package:raven23/core/cache/cache_policy.dart';
import 'package:raven23/core/error/failure.dart';
import 'package:raven23/core/error/result.dart';
import 'package:raven23/core/network/interceptors/error_interceptor.dart';

import '../models/signed_in_device.dart';

class DeviceRepository {
  const DeviceRepository(this.dio);
  final Dio dio;

  Future<Result<List<SignedInDevice>>> listSignedInDevices({
    required String owner,
  }) async {
    try {
      final response = await dio.get<dynamic>(
        'user/devices',
        options: Options(
          extra: {
            'sessionOwner': owner,
            'cachePolicy': CachePolicy.noStore,
          },
        ),
      );
      final body = response.data;
      if (body is! Map || body['success'] != true || body['devices'] is! List) {
        return const Result.err(
          Failure.unknown(message: 'Invalid device session response.'),
        );
      }

      final devices = <SignedInDevice>[];
      for (final raw in body['devices'] as List) {
        if (raw is! Map) {
          return const Result.err(
            Failure.unknown(message: 'Invalid device session response.'),
          );
        }
        final record = Map<String, dynamic>.from(raw);
        // Laravel calls these fields device_name/created_at. Translate at the
        // API boundary so the existing SignedInDevice model stays compatible.
        devices.add(
          SignedInDevice.fromJson({
            ...record,
            'name': record['device_name'],
            'signed_in_at': record['created_at'],
          }),
        );
      }
      return Result.ok(devices);
    } on DioException catch (error) {
      return Result.err(failureForDio(error));
    } on FormatException {
      return const Result.err(
        Failure.unknown(message: 'Invalid device session response.'),
      );
    } on TypeError {
      return const Result.err(
        Failure.unknown(message: 'Invalid device session response.'),
      );
    }
  }

  Future<Result<void>> revokeSession(
    int tokenId, {
    required String owner,
  }) async {
    if (tokenId < 1) {
      return const Result.err(
        Failure.validation({
          'session_id': ['A valid session id is required.'],
        }),
      );
    }
    return _delete('user/devices/$tokenId', owner: owner);
  }

  Future<Result<void>> revokeAllSessions({required String owner}) =>
      _delete('user/devices', owner: owner);

  Future<Result<void>> _delete(String path, {required String owner}) async {
    try {
      final response = await dio.delete<dynamic>(
        path,
        options: Options(
          extra: {
            'sessionOwner': owner,
            'cachePolicy': CachePolicy.noStore,
          },
        ),
      );
      final body = response.data;
      if (body is! Map || body['success'] != true) {
        return const Result.err(
          Failure.unknown(message: 'The device session could not be revoked.'),
        );
      }
      return const Result.ok(null);
    } on DioException catch (error) {
      return Result.err(failureForDio(error));
    } on FormatException {
      return const Result.err(
        Failure.unknown(message: 'Invalid device session response.'),
      );
    }
  }

  Future<Result<void>> register(
    String fcmToken,
    String platform,
    String appVersion, {
    required String owner,
    String provider = 'fcm',
    Map<String, Object>? deviceIdentity,
  }) async {
    try {
      final response = await dio.post<dynamic>(
        provider == 'onesignal' ? 'push/subscriptions' : 'devices/register',
        data: {
          if (provider == 'onesignal')
            'subscription_id': fcmToken
          else
            'fcm_token': fcmToken,
          'platform': platform,
          'app_version': appVersion,
          if (_validDeviceId(deviceIdentity?['device_id']))
            'device_id': deviceIdentity!['device_id'],
          if (_validFingerprint(deviceIdentity?['device_fingerprint']))
            'device_fingerprint': deviceIdentity!['device_fingerprint'],
          if (_validDeviceName(deviceIdentity?['device_name']))
            'device_name': deviceIdentity!['device_name'],
        },
        options: Options(extra: {
          'sessionOwner': owner,
          'cachePolicy': CachePolicy.noStore,
        }),
      );
      if (response.data is! Map || response.data['success'] != true) {
        return const Result.err(
          Failure.unknown(message: 'Invalid device registration response.'),
        );
      }
      return const Result.ok(null);
    } on DioException catch (error) {
      return Result.err(failureForDio(error));
    }
  }

  bool _validDeviceId(Object? value) =>
      value is String &&
      RegExp(r'^[0-9a-fA-F-]{36}    String subscriptionId, {
    required String owner,
  }) async {
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(subscriptionId)) return;
    try {
      await dio.delete<dynamic>(
        'push/subscriptions/$subscriptionId',
        options: Options(extra: {
          'sessionOwner': owner,
          'cachePolicy': CachePolicy.noStore,
        }),
      );
    } catch (_) {
      // The token association is also removed on server logout.
    }
  }
}
).hasMatch(value);

  bool _validFingerprint(Object? value) =>
      value is String && RegExp(r'^[a-f0-9]{64}    String subscriptionId, {
    required String owner,
  }) async {
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(subscriptionId)) return;
    try {
      await dio.delete<dynamic>(
        'push/subscriptions/$subscriptionId',
        options: Options(extra: {
          'sessionOwner': owner,
          'cachePolicy': CachePolicy.noStore,
        }),
      );
    } catch (_) {
      // The token association is also removed on server logout.
    }
  }
}
).hasMatch(value);

  bool _validDeviceName(Object? value) =>
      value is String && value.trim().isNotEmpty && value.length <= 100;

  Future<void> unregister(
    String subscriptionId, {
    required String owner,
  }) async {
    if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(subscriptionId)) return;
    try {
      await dio.delete<dynamic>(
        'push/subscriptions/$subscriptionId',
        options: Options(extra: {
          'sessionOwner': owner,
          'cachePolicy': CachePolicy.noStore,
        }),
      );
    } catch (_) {
      // The token association is also removed on server logout.
    }
  }
}
