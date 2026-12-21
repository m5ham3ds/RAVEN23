import 'package:flutter_test/flutter_test.dart';
import 'package:raven23/tv/screens/tv_auth_screen.dart';

void main() {
  group('TV registration username contract', () {
    test('accepts the Laravel minimum and maximum lengths', () {
      expect(isRaven23TvUsernameLengthValid('abcde'), isTrue);
      expect(isRaven23TvUsernameLengthValid('a' * 30), isTrue);
    });

    test('rejects usernames shorter than 5 or longer than 30 characters', () {
      expect(isRaven23TvUsernameLengthValid('abc'), isFalse);
      expect(isRaven23TvUsernameLengthValid('abcd'), isFalse);
      expect(isRaven23TvUsernameLengthValid('a' * 31), isFalse);
    });
  });
}
