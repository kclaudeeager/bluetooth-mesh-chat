import 'dart:typed_data';

import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/drift_forward_queue.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List blob(int size, int fill) =>
    Uint8List.fromList(List.filled(size, fill));

void main() {
  late AppDatabase db;
  final carol = DeviceId.fromHex('0102030405060708');
  final dave = DeviceId.fromHex('1112131415161718');

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  // --- Behavior parity with InMemoryForwardQueue (ported from
  // test/core/mesh/forward_queue_test.dart) ---

  test('takeFor returns FIFO entries for that recipient only, and removes them',
      () async {
    final q = DriftForwardQueue(db);
    await q.init();
    q.enqueue(carol, blob(3, 1));
    q.enqueue(dave, blob(3, 2));
    q.enqueue(carol, blob(3, 3));

    final got = q.takeFor(carol);
    expect(got.length, 2);
    expect(got[0][0], 1);
    expect(got[1][0], 3);
    expect(q.takeFor(carol), isEmpty); // drained
    expect(q.takeFor(dave).single[0], 2);
    await q.flush();
  });

  test('expired entries are not delivered', () async {
    var now = DateTime.utc(2026, 1, 1);
    final q = DriftForwardQueue(
        db, expiry: const Duration(hours: 24), clock: () => now);
    await q.init();
    q.enqueue(carol, blob(3, 1));
    now = now.add(const Duration(hours: 25));
    expect(q.takeFor(carol), isEmpty);
    await q.flush();
  });

  test('byte cap evicts oldest first', () async {
    final q = DriftForwardQueue(db, maxBytes: 250);
    await q.init();
    q.enqueue(carol, blob(100, 1));
    q.enqueue(carol, blob(100, 2));
    q.enqueue(carol, blob(100, 3)); // 300 > 250 → evict oldest
    expect(q.totalBytes, lessThanOrEqualTo(250));
    final got = q.takeFor(carol);
    expect(got.length, 2);
    expect(got[0][0], 2);
    expect(got[1][0], 3);
    await q.flush();
  });

  // --- Drift-specific: durable persistence across store instances ---

  test('persists across a fresh queue instance over the same database',
      () async {
    final q1 = DriftForwardQueue(db);
    await q1.init();
    q1.enqueue(carol, blob(3, 9));
    await q1.flush(); // ensure the write-behind reached the DB

    final rows = await db.select(db.forwardQueueRows).get();
    expect(rows.length, 1);
    expect(rows.single.recipientId, carol.hex);
    expect(rows.single.packetBytes, equals(blob(3, 9)));

    final q2 = DriftForwardQueue(db);
    await q2.init(); // hydrate from the DB, not q1's mirror

    expect(q2.totalBytes, 3);
    final got = q2.takeFor(carol);
    expect(got.single, equals(blob(3, 9)));
    await q2.flush();

    // takeFor deleted the row durably too.
    final q3 = DriftForwardQueue(db);
    await q3.init();
    expect(q3.totalBytes, 0);
  });

  test('eviction and drain deletes rows from the database, not just the mirror',
      () async {
    final q = DriftForwardQueue(db, maxBytes: 250);
    await q.init();
    q.enqueue(carol, blob(100, 1));
    q.enqueue(carol, blob(100, 2));
    q.enqueue(carol, blob(100, 3)); // evicts the first
    await q.flush();

    var rows = await db.select(db.forwardQueueRows).get();
    expect(rows.length, 2); // the evicted entry's row was deleted too

    q.takeFor(carol);
    await q.flush();

    rows = await db.select(db.forwardQueueRows).get();
    expect(rows, isEmpty);
  });
}
