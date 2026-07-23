import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';

void main() {
  test('encode/decode round-trip', () async {
    final id = await Identity.generate(displayName: 'Alice ✨');
    final payload = AnnouncePayload(
      ed25519PublicKey: await id.ed25519PublicBytes,
      x25519PublicKey: await id.x25519PublicBytes,
      displayName: 'Alice ✨',
    );
    final decoded = AnnouncePayload.decode(payload.encode());
    expect(decoded.ed25519PublicKey, payload.ed25519PublicKey);
    expect(decoded.x25519PublicKey, payload.x25519PublicKey);
    expect(decoded.displayName, 'Alice ✨');
  });

  test('rejects short payloads', () {
    expect(() => AnnouncePayload.decode(Uint8List(63)),
        throwsA(isA<PacketFormatException>()));
  });

  test('matchesSender: true for own id, false for someone else', () async {
    final alice = await Identity.generate(displayName: 'Alice');
    final payload = AnnouncePayload(
      ed25519PublicKey: await alice.ed25519PublicBytes,
      x25519PublicKey: await alice.x25519PublicBytes,
      displayName: 'Alice',
    );
    expect(await payload.matchesSender(await alice.deviceId), isTrue);
    expect(
        await payload
            .matchesSender(DeviceId.fromHex('0102030405060708090a0b0c0d0e0f10')),
        isFalse);
  });

  test('decode rejects invalid UTF-8 in the display name', () {
    final bytes = Uint8List(66); // 64 header bytes + 2 name bytes
    bytes[64] = 0xC3; // starts a 2-byte UTF-8 sequence
    bytes[65] = 0x28; // invalid continuation byte -> not valid UTF-8
    expect(() => AnnouncePayload.decode(bytes),
        throwsA(isA<PacketFormatException>()));
  });

  test('constructor rejects non-32-byte keys', () {
    expect(
      () => AnnouncePayload(
        ed25519PublicKey: Uint8List(31),
        x25519PublicKey: Uint8List(32),
        displayName: 'A',
      ),
      throwsArgumentError,
    );
    expect(
      () => AnnouncePayload(
        ed25519PublicKey: Uint8List(32),
        x25519PublicKey: Uint8List(33),
        displayName: 'A',
      ),
      throwsArgumentError,
    );
  });
}
