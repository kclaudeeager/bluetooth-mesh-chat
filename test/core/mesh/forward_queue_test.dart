import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/mesh/forward_queue.dart';

Uint8List blob(int size, int fill) =>
    Uint8List.fromList(List.filled(size, fill));

void main() {
  final carol = DeviceId.fromHex('0102030405060708090a0b0c0d0e0f10');
  final dave = DeviceId.fromHex('1112131415161718191a1b1c1d1e1f10');

  test('takeFor returns FIFO entries for that recipient only, and removes them',
      () {
    final q = InMemoryForwardQueue();
    q.enqueue(carol, blob(3, 1));
    q.enqueue(dave, blob(3, 2));
    q.enqueue(carol, blob(3, 3));

    final got = q.takeFor(carol);
    expect(got.length, 2);
    expect(got[0][0], 1);
    expect(got[1][0], 3);
    expect(q.takeFor(carol), isEmpty); // drained
    expect(q.takeFor(dave).single[0], 2);
  });

  test('expired entries are not delivered', () {
    var now = DateTime.utc(2026, 1, 1);
    final q = InMemoryForwardQueue(
        expiry: const Duration(hours: 24), clock: () => now);
    q.enqueue(carol, blob(3, 1));
    now = now.add(const Duration(hours: 25));
    expect(q.takeFor(carol), isEmpty);
  });

  test('byte cap evicts oldest first', () {
    final q = InMemoryForwardQueue(maxBytes: 250);
    q.enqueue(carol, blob(100, 1));
    q.enqueue(carol, blob(100, 2));
    q.enqueue(carol, blob(100, 3)); // 300 > 250 → evict oldest
    expect(q.totalBytes, lessThanOrEqualTo(250));
    final got = q.takeFor(carol);
    expect(got.length, 2);
    expect(got[0][0], 2);
    expect(got[1][0], 3);
  });
}
