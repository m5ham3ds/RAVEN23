import 'dart:async';
import 'package:raven23/data/sources/onesignal_messaging_client.dart';
import 'push_message_controller.dart';
import 'package:raven23/data/sources/push_messaging_client.dart';
import 'device_registration_controller.dart';
import 'in_app_message_controller.dart';

class NotificationController {
  const NotificationController({
    required this.messages,
    this.devices,
    this.messaging,
    this.pushMessages,
  });

  final DeviceRegistrationController? devices;
  final InAppMessageController messages;
  final PushMessagingClient? messaging;
  final PushMessageController? pushMessages;

  bool get pushEnabled => devices != null && messaging != null;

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
    pushMessages?.dispose();
    final client = messaging;
    if (client is OneSignalMessagingClient) unawaited(client.dispose());
    devices?.dispose();
    messages.dispose();
  }
}
