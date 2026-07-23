import 'dart:convert';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/crypto/crypto_box.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';

void main() {
  late Identity bob;
  late Identity eve;
  final box = CryptoBox();
  final aad = Uint8List.fromList(List.generate(28, (i) => i));

  setUp(() async {
    bob = await Identity.generate(displayName: 'Bob');
    eve = await Identity.generate(displayName: 'Eve');
  });

  test('encrypt/decrypt round-trip', () async {
    final sealed = await box.encryptFor(
      recipientX25519PublicKey: await bob.x25519PublicBytes,
      plaintext: Uint8List.fromList(utf8.encode('hello bob')),
      aad: aad,
    );
    final opened = await box.decrypt(
      myX25519KeyPair: bob.x25519KeyPair,
      box: sealed,
      aad: aad,
    );
    expect(utf8.decode(opened), 'hello bob');
  });

  test('layout: ephPub(32) + nonce(12) + ct + mac(16)', () async {
    final sealed = await box.encryptFor(
      recipientX25519PublicKey: await bob.x25519PublicBytes,
      plaintext: Uint8List.fromList([1, 2, 3, 4, 5]),
      aad: aad,
    );
    expect(sealed.length, 32 + 12 + 5 + 16);
  });

  test('two encryptions of same plaintext differ (fresh eph key + nonce)',
      () async {
    final pt = Uint8List.fromList([7, 7, 7]);
    final a = await box.encryptFor(
        recipientX25519PublicKey: await bob.x25519PublicBytes,
        plaintext: pt,
        aad: aad);
    final b = await box.encryptFor(
        recipientX25519PublicKey: await bob.x25519PublicBytes,
        plaintext: pt,
        aad: aad);
    expect(a, isNot(equals(b)));
  });

  test('wrong recipient cannot decrypt', () async {
    final sealed = await box.encryptFor(
      recipientX25519PublicKey: await bob.x25519PublicBytes,
      plaintext: Uint8List.fromList([1]),
      aad: aad,
    );
    expect(
      () => box.decrypt(
          myX25519KeyPair: eve.x25519KeyPair, box: sealed, aad: aad),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test('tampered ciphertext and wrong AAD are rejected', () async {
    final sealed = await box.encryptFor(
      recipientX25519PublicKey: await bob.x25519PublicBytes,
      plaintext: Uint8List.fromList([1, 2, 3]),
      aad: aad,
    );
    final tampered = Uint8List.fromList(sealed);
    tampered[44] ^= 0xff;
    expect(
      () => box.decrypt(
          myX25519KeyPair: bob.x25519KeyPair, box: tampered, aad: aad),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
    final wrongAad = Uint8List.fromList(List.generate(28, (i) => i + 1));
    expect(
      () => box.decrypt(
          myX25519KeyPair: bob.x25519KeyPair, box: sealed, aad: wrongAad),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test('rejects boxes shorter than minimum', () async {
    expect(
      () => box.decrypt(
          myX25519KeyPair: bob.x25519KeyPair,
          box: Uint8List(59),
          aad: aad),
      throwsArgumentError,
    );
  });

  test(
      'aadFor builds messageId|senderId|recipientId|timestampLE, 44 bytes '
      '(P6: 128-bit DeviceId widens sender/recipient from 8 to 16 bytes '
      'each)', () {
    final packet = Packet(
      version: 1,
      type: PacketType.message,
      ttl: 7,
      flags: 0,
      messageId: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
      senderId: DeviceId.fromHex('aabbccddeeff00112233445566778899'),
      recipientId: DeviceId.fromHex('1100ffeeddccbbaa1122334455667788'),
      timestamp: 1750000000,
      payload: Uint8List(0),
      signature: Uint8List(64),
    );
    final aad = CryptoBox.aadFor(packet);
    expect(aad.length, 44);
    expect(aad.sublist(0, 8), [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(aad.sublist(8, 24),
        DeviceId.fromHex('aabbccddeeff00112233445566778899').bytes);
    expect(aad.sublist(24, 40),
        DeviceId.fromHex('1100ffeeddccbbaa1122334455667788').bytes);
    final expectedTs = Uint8List(4)
      ..buffer.asByteData().setUint32(0, 1750000000, Endian.little);
    expect(aad.sublist(40, 44), expectedTs);
  });
}
