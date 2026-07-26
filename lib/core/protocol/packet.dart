import 'dart:typed_data';

import '../identity/device_id.dart';

/// Wire packet types (spec §6).
enum PacketType {
  announce(0x01),
  message(0x02),
  broadcast(0x03),
  delivered(0x04),

  /// Ephemeral typing/recording indicator (F4): 1-byte payload
  /// (0 stopped, 1 typing, 2 recording), always ttl=1 + flags=0, sent only
  /// on the recipient's own direct link (MeshRouter.sendDirectEphemeral) —
  /// never relayed, never stored, never persisted. Old-version peers drop
  /// unknown types at decode (PacketCodec), so mixed meshes are safe.
  status(0x05),
  fileOffer(0x10),
  fileAccept(0x11),
  fileChunk(0x12),
  fileAck(0x13),
  fileComplete(0x14),
  fileCancel(0x15),
  fileHttpOffer(0x16),
  fileHttpAck(0x17),
  fileHttpNack(0x18),
  fragment(0x20);

  const PacketType(this.wire);
  final int wire;

  static PacketType? fromWire(int value) {
    for (final t in PacketType.values) {
      if (t.wire == value) return t;
    }
    return null;
  }
}

/// Packet flag bits (spec §6).
class PacketFlags {
  static const int encrypted = 0x01;
  static const int fragment = 0x02;
  static const int storedForward = 0x04;
}

/// Immutable wire packet (spec §6 layout).
class Packet {
  final int version;
  final PacketType type;
  final int ttl;
  final int flags;
  final Uint8List messageId; // 8 bytes, random, dedup key
  final DeviceId senderId;
  final DeviceId recipientId;
  final int timestamp; // unix seconds
  final Uint8List payload;
  final Uint8List signature; // 64 bytes

  Packet({
    required this.version,
    required this.type,
    required this.ttl,
    required this.flags,
    required Uint8List messageId,
    required this.senderId,
    required this.recipientId,
    required this.timestamp,
    required Uint8List payload,
    required Uint8List signature,
  })  : messageId = Uint8List.fromList(messageId),
        payload = Uint8List.fromList(payload),
        signature = Uint8List.fromList(signature) {
    if (this.messageId.length != 8) {
      throw ArgumentError('messageId must be 8 bytes');
    }
    if (this.signature.length != 64) {
      throw ArgumentError('signature must be 64 bytes');
    }
  }

  bool get isBroadcast => recipientId.isBroadcast;

  Packet copyWith({int? ttl, Uint8List? signature}) => Packet(
        version: version,
        type: type,
        ttl: ttl ?? this.ttl,
        flags: flags,
        messageId: messageId,
        senderId: senderId,
        recipientId: recipientId,
        timestamp: timestamp,
        payload: payload,
        signature: signature ?? this.signature,
      );
}
