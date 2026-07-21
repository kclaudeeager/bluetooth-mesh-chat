import 'dart:convert';
import 'dart:typed_data';

import '../core/identity/device_id.dart';
import '../core/identity/identity.dart';
import '../core/mesh/contact_store.dart';
import '../core/protocol/announce_payload.dart';
import '../core/protocol/packet_codec.dart' show PacketFormatException;
import '../data/drift_contact_store.dart';

/// The outcome of [verifyScannedCode] -- what the "Scan to verify" UI shows.
enum VerificationOutcome {
  /// The scanned code is self-consistent (its fingerprint really is
  /// `hash(edPub)`) AND its Ed25519 key matches what's already on file for
  /// that contact. The contact has been marked verified.
  verified,

  /// The scanned code is self-consistent, but its Ed25519 key does NOT match
  /// the key already on file for that contact (spec §5: a key mismatch is a
  /// warning sign, e.g. impersonation or a device the contact didn't
  /// actually re-pair from) -- the contact is deliberately NOT marked
  /// verified.
  keyMismatch,

  /// The scanned code is self-consistent, but no contact with this
  /// fingerprint was known yet. An in-person QR exchange is the highest
  /// trust channel this app has -- there is no prior key to compare
  /// against, and the scan itself IS the verification event -- so the
  /// contact is added (from the payload embedded in the code) and marked
  /// verified immediately.
  unknownContact,

  /// The code could not be read at all: invalid base64, an
  /// [AnnouncePayload] that fails to decode, or one whose embedded keys
  /// don't self-verify against their own derived fingerprint.
  malformed,
}

/// Result of a single [verifyScannedCode] call.
class VerificationResult {
  final VerificationOutcome outcome;

  /// The scanned contact's id, when the code could be read at all (`null`
  /// only for [VerificationOutcome.malformed]).
  final DeviceId? contactId;

  /// The scanned contact's display name, when the code could be read at all.
  final String? displayName;

  const VerificationResult(this.outcome, {this.contactId, this.displayName});
}

/// Parses+verifies a scanned QR code's raw string value against known
/// contacts, and applies the result (spec §5's QR verification flow).
///
/// [base64Code] is the raw value read off the camera (or, in tests, a
/// crafted fake string) -- expected to be `base64(AnnouncePayload.encode())`
/// (see [myCodeFor], which produces exactly that for "my code").
///
/// [contacts] is used for reads (`byId`) against the [ContactStore]
/// interface, so this function works against any implementation (including
/// [InMemoryContactStore] in tests). [writable] is the concrete
/// [DriftContactStore] needed for the additive [DriftContactStore.setVerified]
/// write (not part of the [ContactStore] interface) and, for a brand-new
/// contact, [ContactStore.upsertFromAnnounce]. In production both parameters
/// are the same underlying store; tests may pass different instances to
/// isolate the read path from the write path.
///
/// This is a pure, camera-free function -- exactly what's unit-tested here,
/// and what the UI's "Scan to verify" screen calls with the string a real
/// `MobileScanner` detected.
Future<VerificationResult> verifyScannedCode(
  String base64Code, {
  required ContactStore contacts,
  required DriftContactStore writable,
}) async {
  final Uint8List raw;
  try {
    raw = base64Decode(base64Code.trim());
  } on FormatException {
    return const VerificationResult(VerificationOutcome.malformed);
  }

  final AnnouncePayload payload;
  try {
    payload = AnnouncePayload.decode(raw);
  } on PacketFormatException {
    return const VerificationResult(VerificationOutcome.malformed);
  } on ArgumentError {
    return const VerificationResult(VerificationOutcome.malformed);
  }

  final scannedId = await deviceIdForPublicKey(payload.ed25519PublicKey);
  final selfConsistent = await payload.matchesSender(scannedId);
  if (!selfConsistent) {
    return const VerificationResult(VerificationOutcome.malformed);
  }

  final existing = contacts.byId(scannedId);
  if (existing == null) {
    writable.upsertFromAnnounce(scannedId, payload);
    await writable.setVerified(scannedId, true);
    return VerificationResult(
      VerificationOutcome.unknownContact,
      contactId: scannedId,
      displayName: payload.displayName,
    );
  }

  final keyMatches =
      _publicKeyEquals(existing.ed25519PublicKey, payload.ed25519PublicKey);
  if (!keyMatches) {
    return VerificationResult(
      VerificationOutcome.keyMismatch,
      contactId: scannedId,
      displayName: existing.displayName,
    );
  }

  await writable.setVerified(scannedId, true);
  return VerificationResult(
    VerificationOutcome.verified,
    contactId: scannedId,
    displayName: existing.displayName,
  );
}

bool _publicKeyEquals(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// This device's own QR payload + fingerprint, ready to render (see
/// `lib/ui/contacts/contact_detail_screen.dart`'s "Show my code" action).
class MyCode {
  /// `base64(AnnouncePayload.encode())` -- what gets encoded into the QR
  /// image, and exactly what [verifyScannedCode] expects to parse back.
  final String base64Payload;

  /// This device's fingerprint (hex), for the human-readable text shown
  /// alongside the QR image.
  final String fingerprintHex;

  const MyCode({required this.base64Payload, required this.fingerprintHex});
}

/// Builds [MyCode] for [identity] -- pure and testable (no UI, no camera).
Future<MyCode> myCodeFor(Identity identity) async {
  final payload = AnnouncePayload(
    ed25519PublicKey: await identity.ed25519PublicBytes,
    x25519PublicKey: await identity.x25519PublicBytes,
    displayName: identity.displayName,
  );
  final id = await identity.deviceId;
  return MyCode(
    base64Payload: base64Encode(payload.encode()),
    fingerprintHex: id.hex,
  );
}
