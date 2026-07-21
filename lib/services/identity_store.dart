import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/identity/identity.dart';

/// Persists the device's [Identity] (Ed25519 + X25519 key pairs + display
/// name) across app launches using [FlutterSecureStorage] (Keystore on
/// Android, Keychain on iOS).
///
/// Key-persistence approach: `package:cryptography`'s Ed25519/X25519 key
/// pairs are generated from a random 32-byte seed (`newKeyPair()` internally
/// calls `newKeyPairFromSeed(seed)` with a fresh random seed), and
/// `SimpleKeyPair.extractPrivateKeyBytes()` returns exactly that seed for
/// both algorithms in this package. So we persist the two 32-byte seeds
/// (base64-encoded) plus the display name, and on reconstruction rebuild
/// each key pair via `Ed25519().newKeyPairFromSeed(seed)` /
/// `X25519().newKeyPairFromSeed(seed)`. This yields byte-identical public
/// keys (and therefore the same deviceId) as the original key pair.
class IdentityStore {
  static const _ed25519SeedKey = 'identity.ed25519Seed';
  static const _x25519SeedKey = 'identity.x25519Seed';
  static const _displayNameKey = 'identity.displayName';

  final FlutterSecureStorage _storage;

  IdentityStore(FlutterSecureStorage storage) : _storage = storage;

  /// True if an identity has already been persisted.
  Future<bool> get exists async {
    final seed = await _storage.read(key: _ed25519SeedKey);
    return seed != null;
  }

  /// Loads the persisted identity, or generates and persists a new one if
  /// none exists yet.
  Future<Identity> loadOrCreate({
    required String Function() defaultDisplayName,
  }) async {
    final ed25519SeedB64 = await _storage.read(key: _ed25519SeedKey);
    final x25519SeedB64 = await _storage.read(key: _x25519SeedKey);

    if (ed25519SeedB64 != null && x25519SeedB64 != null) {
      final displayName =
          await _storage.read(key: _displayNameKey) ?? defaultDisplayName();
      final ed25519KeyPair = await Ed25519()
          .newKeyPairFromSeed(base64Decode(ed25519SeedB64));
      final x25519KeyPair = await X25519()
          .newKeyPairFromSeed(base64Decode(x25519SeedB64));
      return Identity(
        ed25519KeyPair: ed25519KeyPair,
        x25519KeyPair: x25519KeyPair,
        displayName: displayName,
      );
    }

    final displayName = defaultDisplayName();
    final identity = await Identity.generate(displayName: displayName);

    final ed25519Seed = Uint8List.fromList(
      await identity.ed25519KeyPair.extractPrivateKeyBytes(),
    );
    final x25519Seed = Uint8List.fromList(
      await identity.x25519KeyPair.extractPrivateKeyBytes(),
    );

    await _storage.write(
      key: _ed25519SeedKey,
      value: base64Encode(ed25519Seed),
    );
    await _storage.write(
      key: _x25519SeedKey,
      value: base64Encode(x25519Seed),
    );
    await _storage.write(key: _displayNameKey, value: displayName);

    return identity;
  }

  /// Updates the persisted display name.
  Future<void> setDisplayName(String name) async {
    await _storage.write(key: _displayNameKey, value: name);
  }
}
