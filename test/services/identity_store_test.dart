import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/services/identity_store.dart';

import '../support/fake_secure_storage.dart';

void main() {
  test('exists is false before any identity has been created', () async {
    final storage = FakeSecureStorage();
    final store = IdentityStore(storage);

    expect(await store.exists, isFalse);
  });

  test(
    'first loadOrCreate generates an identity and persists it',
    () async {
      final storage = FakeSecureStorage();
      final store = IdentityStore(storage);

      expect(await store.exists, isFalse);

      final identity = await store.loadOrCreate(
        defaultDisplayName: () => 'Alice',
      );

      expect(identity.displayName, 'Alice');
      expect(await store.exists, isTrue);

      // Keys were actually written to storage (not just held in memory).
      expect(storage.contents['identity.ed25519Seed'], isNotNull);
      expect(storage.contents['identity.x25519Seed'], isNotNull);
      expect(storage.contents['identity.displayName'], 'Alice');
    },
  );

  test(
    'a second loadOrCreate on the same storage reconstructs the SAME '
    'identity (same deviceId + same public keys), proving durable '
    'reconstruction rather than regeneration',
    () async {
      final storage = FakeSecureStorage();

      final first = await IdentityStore(
        storage,
      ).loadOrCreate(defaultDisplayName: () => 'Alice');

      // A brand new IdentityStore instance over the SAME fake storage,
      // simulating a fresh app launch.
      final second = await IdentityStore(
        storage,
      ).loadOrCreate(defaultDisplayName: () => 'should not be used');

      expect(await second.deviceId, await first.deviceId);
      expect(await second.ed25519PublicBytes, await first.ed25519PublicBytes);
      expect(await second.x25519PublicBytes, await first.x25519PublicBytes);
      // The persisted display name wins over the (different) default
      // supplied on the second call.
      expect(second.displayName, 'Alice');
    },
  );

  test(
    'setDisplayName updates the persisted name, reflected on next '
    'loadOrCreate',
    () async {
      final storage = FakeSecureStorage();
      final store = IdentityStore(storage);

      final original = await store.loadOrCreate(
        defaultDisplayName: () => 'Alice',
      );

      await store.setDisplayName('Alicia');

      final reloaded = await IdentityStore(
        storage,
      ).loadOrCreate(defaultDisplayName: () => 'unused');

      expect(reloaded.displayName, 'Alicia');
      // Identity itself (keys) is unchanged by the rename.
      expect(await reloaded.deviceId, await original.deviceId);
    },
  );
}
