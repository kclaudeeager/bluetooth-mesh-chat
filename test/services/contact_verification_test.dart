import 'dart:convert';
import 'dart:typed_data';

import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/drift_contact_store.dart';
import 'package:bluetooth_chat/services/contact_verification.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

Future<AnnouncePayload> _payloadFor(Identity id) async => AnnouncePayload(
      ed25519PublicKey: await id.ed25519PublicBytes,
      x25519PublicKey: await id.x25519PublicBytes,
      displayName: id.displayName,
    );

void main() {
  late AppDatabase db;
  late DriftContactStore store;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    store = DriftContactStore(db);
    await store.init();
  });

  tearDown(() async {
    await db.close();
  });

  group('malformed', () {
    test('invalid base64 is malformed', () async {
      final result = await verifyScannedCode(
        'not-valid-base64-!!!',
        contacts: store,
        writable: store,
      );
      expect(result.outcome, VerificationOutcome.malformed);
      expect(result.contactId, isNull);
      expect(result.displayName, isNull);
    });

    test('valid base64 but too short to be an AnnouncePayload is malformed',
        () async {
      final code = base64Encode(Uint8List(10));
      final result = await verifyScannedCode(
        code,
        contacts: store,
        writable: store,
      );
      expect(result.outcome, VerificationOutcome.malformed);
    });

    test('valid base64, right length, but invalid UTF-8 name is malformed',
        () async {
      final bytes = Uint8List(66)
        ..fillRange(0, 64, 1)
        ..[64] = 0xC0 // invalid UTF-8 lead byte
        ..[65] = 0x01;
      final code = base64Encode(bytes);
      final result = await verifyScannedCode(
        code,
        contacts: store,
        writable: store,
      );
      expect(result.outcome, VerificationOutcome.malformed);
    });

    test('does not touch the contact store on a malformed code', () async {
      await verifyScannedCode(
        'nope',
        contacts: store,
        writable: store,
      );
      expect(store.all, isEmpty);
    });
  });

  group('unknownContact', () {
    test(
        'a brand-new self-consistent code is classified unknownContact but '
        'NOT added or verified -- that write is withheld pending user '
        'confirmation', () async {
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;
      final payload = await _payloadFor(alice);
      final code = base64Encode(payload.encode());

      final result = await verifyScannedCode(
        code,
        contacts: store,
        writable: store,
      );

      expect(result.outcome, VerificationOutcome.unknownContact);
      expect(result.contactId, aliceId);
      expect(result.displayName, 'Alice');
      // Carries the decoded payload so the UI can complete the add once the
      // user confirms it.
      expect(result.payload, isNotNull);
      expect(result.payload!.ed25519PublicKey, payload.ed25519PublicKey);

      // NOT added to the store...
      expect(store.byId(aliceId), isNull);

      // ... and NOT marked verified -- there is no contact to even carry a
      // verification flag yet. A scanned QR could claim any display name;
      // silently trusting it here would let an attacker's chosen name
      // become "Verified" with no human confirmation at all.
      final verification = await store.watchVerification(aliceId).first;
      expect(verification, isNull);
    });

    test(
        'confirmAddVerified commits the withheld write: the contact now '
        'exists and is verified', () async {
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;
      final payload = await _payloadFor(alice);
      final code = base64Encode(payload.encode());

      final result = await verifyScannedCode(
        code,
        contacts: store,
        writable: store,
      );
      expect(result.outcome, VerificationOutcome.unknownContact);
      expect(store.byId(aliceId), isNull);

      await confirmAddVerified(result.payload!, writable: store);

      final added = store.byId(aliceId);
      expect(added, isNotNull);
      expect(added!.displayName, 'Alice');
      expect(added.ed25519PublicKey, await alice.ed25519PublicBytes);

      final verification = await store.watchVerification(aliceId).first;
      expect(verification!.verified, isTrue);
    });
  });

  group('verified', () {
    test('a known contact whose stored key matches the scanned code',
        () async {
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;
      store.upsertFromAnnounce(aliceId, await _payloadFor(alice));
      await store.flush();

      final verificationBefore = await store.watchVerification(aliceId).first;
      expect(verificationBefore!.verified, isFalse);

      final code = base64Encode((await _payloadFor(alice)).encode());
      final result = await verifyScannedCode(
        code,
        contacts: store,
        writable: store,
      );

      expect(result.outcome, VerificationOutcome.verified);
      expect(result.contactId, aliceId);
      expect(result.displayName, 'Alice');

      final verificationAfter = await store.watchVerification(aliceId).first;
      expect(verificationAfter!.verified, isTrue);
    });
  });

  group('keyMismatch', () {
    test(
        "a known contact whose CACHED key no longer matches the scanned "
        "code's own (self-consistent) key is a mismatch, not a verify",
        () async {
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;
      // Establish Alice's real, self-consistent key in the store.
      store.upsertFromAnnounce(aliceId, await _payloadFor(alice));
      await store.flush();

      // Simulate the cached key for Alice's fingerprint having changed
      // (e.g. a compromised/rotated key overwriting the cache) --
      // DriftContactStore's own key-change detection covers this
      // transition (see drift_contact_store_test.dart); here we only care
      // that verifyScannedCode reacts correctly to the resulting mismatch.
      final mallory = await Identity.generate(displayName: 'Alice');
      final rekeyed = AnnouncePayload(
        ed25519PublicKey: await mallory.ed25519PublicBytes,
        x25519PublicKey: await alice.x25519PublicBytes,
        displayName: 'Alice',
      );
      store.upsertFromAnnounce(aliceId, rekeyed);
      await store.flush();

      // Now scan a fresh, self-consistent code carrying Alice's ORIGINAL
      // key -- it no longer matches what's cached under her fingerprint.
      final code = base64Encode((await _payloadFor(alice)).encode());
      final result = await verifyScannedCode(
        code,
        contacts: store,
        writable: store,
      );

      expect(result.outcome, VerificationOutcome.keyMismatch);
      expect(result.contactId, aliceId);

      // Must NOT be marked verified.
      final verification = await store.watchVerification(aliceId).first;
      expect(verification!.verified, isFalse);
    });
  });

  group('myCodeFor + verifyScannedCode round-trip', () {
    test('my own code parses back into my own fingerprint', () async {
      final me = await Identity.generate(displayName: 'Me');
      final myId = await me.deviceId;
      final code = await myCodeFor(me);

      expect(code.fingerprintHex, myId.hex);

      final result = await verifyScannedCode(
        code.base64Payload,
        contacts: store,
        writable: store,
      );
      // Nobody has announced "Me" to this store yet -- so scanning my own
      // freshly-generated code is, from the store's point of view, a new
      // contact.
      expect(result.outcome, VerificationOutcome.unknownContact);
      expect(result.contactId, myId);
    });
  });
}
