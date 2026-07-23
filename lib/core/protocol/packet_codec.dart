import 'dart:typed_data';

import '../identity/device_id.dart';
import 'packet.dart';

class PacketFormatException implements Exception {
  final String message;
  PacketFormatException(this.message);
  @override
  String toString() => 'PacketFormatException: $message';
}

/// Binary codec for the spec §6 layout (little-endian).
///
/// Header layout (offsets in bytes): version(1) type(1) ttl(1) flags(1)
/// messageId(8) senderId(DeviceId.length) recipientId(DeviceId.length)
/// timestamp(4, uint32 LE) payloadLength(2, uint16 LE). `messageId` is the
/// packet dedup key and stays a fixed 8 bytes (separate from — and NOT
/// widened alongside — `DeviceId`, per P6 hardening); `senderId`/
/// `recipientId` scale with `DeviceId.length` (128-bit as of P6).
class PacketCodec {
  static const int _messageIdOffset = 4;
  static const int _messageIdLength = 8;
  static const int _senderOffset = _messageIdOffset + _messageIdLength;
  static const int _recipientOffset = _senderOffset + DeviceId.length;
  static const int _timestampOffset = _recipientOffset + DeviceId.length;
  static const int _payloadLengthOffset = _timestampOffset + 4;
  static const int headerLength = _payloadLengthOffset + 2;
  static const int signatureLength = 64;
  static const int maxPayload = 65535;
  static const int version = 1;

  const PacketCodec();

  Uint8List encode(Packet p) {
    if (p.payload.length > maxPayload) {
      throw PacketFormatException(
          'payload too large: ${p.payload.length} > $maxPayload');
    }
    final out = Uint8List(headerLength + p.payload.length + signatureLength);
    final bd = ByteData.view(out.buffer);
    out[0] = p.version;
    out[1] = p.type.wire;
    out[2] = p.ttl;
    out[3] = p.flags;
    out.setRange(_messageIdOffset, _senderOffset, p.messageId);
    out.setRange(_senderOffset, _recipientOffset, p.senderId.bytes);
    out.setRange(_recipientOffset, _timestampOffset, p.recipientId.bytes);
    bd.setUint32(_timestampOffset, p.timestamp, Endian.little);
    bd.setUint16(_payloadLengthOffset, p.payload.length, Endian.little);
    out.setRange(headerLength, headerLength + p.payload.length, p.payload);
    out.setRange(headerLength + p.payload.length, out.length, p.signature);
    return out;
  }

  Packet decode(Uint8List bytes) {
    if (bytes.length < headerLength + signatureLength) {
      throw PacketFormatException('too short: ${bytes.length}');
    }
    if (bytes[0] != version) {
      throw PacketFormatException('unsupported version ${bytes[0]}');
    }
    final type = PacketType.fromWire(bytes[1]);
    if (type == null) {
      throw PacketFormatException('unknown type 0x${bytes[1].toRadixString(16)}');
    }
    final bd = ByteData.sublistView(bytes);
    final payloadLength = bd.getUint16(_payloadLengthOffset, Endian.little);
    if (bytes.length != headerLength + payloadLength + signatureLength) {
      throw PacketFormatException(
          'length mismatch: field says $payloadLength, have ${bytes.length}');
    }
    return Packet(
      version: bytes[0],
      type: type,
      ttl: bytes[2],
      flags: bytes[3],
      messageId:
          Uint8List.fromList(bytes.sublist(_messageIdOffset, _senderOffset)),
      senderId: DeviceId(
          Uint8List.fromList(bytes.sublist(_senderOffset, _recipientOffset))),
      recipientId: DeviceId(Uint8List.fromList(
          bytes.sublist(_recipientOffset, _timestampOffset))),
      timestamp: bd.getUint32(_timestampOffset, Endian.little),
      payload: Uint8List.fromList(
          bytes.sublist(headerLength, headerLength + payloadLength)),
      signature: Uint8List.fromList(
          bytes.sublist(headerLength + payloadLength)),
    );
  }

  /// Bytes covered by the signature: header+payload with TTL zeroed,
  /// signature excluded (spec §6 — relays may decrement TTL).
  Uint8List signingBytes(Packet p) {
    final encoded = encode(p);
    final view =
        Uint8List.fromList(encoded.sublist(0, headerLength + p.payload.length));
    view[2] = 0;
    return view;
  }
}
