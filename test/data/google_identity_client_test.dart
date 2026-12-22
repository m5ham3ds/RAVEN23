import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:raven23/data/sources/google_identity_client.dart';

class FakeGoogleSignInDriver implements GoogleSignInDriver {
  FakeGoogleSignInDriver({this.token, this.error});

  String? token;
  Object? error;
  String? receivedServerClientId;
  int authenticateCalls = 0;
  int signOutCalls = 0;

  @override
  Future<String> authenticate({required String serverClientId}) async {
    authenticateCalls++;
    receivedServerClientId = serverClientId;
    if (error case final value?) throw value;
    final value = token;
    if (value == null || value.trim().isEmpty) {
      throw const GoogleIdentityTokenException();
    }
    return value;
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

  test('a canceled result after account selection is not swallowed', () async {
    final canceled = GoogleSignInException(
      code: GoogleSignInExceptionCode.canceled,
      description: 'Credential Manager returned canceled after account selection.',
    );
    final driver = FakeGoogleSignInDriver()..error = canceled;

    await expectLater(
      PlatformGoogleIdentityClient(driver: driver).authenticate(),
      throwsA(same(canceled)),
    );
  });

  test('a missing ID token is an explicit failure, not a cancellation', () async {
    final driver = FakeGoogleSignInDriver();

    await expectLater(
      PlatformGoogleIdentityClient(driver: driver).authenticate(),
      throwsA(isA<GoogleIdentityTokenException>()),
    );
  });

  test('an empty ID token is rejected', () async {
    final driver = FakeGoogleSignInDriver()..token = '';

    await expectLater(
      PlatformGoogleIdentityClient(driver: driver).authenticate(),
      throwsA(isA<GoogleIdentityTokenException>()),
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
