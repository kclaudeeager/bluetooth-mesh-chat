import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/services/identity_store.dart';

import '../support/fake_secure_storage.dart';

const _identityKey = 'identity.v1';

void main() {
  test('exists is false before any identity has been created', () async {
    final storage = FakeSecureStorage();
    final store = IdentityStore(storage);

    expect(await store.exists, isFalse);
  });

  test(
    'exists is false when storage has unrelated keys but no identity blob '
    '(no partial state can make exists disagree with loadOrCreate: there '
    'is only one key to check)',
    () async {
      final storage = FakeSecureStorage();
      await storage.write(key: 'some.other.key', value: 'unrelated-value');
      final store = IdentityStore(storage);

      expect(await store.exists, isFalse);

      // loadOrCreate agrees: it sees no blob and generates a fresh
      // identity rather than throwing, since the identity key itself is
      // genuinely absent.
      final identity = await store.loadOrCreate(
        defaultDisplayName: () => 'Alice',
      );
      expect(identity.displayName, 'Alice');
      expect(await store.exists, isTrue);
    },
  );

  test(
    'first loadOrCreate generates an identity and persists it as a single '
    'atomic JSON blob under one storage key',
    () async {
      final storage = FakeSecureStorage();
      final store = IdentityStore(storage);

      expect(await store.exists, isFalse);

      final identity = await store.loadOrCreate(
        defaultDisplayName: () => 'Alice',
      );

      expect(identity.displayName, 'Alice');
      expect(await store.exists, isTrue);

      // Exactly one key was written, and it holds all three fields -
      // proving a single atomic write rather than three independent ones.
      expect(storage.contents.keys, [_identityKey]);
      final blob =
          jsonDecode(storage.contents[_identityKey]!) as Map<String, dynamic>;
      expect(blob['ed25519Seed'], isNotNull);
      expect(blob['x25519Seed'], isNotNull);
      expect(blob['displayName'], 'Alice');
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
    'setDisplayName updates the name within the blob, a subsequent '
    'loadOrCreate reflects it, and deviceId is unchanged',
    () async {
      final storage = FakeSecureStorage();
      final store = IdentityStore(storage);

      final original = await store.loadOrCreate(
        defaultDisplayName: () => 'Alice',
      );

      await store.setDisplayName('Alicia');

      // Still exactly one key, still atomic.
      expect(storage.contents.keys, [_identityKey]);
      final blob =
          jsonDecode(storage.contents[_identityKey]!) as Map<String, dynamic>;
      expect(blob['displayName'], 'Alicia');

      final reloaded = await IdentityStore(
        storage,
      ).loadOrCreate(defaultDisplayName: () => 'unused');

      expect(reloaded.displayName, 'Alicia');
      // Identity itself (keys) is unchanged by the rename.
      expect(await reloaded.deviceId, await original.deviceId);
      expect(
        await reloaded.ed25519PublicBytes,
        await original.ed25519PublicBytes,
      );
    },
  );

  test(
    'setDisplayName before any identity exists throws rather than '
    'creating a seedless blob',
    () async {
      final storage = FakeSecureStorage();
      final store = IdentityStore(storage);

      await expectLater(store.setDisplayName('Alice'), throwsStateError);
      expect(await store.exists, isFalse);
    },
  );

  test(
    'loadOrCreate throws IdentityCorruptedException when the stored blob '
    'is invalid JSON, and does NOT overwrite the corrupted blob (proving '
    'it never silently regenerates over possibly-recoverable data)',
    () async {
      final storage = FakeSecureStorage();
      final store = IdentityStore(storage);

      await store.loadOrCreate(defaultDisplayName: () => 'Alice');

      const corruptValue = 'this is not valid JSON {{{';
      await storage.write(key: _identityKey, value: corruptValue);

      await expectLater(
        store.loadOrCreate(defaultDisplayName: () => 'Bob'),
        throwsA(isA<IdentityCorruptedException>()),
      );

      // The corrupted blob was left exactly as-is: no silent regeneration
      // overwrote it with a fresh (different) identity.
      expect(storage.contents[_identityKey], corruptValue);
    },
  );

  test(
    'loadOrCreate throws IdentityCorruptedException when the blob is '
    'valid JSON but a seed is not valid base64 / not 32 bytes, and leaves '
    'the stored blob untouched',
    () async {
      final storage = FakeSecureStorage();
      final store = IdentityStore(storage);

      await store.loadOrCreate(defaultDisplayName: () => 'Alice');
      final goodBlob = storage.contents[_identityKey]!;

      final tampered = jsonDecode(goodBlob) as Map<String, dynamic>;
      tampered['x25519Seed'] = 'not-base64!!!';
      final tamperedValue = jsonEncode(tampered);
      await storage.write(key: _identityKey, value: tamperedValue);

      await expectLater(
        store.loadOrCreate(defaultDisplayName: () => 'Bob'),
        throwsA(isA<IdentityCorruptedException>()),
      );

      expect(storage.contents[_identityKey], tamperedValue);
    },
  );

  test(
    'loadOrCreate throws IdentityCorruptedException when a required field '
    'is missing from an otherwise-valid JSON blob',
    () async {
      final storage = FakeSecureStorage();
      final store = IdentityStore(storage);

      await store.loadOrCreate(defaultDisplayName: () => 'Alice');
      final goodBlob = storage.contents[_identityKey]!;

      final tampered = jsonDecode(goodBlob) as Map<String, dynamic>;
      tampered.remove('x25519Seed');
      final tamperedValue = jsonEncode(tampered);
      await storage.write(key: _identityKey, value: tamperedValue);

      await expectLater(
        store.loadOrCreate(defaultDisplayName: () => 'Bob'),
        throwsA(isA<IdentityCorruptedException>()),
      );

      expect(storage.contents[_identityKey], tamperedValue);
    },
  );

  group('onboarded flag', () {
    test(
      'isOnboarded is false before any identity exists',
      () async {
        final storage = FakeSecureStorage();
        final store = IdentityStore(storage);

        expect(await store.isOnboarded(), isFalse);
      },
    );

    test(
      'isOnboarded is false for a freshly created identity (loadOrCreate '
      'never sets it), and true only after setOnboarded',
      () async {
        final storage = FakeSecureStorage();
        final store = IdentityStore(storage);

        await store.loadOrCreate(defaultDisplayName: () => 'Alice');
        expect(await store.isOnboarded(), isFalse);

        await store.setOnboarded();
        expect(await store.isOnboarded(), isTrue);
      },
    );

    test(
      'setOnboarded stores the flag inside the same single atomic blob '
      '(still exactly one storage key) and does not disturb other fields',
      () async {
        final storage = FakeSecureStorage();
        final store = IdentityStore(storage);

        await store.loadOrCreate(defaultDisplayName: () => 'Alice');
        await store.setOnboarded();

        expect(storage.contents.keys, [_identityKey]);
        final blob =
            jsonDecode(storage.contents[_identityKey]!)
                as Map<String, dynamic>;
        expect(blob['onboarded'], isTrue);
        expect(blob['displayName'], 'Alice');
        expect(blob['ed25519Seed'], isNotNull);
        expect(blob['x25519Seed'], isNotNull);
      },
    );

    test(
      'setOnboarded before any identity exists throws rather than '
      'creating a seedless blob',
      () async {
        final storage = FakeSecureStorage();
        final store = IdentityStore(storage);

        await expectLater(store.setOnboarded(), throwsStateError);
        expect(await store.exists, isFalse);
      },
    );

    test(
      'onboarded survives across a fresh IdentityStore instance over the '
      'same storage (simulating a later app launch)',
      () async {
        final storage = FakeSecureStorage();
        await IdentityStore(
          storage,
        ).loadOrCreate(defaultDisplayName: () => 'Alice');
        await IdentityStore(storage).setOnboarded();

        final reloaded = IdentityStore(storage);
        expect(await reloaded.isOnboarded(), isTrue);
      },
    );
  });

  group('reset', () {
    test(
      'reset deletes the persisted blob, so the next loadOrCreate '
      'generates a brand-new identity (different deviceId) and '
      'isOnboarded goes back to false',
      () async {
        final storage = FakeSecureStorage();
        final store = IdentityStore(storage);

        final original = await store.loadOrCreate(
          defaultDisplayName: () => 'Alice',
        );
        await store.setOnboarded();
        expect(await store.exists, isTrue);
        expect(await store.isOnboarded(), isTrue);

        await store.reset();

        expect(await store.exists, isFalse);
        expect(await store.isOnboarded(), isFalse);

        final regenerated = await store.loadOrCreate(
          defaultDisplayName: () => 'Bob',
        );
        expect(regenerated.displayName, 'Bob');
        expect(
          await regenerated.deviceId,
          isNot(await original.deviceId),
        );
      },
    );

    test(
      'reset on a corrupted blob clears it, letting loadOrCreate recover '
      'with a fresh identity instead of throwing forever',
      () async {
        final storage = FakeSecureStorage();
        final store = IdentityStore(storage);

        await store.loadOrCreate(defaultDisplayName: () => 'Alice');
        await storage.write(key: _identityKey, value: 'corrupted {{{');

        await expectLater(
          store.loadOrCreate(defaultDisplayName: () => 'unused'),
          throwsA(isA<IdentityCorruptedException>()),
        );

        await store.reset();

        final recovered = await store.loadOrCreate(
          defaultDisplayName: () => 'Fresh',
        );
        expect(recovered.displayName, 'Fresh');
        expect(await store.isOnboarded(), isFalse);
      },
    );
  });
}
