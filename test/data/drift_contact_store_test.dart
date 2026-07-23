import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/drift_contact_store.dart';
import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// A [QueryInterceptor] that makes every write statement fail, to simulate a
/// disk write error (full disk, corrupt file, etc.) without relying on
/// drift's own "already closed" behavior (which, for `NativeDatabase.memory`,
/// does not reliably reject queries issued after `close()`).
class _ThrowingWriteInterceptor extends QueryInterceptor {
  @override
  Future<int> runInsert(
      QueryExecutor executor, String statement, List<Object?> args) {
    throw Exception('simulated disk write failure (insert)');
  }

  @override
  Future<int> runUpdate(
      QueryExecutor executor, String statement, List<Object?> args) {
    throw Exception('simulated disk write failure (update)');
  }
}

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

  // --- Verification (Phase 2b Task 5, spec §5) ---

  group('setVerified', () {
    test('sets the verified flag in the mirror and persists it', () async {
      final store = DriftContactStore(db);
      await store.init();
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;
      store.upsertFromAnnounce(aliceId, await payloadFor(alice));
      await store.flush();

      var verification = await store.watchVerification(aliceId).first;
      expect(verification!.verified, isFalse);

      await store.setVerified(aliceId, true);

      verification = await store.watchVerification(aliceId).first;
      expect(verification!.verified, isTrue);

      // Persisted, not just mirrored -- a fresh store over the same DB
      // sees it too.
      final rows = await db.select(db.contacts).get();
      expect(rows.single.verified, isTrue);
    });

    test('can un-verify', () async {
      final store = DriftContactStore(db);
      await store.init();
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;
      store.upsertFromAnnounce(aliceId, await payloadFor(alice));
      await store.setVerified(aliceId, true);
      await store.flush();

      await store.setVerified(aliceId, false);

      final verification = await store.watchVerification(aliceId).first;
      expect(verification!.verified, isFalse);
    });
  });

  group('key-change detection (upsertFromAnnounce)', () {
    test('a brand-new contact starts unverified with no key-change stamp',
        () async {
      final store = DriftContactStore(db);
      await store.init();
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;

      store.upsertFromAnnounce(aliceId, await payloadFor(alice));
      await store.flush();

      final verification = await store.watchVerification(aliceId).first;
      expect(verification!.verified, isFalse);
      expect(verification.keyChangedAt, isNull);
    });

    test(
        're-announcing the SAME key preserves an existing verified flag '
        'and does not stamp a key change', () async {
      var now = DateTime.utc(2026, 4, 1);
      final store = DriftContactStore(db, clock: () => now);
      await store.init();
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;

      store.upsertFromAnnounce(aliceId, await payloadFor(alice));
      await store.setVerified(aliceId, true);
      await store.flush();

      // A later announce from the SAME identity (unchanged key) --
      // simulates a periodic re-ANNOUNCE / reconnect.
      now = DateTime.utc(2026, 4, 2);
      store.upsertFromAnnounce(aliceId, await payloadFor(alice));
      await store.flush();

      final verification = await store.watchVerification(aliceId).first;
      expect(verification!.verified, isTrue,
          reason: 'verified must survive an unchanged-key re-announce');
      expect(verification.keyChangedAt, isNull);
      // lastSeenAt still advances, though.
      expect(store.lastSeen(aliceId), now);
    });

    test(
        'a DIFFERENT key under the same fingerprint stamps keyChangedAt and '
        'clears verified', () async {
      var now = DateTime.utc(2026, 5, 1);
      final store = DriftContactStore(db, clock: () => now);
      await store.init();
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;

      store.upsertFromAnnounce(aliceId, await payloadFor(alice));
      await store.setVerified(aliceId, true);
      await store.flush();
      var verification = await store.watchVerification(aliceId).first;
      expect(verification!.verified, isTrue);
      expect(verification.keyChangedAt, isNull);

      // A DIFFERENT Ed25519 key claiming the same fingerprint would
      // actually derive a different DeviceId in reality (fingerprint IS
      // hash(edPub)) -- but MeshRouter/tests may re-key an existing
      // fingerprint entry directly to simulate a compromised/rotated key
      // scenario (e.g. via a crafted payload). Model that here by upserting
      // a payload with a different Ed25519 key under the SAME id.
      final mallory = await Identity.generate(displayName: 'Alice');
      now = DateTime.utc(2026, 5, 2);
      final rekeyedPayload = AnnouncePayload(
        ed25519PublicKey: await mallory.ed25519PublicBytes,
        x25519PublicKey: await alice.x25519PublicBytes,
        displayName: 'Alice',
      );
      store.upsertFromAnnounce(aliceId, rekeyedPayload);
      await store.flush();

      verification = await store.watchVerification(aliceId).first;
      expect(verification!.verified, isFalse,
          reason: 'a key change must clear verified (spec §5)');
      expect(verification.keyChangedAt, now);

      final rows = await db.select(db.contacts).get();
      expect(rows.single.verified, isFalse);
      expect(rows.single.keyChangedAt, now.millisecondsSinceEpoch);
    });

    test('watchVerification is null for an unknown contact', () async {
      final store = DriftContactStore(db);
      await store.init();
      final ghost = await (await Identity.generate(displayName: 'G')).deviceId;
      final verification = await store.watchVerification(ghost).first;
      expect(verification, isNull);
    });
  });

  // --- Write-behind error surfacing (P5 Task 4 / P2b deferred) ---

  group('write-behind error surfacing', () {
    test(
        'a failed persist is observable on writeErrors while the mirror '
        'stays authoritative for reads', () async {
      final throwingDb = AppDatabase(
          NativeDatabase.memory().interceptWith(_ThrowingWriteInterceptor()));
      final store = DriftContactStore(throwingDb);
      await store.init();
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;

      final errors = <Object>[];
      final sub = store.writeErrors.listen(errors.add);

      store.upsertFromAnnounce(aliceId, await payloadFor(alice));
      await store.flush(); // the write-behind ran (and failed) by now
      // writeErrors is a plain (non-sync) broadcast stream, so delivery to
      // the listener is scheduled a microtask after the write settles --
      // let that queue drain before asserting.
      await pumpEventQueue();

      expect(errors, isNotEmpty,
          reason: 'a failed write-behind write must be observable, not '
              'silently dropped');
      // The in-memory mirror is still authoritative for reads even though
      // the disk write failed -- a failed persist must not corrupt reads.
      expect(store.byId(aliceId)!.displayName, 'Alice');

      await sub.cancel();
      await throwingDb.close();
    });

    test('setVerified failures are also observable on writeErrors', () async {
      final throwingDb = AppDatabase(
          NativeDatabase.memory().interceptWith(_ThrowingWriteInterceptor()));
      final store = DriftContactStore(throwingDb);
      await store.init();
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;

      final errors = <Object>[];
      final sub = store.writeErrors.listen(errors.add);

      store.upsertFromAnnounce(aliceId, await payloadFor(alice));
      // setVerified's own write also fails; the returned Future rejects too
      // (existing behavior), but that must not prevent the error from also
      // reaching writeErrors.
      await store.setVerified(aliceId, true).catchError((_) {});
      await store.flush();
      await pumpEventQueue();

      expect(errors.length, greaterThanOrEqualTo(2));

      await sub.cancel();
      await throwingDb.close();
    });
  });
}
