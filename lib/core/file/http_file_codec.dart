import 'dart:convert';
import 'dart:typed_data';

import '../protocol/packet_codec.dart';

/// Encode/decode the payloads carried inside the FILE_HTTP_* packets
/// (F6 hybrid Wi-Fi media transfer; see `PacketType.fileHttpOffer` etc. in
/// `packet.dart` for the wire packet types these payloads ride inside).
///
/// All multi-byte integers are little-endian. All decoders throw
/// `PacketFormatException` on malformed/short/inconsistent input.

void _checkFileId(Uint8List fileId) {
  if (fileId.length != 16) {
    throw ArgumentError('fileId must be 16 bytes, got ${fileId.length}');
  }
}

// ---------------------------------------------------------------------------
// FILE_HTTP_OFFER — fileId(16) ‖ port(u16 LE) ‖ plaintextSize(u64 LE) ‖
//   sha256(32) ‖ viewOnce(1) ‖ ipLen(u8) ‖ ip(utf8) ‖ nameLen(u16 LE) ‖
//   name(utf8) ‖ mimeLen(u16 LE) ‖ mime(utf8) ‖ token(rest)
// ---------------------------------------------------------------------------

class FileHttpOffer {
  final Uint8List fileId;
  final int port;
  final int plaintextSize;
  final Uint8List sha256;
  final bool viewOnce;
  final String ip;
  final String name;
  final String mime;
  final Uint8List token;

  FileHttpOffer({
    required Uint8List fileId,
    required this.port,
    required this.plaintextSize,
    required Uint8List sha256,
    this.viewOnce = false,
    required this.ip,
    required this.name,
    required this.mime,
    required Uint8List token,
  })  : fileId = Uint8List.fromList(fileId),
        sha256 = Uint8List.fromList(sha256),
        token = Uint8List.fromList(token) {
    _checkFileId(this.fileId);
    if (this.sha256.length != 32) {
      throw ArgumentError('sha256 must be 32 bytes, got ${this.sha256.length}');
    }
    if (port < 0 || port > 0xFFFF) {
      throw ArgumentError('port must fit in u16, got $port');
    }
    if (plaintextSize < 0) {
      throw ArgumentError('plaintextSize must be non-negative, got $plaintextSize');
    }
    if (ip.isEmpty) {
      throw ArgumentError('ip must not be empty');
    }
    if (token.isEmpty) {
      throw ArgumentError('token must not be empty');
    }
  }
}

/// Fixed prefix: fileId(16) + port(2) + plaintextSize(8) + sha256(32) +
/// viewOnce(1) + ipLen(1) = 60 bytes.
const int _offerFixedPrefixLength = 16 + 2 + 8 + 32 + 1 + 1;

Uint8List encodeHttpOffer(FileHttpOffer offer) {
  final ipBytes = utf8.encode(offer.ip);
  final nameBytes = utf8.encode(offer.name);
  final mimeBytes = utf8.encode(offer.mime);
  if (ipBytes.length > 0xFF) {
    throw ArgumentError('ip too long: ${ipBytes.length} bytes');
  }
  if (nameBytes.length > 0xFFFF) {
    throw ArgumentError('name too long: ${nameBytes.length} bytes');
  }
  if (mimeBytes.length > 0xFFFF) {
    throw ArgumentError('mime too long: ${mimeBytes.length} bytes');
  }
  final out = Uint8List(_offerFixedPrefixLength +
      ipBytes.length +
      2 +
      nameBytes.length +
      2 +
      mimeBytes.length +
      offer.token.length);
  final bd = ByteData.sublistView(out);
  var o = 0;
  out.setRange(o, o + 16, offer.fileId);
  o += 16;
  bd.setUint16(o, offer.port, Endian.little);
  o += 2;
  bd.setUint64(o, offer.plaintextSize, Endian.little);
  o += 8;
  out.setRange(o, o + 32, offer.sha256);
  o += 32;
  out[o] = offer.viewOnce ? 1 : 0;
  o += 1;
  out[o] = ipBytes.length;
  o += 1;
  out.setRange(o, o + ipBytes.length, ipBytes);
  o += ipBytes.length;
  bd.setUint16(o, nameBytes.length, Endian.little);
  o += 2;
  out.setRange(o, o + nameBytes.length, nameBytes);
  o += nameBytes.length;
  bd.setUint16(o, mimeBytes.length, Endian.little);
  o += 2;
  out.setRange(o, o + mimeBytes.length, mimeBytes);
  o += mimeBytes.length;
  out.setRange(o, o + offer.token.length, offer.token);
  return out;
}

FileHttpOffer decodeHttpOffer(Uint8List bytes) {
  if (bytes.length < _offerFixedPrefixLength) {
    throw PacketFormatException('file http offer too short: ${bytes.length}');
  }
  final bd = ByteData.sublistView(bytes);
  final fileId = Uint8List.fromList(bytes.sublist(0, 16));
  final port = bd.getUint16(16, Endian.little);
  final plaintextSize = bd.getUint64(18, Endian.little);
  final sha256 = Uint8List.fromList(bytes.sublist(26, 58));
  final viewOnce = bytes[58] != 0;
  final ipLen = bytes[59];
  final ipStart = _offerFixedPrefixLength;
  final ipEnd = ipStart + ipLen;
  if (bytes.length < ipEnd + 2) {
    throw PacketFormatException('file http offer truncated (ip/nameLen)');
  }
  final String ip;
  try {
    ip = utf8.decode(bytes.sublist(ipStart, ipEnd));
  } on FormatException {
    throw PacketFormatException('file http offer ip is not valid UTF-8');
  }
  final nameLen = bd.getUint16(ipEnd, Endian.little);
  final nameStart = ipEnd + 2;
  final nameEnd = nameStart + nameLen;
  if (bytes.length < nameEnd + 2) {
    throw PacketFormatException('file http offer truncated (name/mimeLen)');
  }
  final String name;
  try {
    name = utf8.decode(bytes.sublist(nameStart, nameEnd));
  } on FormatException {
    throw PacketFormatException('file http offer name is not valid UTF-8');
  }
  final mimeLen = bd.getUint16(nameEnd, Endian.little);
  final mimeStart = nameEnd + 2;
  final mimeEnd = mimeStart + mimeLen;
  if (bytes.length < mimeEnd) {
    throw PacketFormatException('file http offer truncated (mime/token)');
  }
  final String mime;
  try {
    mime = utf8.decode(bytes.sublist(mimeStart, mimeEnd));
  } on FormatException {
    throw PacketFormatException('file http offer mime is not valid UTF-8');
  }
  final token = Uint8List.fromList(bytes.sublist(mimeEnd));
  return FileHttpOffer(
    fileId: fileId,
    port: port,
    plaintextSize: plaintextSize,
    sha256: sha256,
    viewOnce: viewOnce,
    ip: ip,
    name: name,
    mime: mime,
    token: token,
  );
}

// ---------------------------------------------------------------------------
// FILE_HTTP_ACK — fileId(16)
// ---------------------------------------------------------------------------

class FileHttpAck {
  final Uint8List fileId;
  FileHttpAck(Uint8List fileId) : fileId = Uint8List.fromList(fileId) {
    _checkFileId(this.fileId);
  }
}

Uint8List encodeHttpAck(FileHttpAck ack) => Uint8List.fromList(ack.fileId);

FileHttpAck decodeHttpAck(Uint8List bytes) {
  if (bytes.length != 16) {
    throw PacketFormatException(
        'file http ack must be 16 bytes, got ${bytes.length}');
  }
  return FileHttpAck(bytes);
}

// ---------------------------------------------------------------------------
// FILE_HTTP_NACK — fileId(16) ‖ reason(1)
// ---------------------------------------------------------------------------

class FileHttpNack {
  final Uint8List fileId;
  final int reason;

  FileHttpNack({required Uint8List fileId, required this.reason})
      : fileId = Uint8List.fromList(fileId) {
    _checkFileId(this.fileId);
    if (reason < 0 || reason > 0xFF) {
      throw ArgumentError('reason must be a single byte (0-255)');
    }
  }
}

/// Well-known nack reasons.
abstract final class FileHttpNackReason {
  static const int fetchFailed = 0;
  static const int decryptFailed = 1;
  static const int integrityFailed = 2;
  static const int rejected = 3;
}

Uint8List encodeHttpNack(FileHttpNack nack) {
  final out = Uint8List(17);
  out.setRange(0, 16, nack.fileId);
  out[16] = nack.reason;
  return out;
}

FileHttpNack decodeHttpNack(Uint8List bytes) {
  if (bytes.length != 17) {
    throw PacketFormatException(
        'file http nack must be 17 bytes, got ${bytes.length}');
  }
  final fileId = Uint8List.fromList(bytes.sublist(0, 16));
  final reason = bytes[16];
  return FileHttpNack(fileId: fileId, reason: reason);
}
