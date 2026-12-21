import 'app_runtime.dart';

/// Explicit feature sets for isolated tests; app runtime follows service mode.
class MigrationFlags {
  MigrationFlags.parse(String value)
      : _features = value.split(',').map((item) => item.trim()).toSet();

  /// The normal non-Firebase runtime enables Laravel authentication and the
  /// sync contracts implemented by the Backend. Hosted ads stay off because
  /// their catalog/events API is absent. Config and push adapters are legacy
  /// opt-ins only and are not part of the default account/session path.
  factory MigrationFlags.fromRuntime({
    bool firebaseEnabled = AppRuntime.firebaseEnabled,
    bool localDevelopment = AppRuntime.localDevelopment,
    bool authOnly = const bool.fromEnvironment(
      'RAVEN23_AUTH_ONLY',
      defaultValue: false,
    ),
  }) {
    if (localDevelopment || authOnly) return MigrationFlags.parse('auth');
    return MigrationFlags.parse(firebaseEnabled
        ? 'auth,config,sync,notifications'
        : 'auth,sync');
  }

  final Set<String> _features;
  bool get auth => _features.contains('auth');
  bool get config => _features.contains('config');
  bool get ads => _features.contains('ads');
  bool get sync => _features.contains('sync');
  bool get notifications => _features.contains('notifications');
  bool get telemetry => _features.contains('telemetry');
}
