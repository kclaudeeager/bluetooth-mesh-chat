import 'dart:convert';
import 'dart:typed_data';

import '../identity/device_id.dart';
import '../identity/identity.dart';
import 'packet_codec.dart';

/// ANNOUNCE payload (spec §5/§8): edPub(32) ‖ xPub(32) ‖ utf8(displayName).
/// Self-verifying: the packet's senderId must be the fingerprint of edPub.
class AnnouncePayload {
  final Uint8List ed25519PublicKey;
  final Uint8List x25519PublicKey;
  final String displayName;

  AnnouncePayload({
    required this.ed25519PublicKey,
    required this.x25519PublicKey,
    required this.displayName,
  }) {
    if (ed25519PublicKey.length != 32 || x25519PublicKey.length != 32) {
      throw ArgumentError('public keys must be 32 bytes');
    }
  }

  Uint8List encode() => (BytesBuilder()
        ..add(ed25519PublicKey)
        ..add(x25519PublicKey)
        ..add(utf8.encode(displayName)))
      .toBytes();

  static AnnouncePayload decode(Uint8List bytes) {
    if (bytes.length < 64) {
      throw PacketFormatException('announce too short: ${bytes.length}');
    }
    final String name;
    try {
      name = utf8.decode(bytes.sublist(64));
    } on FormatException {
      throw PacketFormatException('announce name is not valid UTF-8');
    }
    return AnnouncePayload(
      ed25519PublicKey: Uint8List.fromList(bytes.sublist(0, 32)),
      x25519PublicKey: Uint8List.fromList(bytes.sublist(32, 64)),
      displayName: name,
    );
  }

  Future<bool> matchesSender(DeviceId senderId) async =>
      await deviceIdForPublicKey(ed25519PublicKey) == senderId;
}
