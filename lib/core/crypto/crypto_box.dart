import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../protocol/packet.dart';
import 'random_bytes.dart';

/// E2E DM encryption (spec §7): per-message ephemeral X25519 → ECDH with the
/// recipient's static X25519 key → HKDF-SHA256 → ChaCha20-Poly1305.
/// Box layout: ephPub(32) ‖ nonce(12) ‖ ciphertext ‖ mac(16).
class CryptoBox {
  static const int _ephLen = 32;
  static const int _nonceLen = 12;
  static const int _macLen = 16;
  static const int minBoxLength = _ephLen + _nonceLen + _macLen;

  final _x25519 = X25519();
  final _aead = Chacha20.poly1305Aead();
  final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  static final Uint8List _hkdfInfo =
      Uint8List.fromList('btchat-dm-v1'.codeUnits);

  /// AAD binding a DM box to its packet envelope (spec §7).
  static Uint8List aadFor(Packet p) {
    final out = BytesBuilder()
      ..add(p.messageId)
      ..add(p.senderId.bytes)
      ..add(p.recipientId.bytes)
      ..add(Uint8List(4)
        ..buffer.asByteData().setUint32(0, p.timestamp, Endian.little));
    return out.toBytes();
  }

  Future<SecretKey> _deriveKey(
      SimpleKeyPair local, SimplePublicKey remote) async {
    final shared =
        await _x25519.sharedSecretKey(keyPair: local, remotePublicKey: remote);
    return _hkdf.deriveKey(secretKey: shared, info: _hkdfInfo);
  }

  Future<Uint8List> encryptFor({
    required Uint8List recipientX25519PublicKey,
    required Uint8List plaintext,
    required Uint8List aad,
  }) async {
    final ephemeral = await _x25519.newKeyPair();
    final key = await _deriveKey(
      ephemeral,
      SimplePublicKey(recipientX25519PublicKey, type: KeyPairType.x25519),
    );
    final nonce = randomBytes(_nonceLen);
    final sb = await _aead.encrypt(plaintext,
        secretKey: key, nonce: nonce, aad: aad);
    final ephPub = (await ephemeral.extractPublicKey()).bytes;
    return (BytesBuilder()
          ..add(ephPub)
          ..add(nonce)
          ..add(sb.cipherText)
          ..add(sb.mac.bytes))
        .toBytes();
  }

  Future<Uint8List> decrypt({
    required SimpleKeyPair myX25519KeyPair,
    required Uint8List box,
    required Uint8List aad,
  }) async {
    if (box.length < minBoxLength) {
      throw ArgumentError.value(
          box.length, 'box', 'shorter than $minBoxLength bytes');
    }
    final ephPub = box.sublist(0, _ephLen);
    final nonce = box.sublist(_ephLen, _ephLen + _nonceLen);
    final cipherText = box.sublist(_ephLen + _nonceLen, box.length - _macLen);
    final mac = box.sublist(box.length - _macLen);
    final key = await _deriveKey(
      myX25519KeyPair,
      SimplePublicKey(ephPub, type: KeyPairType.x25519),
    );
    final clear = await _aead.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      secretKey: key,
      aad: aad,
    );
    return Uint8List.fromList(clear);
  }
}
