import 'package:firebase_core/firebase_core.dart';

/// Temporary Android-only Firebase options for the legacy session/config
/// compatibility window. This keeps Firebase initialization independent from
/// the Google Services Gradle plugin while Phase12A/Phase65C settle the old
/// account migration and Phase65F removes the remaining Firebase SDKs.
abstract final class LegacyFirebaseOptions {
  static const android = FirebaseOptions(
    apiKey: 'AIzaSyDqIhcAqJzX-zQogD0m_MchHWdIA49RnQI',
    appId: '1:1021333219041:android:80b9e74afc40e9955c39a0',
    messagingSenderId: '1021333219041',
    projectId: 'raven23-m5ham3ds',
    storageBucket: 'raven23-m5ham3ds.firebasestorage.app',
  );
}
