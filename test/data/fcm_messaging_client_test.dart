import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/data/sources/push_messaging_client.dart';

void main() {
  test('FCM notification title and body are mapped into the app payload', () {
    final message = RemoteMessage(
      messageId: 'admin-campaign-23',
      data: const {'type': 'admin_push', 'event_id': 'campaign-23'},
      notification: const RemoteNotification(
        title: 'Service update',
        body: 'A new version is available.',
      ),
    );
    expect(SdkPushMessagingClient.dataFromMessage(message), {
      'type': 'admin_push',
      'event_id': 'campaign-23',
      'title': 'Service update',
      'body': 'A new version is available.',
      'id': 'fcm:admin-campaign-23',
    });
  });

  test('explicit data title and body take priority over notification fields', () {
    final message = RemoteMessage(
      messageId: 'message-24',
      data: const {
        'title': 'Data title',
        'body': 'Data body',
        'announcement_id': '24',
      },
      notification: const RemoteNotification(
        title: 'Notification title',
        body: 'Notification body',
      ),
    );
    expect(SdkPushMessagingClient.dataFromMessage(message), {
      'title': 'Data title',
      'body': 'Data body',
      'announcement_id': '24',
    });
  });
}
