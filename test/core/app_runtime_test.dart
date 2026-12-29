import 'package:raven23/core/config/app_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Firebase and local-only mode require explicit build flags', () {
    expect(AppRuntime.firebaseEnabled, isFalse);
    expect(AppRuntime.localDevelopment, isFalse);
    expect(AppRuntime.useLocalServices, isFalse);
  });

  test('release builds load Laravel runtime policy without Firebase', () {
    expect(
      AppRuntime.shouldLoadBackendConfig(
        debugMode: false,
        configMigrationEnabled: false,
      ),
      isTrue,
    );
    expect(
      AppRuntime.shouldLoadBackendConfig(
        debugMode: true,
        configMigrationEnabled: false,
      ),
      isFalse,
    );
    expect(
      AppRuntime.shouldLoadBackendConfig(
        debugMode: true,
        configMigrationEnabled: true,
      ),
      isTrue,
    );
    expect(
      AppRuntime.shouldLoadBackendConfig(
        debugMode: false,
        configMigrationEnabled: true,
        localOnly: true,
      ),
      isFalse,
    );
  });
}
