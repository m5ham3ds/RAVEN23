import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/data/models/auth_action_link.dart';

void main() {
  final resetToken = List.filled(64, 'A').join();
  final verificationToken = List.filled(64, 'V').join();

  test('parses reset links and preserves plus-addressed email', () {
    final uri = Uri.https('raven23w.github.io', '/auth/action', {
      'action': 'reset-password',
      'email': 'queue+recovery@example.test',
      'token': resetToken,
      'source': 'mobile',
    });

    final link = AuthActionLink.parse(uri.toString());
    expect(link, isA<ResetPasswordAction>());
    final reset = link! as ResetPasswordAction;
    expect(reset.email, 'queue+recovery@example.test');
    expect(reset.token, resetToken);
    expect(reset.dispatchKey, isNot(contains(resetToken)));
  });

  test('parses verification links with a positive account identifier', () {
    final uri = Uri.https('raven23w.github.io', '/auth/action', {
      'action': 'verify-email',
      'user_id': '23',
      'token': verificationToken,
    });

    final link = AuthActionLink.parse(uri.toString());
    expect(link, isA<VerifyEmailAction>());
    expect((link! as VerifyEmailAction).userId, 23);
  });

  test('rejects untrusted hosts, schemes, ports and paths', () {
    final candidates = [
      'http://raven23w.github.io/auth/action?action=verify-email&user_id=23&token=$verificationToken',
      'https://www.raven23w.github.io/auth/action?action=verify-email&user_id=23&token=$verificationToken',
      'https://raven23w.github.io:444/auth/action?action=verify-email&user_id=23&token=$verificationToken',
      'https://raven23w.github.io/other?action=verify-email&user_id=23&token=$verificationToken',
      'https://attacker.test/auth/action?action=verify-email&user_id=23&token=$verificationToken',
    ];
    for (final value in candidates) {
      expect(AuthActionLink.parse(value), isNull);
    }
  });

  test('rejects unknown actions, malformed emails and invalid token sizes', () {
    expect(
      AuthActionLink.parse(
        'https://raven23w.github.io/auth/action?action=unknown&token=$resetToken',
      ),
      isNull,
    );
    expect(
      AuthActionLink.parse(
        'https://raven23w.github.io/auth/action?action=verify-email&user_id=23&token=short',
      ),
      isNull,
    );
    expect(
      AuthActionLink.parse(
        'https://raven23w.github.io/auth/action?action=verify-email&user_id=23&token=${List.filled(129, 'V').join()}',
      ),
      isNull,
    );
    expect(
      AuthActionLink.parse(
        'https://raven23w.github.io/auth/action?action=verify-email&user_id=0&token=$verificationToken',
      ),
      isNull,
    );
    expect(
      AuthActionLink.parse(
        'https://raven23w.github.io/auth/action?action=reset-password&email=bad&token=$resetToken',
      ),
      isNull,
    );
  });

  test('rejects duplicate action and token query parameters', () {
    expect(
      AuthActionLink.parse(
        'https://raven23w.github.io/auth/action?action=verify-email&action=reset-password&user_id=23&token=$verificationToken',
      ),
      isNull,
    );
    expect(
      AuthActionLink.parse(
        'https://raven23w.github.io/auth/action?action=verify-email&user_id=23&token=$verificationToken&token=$verificationToken',
      ),
      isNull,
    );
  });
}
