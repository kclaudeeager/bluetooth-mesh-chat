import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Detached Ed25519 signatures (spec §6: 64-byte trailer on every packet).
class Signer {
  const Signer();

  Future<Uint8List> sign(Uint8List bytes, SimpleKeyPair keyPair) async {
    final sig = await Ed25519().sign(bytes, keyPair: keyPair);
    return Uint8List.fromList(sig.bytes);
  }

  Future<bool> verify(
    Uint8List bytes, {
    required Uint8List signature,
    required Uint8List publicKey,
  }) {
    return Ed25519().verify(
      bytes,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );
  }
}
