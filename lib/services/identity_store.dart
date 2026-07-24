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

  /// Transient backup key used only during the iOS-accessibility migration in
  /// [loadOrCreate], written under the *current* options. It exists purely so
  /// the identity is durably present under *some* key across the non-atomic
  /// delete-then-re-add of [_identityKey] (which cannot be a single atomic
  /// write — see [loadOrCreate]). It is created and then deleted within one
  /// migration, so steady state still has exactly the one [_identityKey].
  static const _migrationKey = 'identity.v1.migrating';

  /// The iOS Keychain accessibility every build BEFORE the secure-storage
  /// hardening (P6-T2) persisted [_identityKey] under — the plugin's former
  /// default, [KeychainAccessibility.unlocked]. Used only by
  /// [loadOrCreate]'s one-time migration probe; see there for why.
  static const _legacyIOptions = IOSOptions(
    accessibility: KeychainAccessibility.unlocked,
  );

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

    // Migration for iOS devices upgrading across the secure-storage
    // hardening (P6-T2). That change moved this item's Keychain
    // accessibility from the plugin default (`unlocked`) to
    // `first_unlock_this_device`. On iOS, `kSecAttrAccessible` is part of
    // the Keychain *query*, so the read above — issued under the current
    // accessibility — cannot see an item an older build stored under the
    // legacy one, and it wrongly looks like a first launch. Worse, a plain
    // first-launch `write` below would then `SecItemAdd` a fresh identity
    // that collides with the still-present legacy item on its primary key
    // (account+service, which excludes accessibility), raising
    // `errSecDuplicateItem` (-25299) — the "specified item already exists in
    // the keychain" crash.
    //
    // So before treating this as a first launch, migrate any legacy item to
    // the current options — preserving the existing identity (and therefore
    // the deviceId, the mesh's trust anchor) instead of silently minting a
    // new one. On Android (and on a clean iOS install) `iOptions` is
    // irrelevant / no legacy item exists, so both probes below return null
    // and control falls through to first launch (two extra reads on the
    // once-per-install first-launch path — negligible, and simpler than
    // platform-gating).
    //
    // Re-adding under the current accessibility is unavoidably a
    // delete-then-add (a straight add collides with -25299; the plugin's
    // `write` only updates the value, never the accessibility). That pair is
    // NOT atomic, so — to keep the class's "an identity is never lost to a
    // half-finished write" invariant — [_finalizeMigration] first stages the
    // blob under [_migrationKey], so the identity is always durably present
    // under some key. A crash mid-migration is resumed here, before the
    // legacy probe, because the crash may already have removed the legacy
    // item.
    final staged = await _storage.read(key: _migrationKey);
    if (staged != null) {
      return _finalizeMigration(staged);
    }

    final legacyBlob = await _storage.read(
      key: _identityKey,
      iOptions: _legacyIOptions,
    );
    if (legacyBlob != null) {
      // Validate before any destructive step: a corrupt legacy blob must
      // surface as IdentityCorruptedException (never silently regenerated)
      // and be left in place for recovery — so we neither stage nor delete
      // it in that case.
      await _decodeBlob(legacyBlob);
      // Durable backup under a distinct key (a fresh add — no collision),
      // written before the legacy item is touched.
      await _storage.write(key: _migrationKey, value: legacyBlob);
      return _finalizeMigration(legacyBlob);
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

  /// Completes an iOS-accessibility migration whose backup ([_migrationKey])
  /// already holds [blob]: re-persists it under the current options and drops
  /// the backup. Idempotent and crash-safe — if interrupted at any point,
  /// [loadOrCreate]'s staged-resume branch re-enters here on the next launch,
  /// because the backup survives until the primary item is durably rewritten.
  Future<Identity> _finalizeMigration(String blob) async {
    // Decode before the destructive delete so a corrupt backup surfaces as
    // IdentityCorruptedException rather than being lost.
    final identity = await _decodeBlob(blob);
    // `delete` clears the accessibility constraint from its query, so this
    // removes the legacy item whatever accessibility it was stored under. The
    // subsequent add then succeeds with no colliding item present. The backup
    // under [_migrationKey] covers the gap between these two calls.
    await _storage.delete(key: _identityKey, iOptions: _legacyIOptions);
    await _storage.write(key: _identityKey, value: blob);
    // Primary item is now durable under the current options; drop the backup.
    await _storage.delete(key: _migrationKey);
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
    // Also clear any migration backup: a leftover [_migrationKey] (from an
    // interrupted migration) would otherwise let the next loadOrCreate resume
    // it and resurrect the very identity this reset is meant to discard.
    await _storage.delete(key: _migrationKey);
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
