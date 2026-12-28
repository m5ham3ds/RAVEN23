import 'dart:io';

import 'package:flutter/services.dart';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:raven23/core/storage/kv_store.dart';
import 'package:raven23/data/repositories/billing_repository.dart'
    show newIdempotencyKey;
import 'package:raven23/services/device_presentation_service.dart';

/// What sign-in tells Laravel about this install. The id stays with the
/// install across sign-outs, so signing in again replaces this device's old
/// session instead of taking another place under the account's device limit.
class DeviceIdentity {
  DeviceIdentity(
    this.preferences, {
    Future<String?> Function()? deviceName,
    Future<String?> Function()? deviceFingerprint,
    bool? supportsStableDeviceIdentity,
  })  : _deviceName = deviceName ?? _platformDeviceName,
        _deviceFingerprint = deviceFingerprint ?? _platformDeviceFingerprint,
        _supportsStableDeviceIdentity =
            supportsStableDeviceIdentity ?? Platform.isAndroid;

  final KvStore preferences;
  final Future<String?> Function() _deviceName;
  final Future<String?> Function() _deviceFingerprint;
  final bool _supportsStableDeviceIdentity;

  static const _idKey = 'session.device_id';
  static const MethodChannel _identityChannel =
      MethodChannel('raven23/device_identity');

  Future<Map<String, Object>> fields() async {
    var id = preferences.getString(_idKey);
    if (id == null || id.isEmpty) {
      id = newIdempotencyKey();
      await preferences.setString(_idKey, id);
    }
    String? name;
    try {
      name = (await _deviceName())?.trim();
    } catch (_) {/* The list then shows the platform alone. */}

    String? fingerprint;
    if (_supportsStableDeviceIdentity) {
      try {
        fingerprint = (await _deviceFingerprint())?.trim().toLowerCase();
        if (fingerprint != null &&
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(fingerprint)) {
          fingerprint = null;
        }
      } catch (_) {
        // The UUID remains available when Android ID is unavailable.
      }
    }

    return {
      'device_id': id,
      if (fingerprint != null) 'device_fingerprint': fingerprint,
      'platform': DevicePresentationService.instance.isTelevision
          ? 'tv'
          : Platform.isIOS
              ? 'ios'
              : 'android',
      if (name != null && name.isNotEmpty)
        'device_name': name.length > 100 ? name.substring(0, 100) : name,
    };
  }

  static Future<String?> _platformDeviceFingerprint() async {
    if (!Platform.isAndroid) return null;
    return _identityChannel.invokeMethod<String>('getFingerprint');
  }

  static Future<String?> _platformDeviceName() async {
    final plugin = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      final info = await plugin.androidInfo;
      final brand = info.manufacturer.trim();
      final model = info.model.trim();
      if (brand.isEmpty ||
          model.toLowerCase().startsWith(brand.toLowerCase())) {
        return model;
      }
      return '${brand[0].toUpperCase()}${brand.substring(1)} $model';
    }
    if (Platform.isIOS) return (await plugin.iosInfo).name;
    return null;
  }
}
