/// Runtime switches for local development and the future Firebase rollout.
///
/// Firebase is opt-in and is always suppressed by the local-only preset. The
/// local preset is explicit so ordinary unit tests and backend-enabled
/// developer builds can still exercise their services.
class AppRuntime {
  AppRuntime._();

  static const bool localDevelopment =
      bool.fromEnvironment('LOCAL_DEV_MODE', defaultValue: false);

  static const bool firebaseEnabled =
      bool.fromEnvironment('ENABLE_FIREBASE', defaultValue: false) &&
          !localDevelopment;

  /// FCM runs independently from legacy Firebase Auth and Remote Config.
  static const bool fcmPushEnabled =
      bool.fromEnvironment('ENABLE_FCM_PUSH', defaultValue: false) &&
          !localDevelopment;

  /// Local development suppresses Firebase SDK initialization, but Google
  /// identity sign-in is still available through the platform identity client.
  static const bool googleSignInAvailable = true;

  /// This build preset keeps account endpoints local-only until a backend is configured.
  static const bool useLocalServices = localDevelopment;

  /// Release builds always load the public Laravel runtime policy, including
  /// builds with Firebase disabled. Debug builds retain the explicit test gate.
  static bool shouldLoadBackendConfig({
    required bool debugMode,
    required bool configMigrationEnabled,
    bool localOnly = localDevelopment,
  }) =>
      !localOnly && (!debugMode || configMigrationEnabled);

  /// Public Laravel announcements stay off until Backend publishes and tests
  /// the matching messages/active API contract.
  static const bool publicAnnouncementsEnabled = bool.fromEnvironment(
    'RAVEN23_PUBLIC_ANNOUNCEMENTS_ENABLED',
    defaultValue: false,
  );
}
