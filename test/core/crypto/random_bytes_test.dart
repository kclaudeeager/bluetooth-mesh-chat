import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/crypto/random_bytes.dart';

void main() {
  test('returns requested length', () {
    expect(randomBytes(8).length, 8);
    expect(randomBytes(32).length, 32);
  });

  test('two calls differ (overwhelmingly likely)', () {
    expect(randomBytes(16), isNot(equals(randomBytes(16))));
  });
}
