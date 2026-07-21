import 'dart:convert';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/crypto/crypto_box.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';

void main() {
  // ignore: unused_local_variable
  late Identity alice;
  late Identity bob;
  late Identity eve;
  final box = CryptoBox();
  final aad = Uint8List.fromList(List.generate(28, (i) => i));

  setUp(() async {
    alice = await Identity.generate(displayName: 'Alice');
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
    tampered[50] ^= 0xff;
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
}
