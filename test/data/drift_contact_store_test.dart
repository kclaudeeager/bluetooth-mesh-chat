import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/drift_contact_store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

Future<AnnouncePayload> payloadFor(Identity id) async => AnnouncePayload(
      ed25519PublicKey: await id.ed25519PublicBytes,
      x25519PublicKey: await id.x25519PublicBytes,
      displayName: id.displayName,
    );

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  // --- Behavior parity with InMemoryContactStore (ported from
  // test/core/mesh/contact_store_test.dart) ---

  test('upsert stores keys, name and lastSeen; byId/ed25519For/x25519For',
      () async {
    var now = DateTime.utc(2026, 1, 1);
    final store = DriftContactStore(db, clock: () => now);
    await store.init();
    final alice = await Identity.generate(displayName: 'Alice');
    final aliceId = await alice.deviceId;

    store.upsertFromAnnounce(aliceId, await payloadFor(alice));
    // Synchronous read-after-write: no await needed before these asserts.
    expect(store.byId(aliceId)!.displayName, 'Alice');
    expect(store.ed25519For(aliceId), await alice.ed25519PublicBytes);
    expect(store.x25519For(aliceId), await alice.x25519PublicBytes);
    expect(store.lastSeen(aliceId), DateTime.utc(2026, 1, 1));
    expect(store.all.length, 1);

    now = DateTime.utc(2026, 1, 2);
    store.upsertFromAnnounce(aliceId, await payloadFor(alice));
    expect(store.lastSeen(aliceId), DateTime.utc(2026, 1, 2));
    expect(store.all.length, 1); // updated, not duplicated

    await store.flush();
  });

  test('unknown id returns nulls', () async {
    final store = DriftContactStore(db);
    await store.init();
    final ghost = await (await Identity.generate(displayName: 'G')).deviceId;
    expect(store.byId(ghost), isNull);
    expect(store.ed25519For(ghost), isNull);
    expect(store.x25519For(ghost), isNull);
    expect(store.lastSeen(ghost), isNull);
  });

  // --- Drift-specific: durable persistence across store instances ---

  test('persists across a fresh store instance over the same database',
      () async {
    final now = DateTime.utc(2026, 3, 1);
    final store1 = DriftContactStore(db, clock: () => now);
    await store1.init();
    final alice = await Identity.generate(displayName: 'Alice');
    final aliceId = await alice.deviceId;

    store1.upsertFromAnnounce(aliceId, await payloadFor(alice));
    await store1.flush(); // ensure the write-behind reached the DB

    final store2 = DriftContactStore(db);
    await store2.init(); // hydrate from the DB, not from store1's mirror

    final reloaded = store2.byId(aliceId);
    expect(reloaded, isNotNull);
    expect(reloaded!.displayName, 'Alice');
    expect(reloaded.ed25519PublicKey, await alice.ed25519PublicBytes);
    expect(reloaded.x25519PublicKey, await alice.x25519PublicBytes);
    expect(store2.lastSeen(aliceId), now);
    expect(store2.all.length, 1);
  });

  test('a second upsert (update) also persists and replaces, not duplicates',
      () async {
    var now = DateTime.utc(2026, 3, 1);
    final store1 = DriftContactStore(db, clock: () => now);
    await store1.init();
    final alice = await Identity.generate(displayName: 'Alice');
    final aliceId = await alice.deviceId;

    store1.upsertFromAnnounce(aliceId, await payloadFor(alice));
    await store1.flush();

    now = DateTime.utc(2026, 3, 2);
    store1.upsertFromAnnounce(aliceId, await payloadFor(alice));
    await store1.flush();

    final rows = await db.select(db.contacts).get();
    expect(rows.length, 1); // insert-or-replace, not a second row

    final store2 = DriftContactStore(db);
    await store2.init();
    expect(store2.lastSeen(aliceId), DateTime.utc(2026, 3, 2));
  });
}
