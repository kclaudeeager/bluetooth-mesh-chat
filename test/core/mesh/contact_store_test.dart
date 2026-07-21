import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';

Future<AnnouncePayload> payloadFor(Identity id) async => AnnouncePayload(
      ed25519PublicKey: await id.ed25519PublicBytes,
      x25519PublicKey: await id.x25519PublicBytes,
      displayName: id.displayName,
    );

void main() {
  test('upsert stores keys, name and lastSeen; byId/ed25519For/x25519For',
      () async {
    var now = DateTime.utc(2026, 1, 1);
    final store = InMemoryContactStore(clock: () => now);
    final alice = await Identity.generate(displayName: 'Alice');
    final aliceId = await alice.deviceId;

    store.upsertFromAnnounce(aliceId, await payloadFor(alice));
    expect(store.byId(aliceId)!.displayName, 'Alice');
    expect(store.ed25519For(aliceId), await alice.ed25519PublicBytes);
    expect(store.x25519For(aliceId), await alice.x25519PublicBytes);
    expect(store.lastSeen(aliceId), DateTime.utc(2026, 1, 1));
    expect(store.all.length, 1);

    now = DateTime.utc(2026, 1, 2);
    store.upsertFromAnnounce(aliceId, await payloadFor(alice));
    expect(store.lastSeen(aliceId), DateTime.utc(2026, 1, 2));
    expect(store.all.length, 1); // updated, not duplicated
  });

  test('unknown id returns nulls', () async {
    final store = InMemoryContactStore();
    final ghost = await (await Identity.generate(displayName: 'G')).deviceId;
    expect(store.byId(ghost), isNull);
    expect(store.ed25519For(ghost), isNull);
    expect(store.x25519For(ghost), isNull);
    expect(store.lastSeen(ghost), isNull);
  });
}
