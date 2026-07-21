import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/mesh/dedup_cache.dart';

Uint8List id(int n) {
  final b = Uint8List(8);
  b.buffer.asByteData().setUint64(0, n, Endian.little);
  return b;
}

void main() {
  test('first sight is not a duplicate, second is', () {
    final cache = DedupCache();
    expect(cache.checkAndAdd(id(1)), isFalse);
    expect(cache.checkAndAdd(id(1)), isTrue);
    expect(cache.checkAndAdd(id(2)), isFalse);
  });

  test('evicts oldest beyond capacity', () {
    final cache = DedupCache(capacity: 3);
    cache.checkAndAdd(id(1));
    cache.checkAndAdd(id(2));
    cache.checkAndAdd(id(3));
    cache.checkAndAdd(id(4)); // evicts 1
    expect(cache.length, 3);
    expect(cache.checkAndAdd(id(1)), isFalse); // forgotten → re-added
    expect(cache.checkAndAdd(id(4)), isTrue); // still known
  });

  test('entries expire', () {
    var now = DateTime.utc(2026, 1, 1);
    final cache = DedupCache(
        expiry: const Duration(hours: 12), clock: () => now);
    cache.checkAndAdd(id(1));
    now = now.add(const Duration(hours: 11));
    expect(cache.checkAndAdd(id(1)), isTrue); // still fresh
    now = now.add(const Duration(hours: 2)); // 13h after insert… but
    // checkAndAdd above refreshed nothing: expiry counts from insertion.
    expect(cache.checkAndAdd(id(1)), isFalse); // expired → treated as new
  });
}
