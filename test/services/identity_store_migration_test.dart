import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:bluetooth_chat/services/identity_store.dart';

import '../support/fake_secure_storage.dart';

const _identityKey = 'identity.v1';
const _migrationKey = 'identity.v1.migrating';

/// The iOS accessibility the app is configured with today (see
/// `secureStorageProvider`, hardened in P6-T2).
const _currentAccessibility = KeychainAccessibility.first_unlock_this_device;

/// The iOS accessibility every build BEFORE P6-T2 used — the plugin default.
const _legacyAccessibility = KeychainAccessibility.unlocked;

/// A [FlutterSecureStorage] fake that — unlike the shared [FakeSecureStorage]
/// — models the one piece of iOS Keychain behavior this regression hinges on:
///
///  * `kSecAttrAccessible` participates in the keychain *query*, so a `read`
///    issued under one accessibility cannot see an item stored under another.
///  * `kSecAttrAccessible` is NOT part of an item's add-time primary key
///    (account + service), so at most one item can exist per key; a `write`
///    that ends up doing `SecItemAdd` while an item with a *different*
///    accessibility already exists collides with `errSecDuplicateItem`
///    (`-25299`) — exactly the crash this test guards against.
///  * `delete` clears the accessibility constraint from its query, so it
///    removes the item regardless of how it was stored.
///
/// A `null` `iOptions` models the store's configured default accessibility
/// ([_currentAccessibility]) — which is what [IdentityStore]'s normal
/// read/write calls (passing no per-call options) inherit on-device.
class _AccessibilityAwareFakeSecureStorage extends FlutterSecureStorage {
  final Map<String, ({String value, KeychainAccessibility accessibility})>
  _store = {};

  /// When > 0, the next this-many writes to [_identityKey] throw instead of
  /// persisting — modeling a process kill / transient Keychain failure at the
  /// re-add step of a migration, after the legacy item has already been
  /// deleted. Writes to other keys (e.g. the staging backup) are unaffected.
  int _failIdentityWrites = 0;

  void failNextIdentityWrites(int n) => _failIdentityWrites = n;

  KeychainAccessibility _accessibilityOf(AppleOptions? iOptions) =>
      iOptions?.accessibility ?? _currentAccessibility;

  /// Seeds an item as an older build would have: a value stored under the
  /// legacy accessibility, invisible to a current-accessibility read.
  void seedLegacy(String key, String value) {
    _store[key] = (value: value, accessibility: _legacyAccessibility);
  }

  ({String value, KeychainAccessibility accessibility})? entryOf(String key) =>
      _store[key];

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final entry = _store[key];
    if (entry == null) return null;
    // Query accessibility must match the stored item's, or it is not found.
    return entry.accessibility == _accessibilityOf(iOptions)
        ? entry.value
        : null;
  }

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    return await read(key: key, iOptions: iOptions) != null;
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (key == _identityKey && _failIdentityWrites > 0) {
      _failIdentityWrites--;
      throw StateError('simulated transient keychain write failure');
    }
    if (value == null) {
      _store.remove(key);
      return;
    }
    final requested = _accessibilityOf(iOptions);
    final entry = _store[key];
    if (entry == null || entry.accessibility == requested) {
      // No existing item, or same accessibility -> a plain add/update.
      _store[key] = (value: value, accessibility: requested);
      return;
    }
    // An item already exists under a DIFFERENT accessibility: the plugin's
    // query-based `containsKey` misses it, so `write` attempts `SecItemAdd`
    // and the Keychain rejects the duplicate primary key.
    throw PlatformException(
      code: 'Unexpected security result code',
      message: 'The specified item already exists in the keychain.',
      details: -25299,
    );
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    // delete() clears the accessibility constraint, so it removes the item
    // whatever accessibility it was stored under.
    _store.remove(key);
  }
}

void main() {
  // Builds a real, valid identity blob (and its deviceId) the way an older
  // app version would have persisted it, using the plain fake.
  Future<({String blob, String deviceIdHex, List<int> ed25519Pub})>
  makeLegacyBlob(String displayName, {bool onboarded = false}) async {
    final plain = FakeSecureStorage();
    final store = IdentityStore(plain);
    final identity = await store.loadOrCreate(
      defaultDisplayName: () => displayName,
    );
    if (onboarded) {
      await store.setOnboarded();
    }
    return (
      blob: plain.contents[_identityKey]!,
      deviceIdHex: (await identity.deviceId).hex,
      ed25519Pub: await identity.ed25519PublicBytes,
    );
  }

  test(
    'loadOrCreate migrates an identity written under the legacy iOS '
    'accessibility, preserving the deviceId instead of crashing with '
    '-25299 or silently regenerating (P6-T2 regression)',
    () async {
      final legacy = await makeLegacyBlob('Alice');

      final storage = _AccessibilityAwareFakeSecureStorage()
        ..seedLegacy(_identityKey, legacy.blob);
      final store = IdentityStore(storage);

      // Must NOT throw the -25299 PlatformException, and must return the
      // SAME identity that the legacy build persisted.
      final migrated = await store.loadOrCreate(
        defaultDisplayName: () => 'should not be used',
      );

      expect(migrated.displayName, 'Alice');
      expect((await migrated.deviceId).hex, legacy.deviceIdHex);
      expect(await migrated.ed25519PublicBytes, legacy.ed25519Pub);
    },
  );

  test(
    'after migration the blob is re-persisted under the current '
    'accessibility, so an ordinary reload sees it and does not migrate again',
    () async {
      final legacy = await makeLegacyBlob('Alice');

      final storage = _AccessibilityAwareFakeSecureStorage()
        ..seedLegacy(_identityKey, legacy.blob);

      await IdentityStore(
        storage,
      ).loadOrCreate(defaultDisplayName: () => 'unused');

      // The item now lives under the current accessibility...
      final entry = storage.entryOf(_identityKey)!;
      expect(entry.accessibility, _currentAccessibility);
      expect(entry.value, legacy.blob);

      // ...so a fresh store (new app launch) loads it via the normal path,
      // still the same identity, with no further migration needed.
      final reloaded = await IdentityStore(
        storage,
      ).loadOrCreate(defaultDisplayName: () => 'unused');
      expect((await reloaded.deviceId).hex, legacy.deviceIdHex);
    },
  );

  test(
    'a genuinely first launch (no legacy item at all) still generates a '
    'fresh identity rather than being derailed by the migration probe',
    () async {
      final storage = _AccessibilityAwareFakeSecureStorage();
      final store = IdentityStore(storage);

      final identity = await store.loadOrCreate(
        defaultDisplayName: () => 'Fresh',
      );

      expect(identity.displayName, 'Fresh');
      // Persisted under the current accessibility.
      expect(storage.entryOf(_identityKey)!.accessibility, _currentAccessibility);
      // No staging backup is left behind on the clean-install path.
      expect(storage.entryOf(_migrationKey), isNull);
    },
  );

  test(
    'migration preserves the additive onboarded flag (the blob is re-written '
    'verbatim), so an already-onboarded iOS user is not sent back through '
    'onboarding after upgrading',
    () async {
      final legacy = await makeLegacyBlob('Alice', onboarded: true);

      final storage = _AccessibilityAwareFakeSecureStorage()
        ..seedLegacy(_identityKey, legacy.blob);
      final store = IdentityStore(storage);

      await store.loadOrCreate(defaultDisplayName: () => 'unused');

      expect(await store.isOnboarded(), isTrue);
    },
  );

  test(
    'an interrupted migration (the re-add to identity.v1 fails AFTER the '
    'legacy item was deleted) does NOT lose the identity: the staging backup '
    'lets the next launch recover the SAME deviceId',
    () async {
      final legacy = await makeLegacyBlob('Alice');

      final storage = _AccessibilityAwareFakeSecureStorage()
        ..seedLegacy(_identityKey, legacy.blob)
        ..failNextIdentityWrites(1);

      // First launch: stages the blob, deletes the legacy item, then the
      // re-add to identity.v1 throws (simulated crash / transient failure).
      await expectLater(
        IdentityStore(storage).loadOrCreate(defaultDisplayName: () => 'unused'),
        throwsA(isA<StateError>()),
      );

      // The legacy primary item is gone, but the staging backup preserved the
      // identity across the failed re-add — nothing was lost.
      expect(storage.entryOf(_identityKey), isNull);
      expect(storage.entryOf(_migrationKey)!.value, legacy.blob);

      // Next launch resumes from the staging backup, recovering the SAME
      // identity under the current accessibility and cleaning up the backup.
      final recovered = await IdentityStore(
        storage,
      ).loadOrCreate(defaultDisplayName: () => 'unused');

      expect((await recovered.deviceId).hex, legacy.deviceIdHex);
      expect(
        storage.entryOf(_identityKey)!.accessibility,
        _currentAccessibility,
      );
      expect(storage.entryOf(_migrationKey), isNull);
    },
  );
}
