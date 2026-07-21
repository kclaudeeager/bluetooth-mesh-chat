import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/crypto/signer.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';

void main() {
  test('sign/verify round-trip; 64-byte signature', () async {
    final id = await Identity.generate(displayName: 'A');
    final msg = Uint8List.fromList(List.generate(100, (i) => i));
    final sig = await const Signer().sign(msg, id.ed25519KeyPair);
    expect(sig.length, 64);
    expect(
      await const Signer().verify(msg,
          signature: sig, publicKey: await id.ed25519PublicBytes),
      isTrue,
    );
  });

  test('rejects tampered message and wrong key', () async {
    final a = await Identity.generate(displayName: 'A');
    final b = await Identity.generate(displayName: 'B');
    final msg = Uint8List.fromList([1, 2, 3]);
    final sig = await const Signer().sign(msg, a.ed25519KeyPair);

    final tampered = Uint8List.fromList([1, 2, 4]);
    expect(
      await const Signer().verify(tampered,
          signature: sig, publicKey: await a.ed25519PublicBytes),
      isFalse,
    );
    expect(
      await const Signer().verify(msg,
          signature: sig, publicKey: await b.ed25519PublicBytes),
      isFalse,
    );
  });
}
