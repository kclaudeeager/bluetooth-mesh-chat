import 'dart:typed_data';

import '../crypto/random_bytes.dart';
import '../crypto/signer.dart';
import '../identity/device_id.dart';
import '../identity/identity.dart';
import 'packet.dart';
import 'packet_codec.dart';

/// Builds signed outbound packets and verifies inbound ones (spec §6).
class PacketBuilder {
  final Identity identity;
  final int maxTtl;
  final int Function() _clock;

  static const _codec = PacketCodec();
  static const _signer = Signer();

  PacketBuilder(this.identity, {this.maxTtl = 7, int Function()? clock})
      : _clock = clock ??
            (() => DateTime.now().millisecondsSinceEpoch ~/ 1000);

  Future<Packet> build({
    required PacketType type,
    required DeviceId recipient,
    required Uint8List payload,
    int flags = 0,
  }) async {
    final unsigned = Packet(
      version: PacketCodec.version,
      type: type,
      ttl: maxTtl,
      flags: flags,
      messageId: randomBytes(8),
      senderId: await identity.deviceId,
      recipientId: recipient,
      timestamp: _clock(),
      payload: payload,
      signature: Uint8List(PacketCodec.signatureLength),
    );
    final signature = await _signer.sign(
        _codec.signingBytes(unsigned), identity.ed25519KeyPair);
    return unsigned.copyWith(signature: signature);
  }

  Future<bool> verifyPacket(
      Packet p, Uint8List senderEd25519PublicKey) {
    return _signer.verify(
      _codec.signingBytes(p),
      signature: p.signature,
      publicKey: senderEd25519PublicKey,
    );
  }
}
