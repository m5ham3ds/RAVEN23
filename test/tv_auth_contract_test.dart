import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/data/validation/username_validation.dart';

void main() {
  group('RAVEN23 username validation matches Laravel', () {
    test('accepts the minimum and maximum valid username lengths', () {
      expect(isValidRaven23Username('abcde'), isTrue);
      expect(isValidRaven23Username(List.filled(30, 'a').join()), isTrue);
      expect(isValidRaven23Username('raven_23'), isTrue);
      expect(isValidRaven23Username('user2026'), isTrue);
    });

    test('rejects usernames outside the 5–30 character bounds', () {
      expect(isValidRaven23Username(''), isFalse);
      expect(isValidRaven23Username('abc'), isFalse);
      expect(isValidRaven23Username('abcd'), isFalse);
      expect(isValidRaven23Username(List.filled(31, 'a').join()), isFalse);
    });

    test('rejects punctuation, whitespace and non-ASCII letters', () {
      expect(isValidRaven23Username('raven-23'), isFalse);
      expect(isValidRaven23Username('raven 23'), isFalse);
      expect(isValidRaven23Username('رڤن23'), isFalse);
    });
  });
}
