import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/identity/identity.dart';

/// Thrown by [IdentityStore.loadOrCreate] when the persisted identity blob
/// is present but cannot be decoded into a valid [Identity] — bad JSON, a
/// missing field, invalid base64, or a seed that isn't exactly 32 bytes.
///
/// This is deliberately never swallowed into "no identity yet" handling.
/// `deviceId` is derived from the Ed25519 public key and is the mesh's
/// trust anchor: silently regenerating a fresh identity over a corrupt (but
/// possibly still-recoverable-by-a-human) blob would silently change every
/// contact's trust relationship with this device, with no way to notice.
/// Callers must surface this (e.g. to the user or logs — never logging the
/// seed bytes themselves) rather than let it fall through to
/// `Identity.generate`.
class IdentityCorruptedException implements Exception {
  final String message;

  IdentityCorruptedException(this.message);

  @override
  String toString() => 'IdentityCorruptedException: $message';
}

/// Persists the device's [Identity] (Ed25519 + X25519 key pairs + display
/// name) across app launches using [FlutterSecureStorage] (Keystore on
/// Android, Keychain on iOS).
///
/// Storage format: the entire identity — both 32-byte key-pair seeds
/// (base64-encoded) plus the display name — is serialized as a single JSON
/// object and persisted under one secure-storage key ([_identityKey]) with
/// a single `write` call. This is intentional: a single `write` is atomic
/// from the app's point of view (no partial state can be observed if the
/// process dies mid-write), whereas three separate keys written via three
/// separate `await write` calls could leave the store with e.g. an Ed25519
/// seed but no X25519 seed if the process were killed between writes. Since
/// `deviceId` is derived from the Ed25519 public key and is the trust
/// anchor for the whole mesh, that partial state must never be
/// misinterpreted as either "no identity" (which would silently regenerate
/// and change the deviceId) or "healthy identity" (which would misreport
/// `exists`) — see [IdentityCorruptedException].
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
  static const _identityKey = 'identity.v1';

  final FlutterSecureStorage _storage;

  IdentityStore(FlutterSecureStorage storage) : _storage = storage;

  /// True if an identity has already been persisted.
  ///
  /// This checks the single blob key, so it can never disagree with
  /// [loadOrCreate]'s own gate the way a multi-key scheme could (e.g.
  /// reporting `true` from a partially-written state that `loadOrCreate`
  /// would treat as absent).
  Future<bool> get exists async {
    return await _storage.read(key: _identityKey) != null;
  }

  /// Loads the persisted identity, or generates and persists a new one if
  /// none exists yet.
  ///
  /// Throws [IdentityCorruptedException] if a blob is present but cannot be
  /// decoded into a valid identity. It never silently regenerates in that
  /// case.
  Future<Identity> loadOrCreate({
    required String Function() defaultDisplayName,
  }) async {
    final blob = await _storage.read(key: _identityKey);

    if (blob != null) {
      return _decodeBlob(blob);
    }

    // Genuinely no blob key at all: first launch. Generate, persist as one
    // atomic write, and return.
    final displayName = defaultDisplayName();
    final identity = await Identity.generate(displayName: displayName);
    await _storage.write(
      key: _identityKey,
      value: await _encodeBlob(identity, displayName),
    );
    return identity;
  }

  /// Updates the persisted display name.
  ///
  /// An identity must already exist (call [loadOrCreate] first); this never
  /// creates a seedless blob.
  Future<void> setDisplayName(String name) async {
    final blob = await _storage.read(key: _identityKey);
    if (blob == null) {
      throw StateError(
        'IdentityStore.setDisplayName called before an identity exists; '
        'call loadOrCreate first.',
      );
    }

    final Map<String, dynamic> json;
    try {
      json = jsonDecode(blob) as Map<String, dynamic>;
    } catch (e) {
      throw IdentityCorruptedException(
        'Stored identity blob could not be parsed while updating the '
        'display name: $e',
      );
    }

    json['displayName'] = name;
    await _storage.write(key: _identityKey, value: jsonEncode(json));
  }

  /// Whether onboarding (display-name confirmation + the BLE permission
  /// walkthrough) has been completed on this device.
  ///
  /// Stored as an additive `onboarded` field inside the SAME single JSON
  /// blob as the identity (rather than a second storage key), preserving
  /// the class's one-key atomic-write design (see class doc) — there is
  /// still only ever one `write` call, so there is no way for the
  /// onboarded flag and the identity to disagree about whether an identity
  /// exists.
  ///
  /// This is deliberately a separate flag rather than inferring first-launch
  /// from the display name: [loadOrCreate] always assigns a *default*
  /// display name on first launch (see its `defaultDisplayName` parameter),
  /// so "has a name" can never distinguish a fresh install from a device
  /// that finished onboarding. Blobs written before this field existed (or
  /// a fresh blob just created by [loadOrCreate]) simply lack the key, and
  /// this returns `false` for them — exactly the "not yet onboarded" state
  /// first launch needs, with no migration step required.
  ///
  /// Returns `false` (rather than throwing) if no identity has been
  /// persisted yet at all, since "not onboarded" is the correct answer in
  /// that case too.
  Future<bool> isOnboarded() async {
    final blob = await _storage.read(key: _identityKey);
    if (blob == null) return false;
    try {
      final json = jsonDecode(blob) as Map<String, dynamic>;
      return json['onboarded'] == true;
    } catch (_) {
      // A corrupted blob is surfaced by loadOrCreate's AsyncError path, not
      // here; a caller that reaches isOnboarded at all already has a
      // healthy identity loaded, so this branch is just defensive.
      return false;
    }
  }

  /// Marks onboarding complete, so a later [isOnboarded] returns `true`.
  ///
  /// An identity must already exist (call [loadOrCreate] first); this never
  /// creates a seedless blob.
  Future<void> setOnboarded() async {
    final blob = await _storage.read(key: _identityKey);
    if (blob == null) {
      throw StateError(
        'IdentityStore.setOnboarded called before an identity exists; '
        'call loadOrCreate first.',
      );
    }

    final Map<String, dynamic> json;
    try {
      json = jsonDecode(blob) as Map<String, dynamic>;
    } catch (e) {
      throw IdentityCorruptedException(
        'Stored identity blob could not be parsed while marking onboarding '
        'complete: $e',
      );
    }

    json['onboarded'] = true;
    await _storage.write(key: _identityKey, value: jsonEncode(json));
  }

  /// Deletes the persisted identity blob entirely, so the next
  /// [loadOrCreate] call generates and persists a brand-new identity (a new
  /// Ed25519/X25519 key pair, hence a new `deviceId`).
  ///
  /// This is the identity-recovery escape hatch for a blob that
  /// [loadOrCreate] reports as [IdentityCorruptedException] and that
  /// cannot be decoded back into a usable identity. Callers MUST warn the
  /// user before invoking this: it permanently discards the old identity,
  /// which breaks trust with every existing contact (this device will look
  /// like a stranger to them, and they must re-verify it) — see
  /// [IdentityCorruptedException]'s doc for why that trade-off is
  /// unavoidable once a blob is truly unreadable.
  Future<void> reset() async {
    await _storage.delete(key: _identityKey);
  }

  Future<String> _encodeBlob(Identity identity, String displayName) async {
    final ed25519Seed = await identity.ed25519KeyPair.extractPrivateKeyBytes();
    final x25519Seed = await identity.x25519KeyPair.extractPrivateKeyBytes();
    return jsonEncode({
      'ed25519Seed': base64Encode(ed25519Seed),
      'x25519Seed': base64Encode(x25519Seed),
      'displayName': displayName,
    });
  }

  Future<Identity> _decodeBlob(String blob) async {
    try {
      final json = jsonDecode(blob) as Map<String, dynamic>;
      final ed25519Seed = _decodeSeed(json['ed25519Seed'] as String);
      final x25519Seed = _decodeSeed(json['x25519Seed'] as String);
      final displayName = json['displayName'] as String;

      final ed25519KeyPair = await Ed25519().newKeyPairFromSeed(ed25519Seed);
      final x25519KeyPair = await X25519().newKeyPairFromSeed(x25519Seed);

      return Identity(
        ed25519KeyPair: ed25519KeyPair,
        x25519KeyPair: x25519KeyPair,
        displayName: displayName,
      );
    } catch (e) {
      // Never silently regenerate here: falling through to
      // `Identity.generate` would mint a new deviceId and silently break
      // trust with every existing contact.
      throw IdentityCorruptedException(
        'Stored identity blob is present but corrupted and could not be '
        'decoded (bad JSON, missing field, invalid base64, or wrong seed '
        'length): $e',
      );
    }
  }

  Uint8List _decodeSeed(String base64Seed) {
    final bytes = base64Decode(base64Seed);
    if (bytes.length != 32) {
      throw FormatException(
        'expected a 32-byte seed, got ${bytes.length} bytes',
      );
    }
    return bytes;
  }
}
