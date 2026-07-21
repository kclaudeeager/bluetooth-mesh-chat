import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/mesh/token_bucket.dart';

void main() {
  test('allows burst then blocks, refills over time', () {
    var now = DateTime.utc(2026, 1, 1);
    final bucket = TokenBucket(
        ratePerSecond: 10, burst: 3, clock: () => now);
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isFalse); // burst exhausted
    now = now.add(const Duration(milliseconds: 100)); // +1 token
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isFalse);
  });

  test('refill caps at burst', () {
    var now = DateTime.utc(2026, 1, 1);
    final bucket = TokenBucket(
        ratePerSecond: 10, burst: 2, clock: () => now);
    now = now.add(const Duration(minutes: 5));
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isFalse);
  });
}
