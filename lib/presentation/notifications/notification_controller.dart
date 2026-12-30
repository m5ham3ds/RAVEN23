import 'dart:async';
import 'package:flutter/foundation.dart' show Listenable;
import 'package:raven23/data/sources/onesignal_messaging_client.dart';
import 'push_message_controller.dart';
import 'package:raven23/data/sources/push_messaging_client.dart';
import 'device_registration_controller.dart';
import 'in_app_message_controller.dart';

class NotificationController {
  NotificationController({
    required this.messages,
    this.devices,
    this.messaging,
    this.pushMessages,
    this.accountChanges,
  }) {
    accountChanges?.addListener(_onAccountChanged);
  }

  final DeviceRegistrationController? devices;
  final InAppMessageController messages;
  final PushMessagingClient? messaging;
  final PushMessageController? pushMessages;
  final Listenable? accountChanges;

  bool get pushEnabled => devices != null && messaging != null;

  void _onAccountChanged() {
    unawaited(messages.onAccountChanged());
  }

  Future<void> receive(Map<String, dynamic> data) =>
      pushMessages?.receive(data) ?? messages.receive(data);

  Future<void> boot() async {
    await messages.boot();
    if (pushEnabled) await devices!.boot();
  }

  Future<void> onResume() async {
    await messages.onResume();
    if (pushEnabled) await devices!.onResume();
  }

  void dispose() {
    accountChanges?.removeListener(_onAccountChanged);
    pushMessages?.dispose();
    final client = messaging;
    if (client is OneSignalMessagingClient) unawaited(client.dispose());
    devices?.dispose();
    messages.dispose();
  }
}
