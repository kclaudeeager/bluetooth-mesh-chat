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
  /// trust channel this app has, so a brand-new contact scanned this way
  /// is EXPECTED to end up added and verified -- but not silently: nothing
  /// is written to the contact store yet. [VerificationResult.payload]
  /// carries everything needed to complete the add, and the UI must ask
  /// the user to confirm the scanned display name + fingerprint before
  /// calling [confirmAddVerified] to actually write it (a scanned QR can
  /// claim any display name, so a human eyeballing it first is the actual
  /// security control here, not the scan itself).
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

  /// The decoded payload, present ONLY for [VerificationOutcome.unknownContact]
  /// -- everything [confirmAddVerified] needs to commit the add+verify once
  /// the user has confirmed it. `null` for every other outcome (there is
  /// nothing left to write: [VerificationOutcome.verified] already wrote the
  /// verified flag for an existing contact, and [VerificationOutcome.keyMismatch]
  /// / [VerificationOutcome.malformed] must not write anything at all).
  final AnnouncePayload? payload;

  const VerificationResult(
    this.outcome, {
    this.contactId,
    this.displayName,
    this.payload,
  });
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
/// write (not part of the [ContactStore] interface) for an already-known
/// contact. In production both parameters are the same underlying store;
/// tests may pass different instances to isolate the read path from the
/// write path.
///
/// Importantly, this function NEVER writes a brand-new contact to the store
/// itself -- see [VerificationOutcome.unknownContact] and
/// [confirmAddVerified]. Anyone can generate a QR claiming any display name,
/// so silently trusting an unknown scan would let an attacker's chosen name
/// become a "Verified" contact with no human in the loop; the write is
/// deliberately left to an explicit, user-confirmed follow-up call.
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
    // Deliberately no write here -- see [VerificationOutcome.unknownContact]
    // and [confirmAddVerified]. The UI must show the user this exact
    // display name + fingerprint and get an explicit "Add & verify" before
    // anything is committed.
    return VerificationResult(
      VerificationOutcome.unknownContact,
      contactId: scannedId,
      displayName: payload.displayName,
      payload: payload,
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

/// Commits the write that [verifyScannedCode]'s [VerificationOutcome.unknownContact]
/// deliberately withheld: adds [payload] as a new contact (from its embedded
/// keys + display name) and immediately marks it verified.
///
/// Call this ONLY after the user has been shown the scanned display name +
/// fingerprint and explicitly confirmed adding it (e.g. tapped "Add &
/// verify" in the "Scan to verify" screen) -- never automatically off the
/// back of a scan alone, since a QR code can claim any display name it
/// likes.
Future<void> confirmAddVerified(
  AnnouncePayload payload, {
  required DriftContactStore writable,
}) async {
  final id = await deviceIdForPublicKey(payload.ed25519PublicKey);
  writable.upsertFromAnnounce(id, payload);
  await writable.setVerified(id, true);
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
