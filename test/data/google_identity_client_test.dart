import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/data/sources/google_identity_client.dart';

class FakeGoogleSignInDriver implements GoogleSignInDriver {
  FakeGoogleSignInDriver({this.token});

  String? token;
  String? receivedServerClientId;
  int authenticateCalls = 0;
  int signOutCalls = 0;

  @override
  Future<String?> authenticate({required String serverClientId}) async {
    authenticateCalls++;
    receivedServerClientId = serverClientId;
    return token;
  }

  @override
  Future<void> signOut({required String serverClientId}) async {
    signOutCalls++;
    receivedServerClientId = serverClientId;
  }
}

void main() {
  test('requests an ID token using the registered Web OAuth client', () async {
    final driver = FakeGoogleSignInDriver()..token = 'google-id-token';

    final token = await PlatformGoogleIdentityClient(driver: driver)
        .authenticate();

    expect(token, 'google-id-token');
    expect(driver.authenticateCalls, 1);
    expect(
      driver.receivedServerClientId,
      '1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com',
    );
  });

  test('a canceled account picker does not exchange a token', () async {
    final driver = FakeGoogleSignInDriver();

    expect(
      await PlatformGoogleIdentityClient(driver: driver).authenticate(),
      isNull,
    );
    expect(driver.authenticateCalls, 1);
  });

  test('an empty ID token is rejected', () async {
    final driver = FakeGoogleSignInDriver()..token = '';

    await expectLater(
      PlatformGoogleIdentityClient(driver: driver).authenticate(),
      throwsFormatException,
    );
  });

  test('logout delegates once to the Google driver', () async {
    final driver = FakeGoogleSignInDriver();

    await PlatformGoogleIdentityClient(driver: driver).signOut();

    expect(driver.signOutCalls, 1);
    expect(
      driver.receivedServerClientId,
      '1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com',
    );
  });
}
