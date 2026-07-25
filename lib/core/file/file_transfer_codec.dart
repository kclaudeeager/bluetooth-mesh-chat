import 'dart:convert';
import 'dart:typed_data';

import '../crypto/random_bytes.dart';
import '../protocol/packet_codec.dart';

/// Encode/decode the payloads carried inside the FILE_* packets
/// (spec §6 file-transfer semantics; see `PacketType.fileOffer` etc. in
/// `packet.dart` for the wire packet types these payloads ride inside).
///
/// All multi-byte integers are little-endian. All decoders throw
/// `PacketFormatException` on malformed/short/inconsistent input.

/// 16 cryptographically random bytes to identify a transfer.
Uint8List newFileId() => randomBytes(16);

void _checkFileId(Uint8List fileId) {
  if (fileId.length != 16) {
    throw ArgumentError('fileId must be 16 bytes, got ${fileId.length}');
  }
}

// ---------------------------------------------------------------------------
// FILE_OFFER — fileId(16) ‖ size(8 LE) ‖ sha256(32) ‖ nameLen(2 LE) ‖
//              utf8(name) ‖ mimeLen(2 LE) ‖ utf8(mime) ‖ [flags(1)]
//
// The trailing flags byte is OPTIONAL (mirrors FILE_CANCEL's optional
// reason byte): the encoder emits it only when the computed flags value is
// non-zero, so an offer with no flags set is byte-identical to the
// pre-flags wire format — critical for mixed-version compatibility. The
// decoder accepts either the exact `mimeEnd` length (flags = 0) or
// `mimeEnd + 1` (flags = the trailing byte); any other length throws, same
// as before this byte existed. Unknown bits in the flags byte are silently
// ignored on decode — a future MUST-understand flag needs its own
// mechanism (e.g. a version bump or a dedicated field), not a new bit here.
// ---------------------------------------------------------------------------

/// Bit flags carried in FILE_OFFER's optional trailing flags byte.
abstract final class FileOfferFlags {
  static const int viewOnce = 0x01;
}

class FileOffer {
  final Uint8List fileId;
  final String name;
  final String mime;
  final int size;
  final Uint8List sha256;
  final bool viewOnce;

  FileOffer({
    required Uint8List fileId,
    required this.name,
    required this.mime,
    required this.size,
    required Uint8List sha256,
    this.viewOnce = false,
  })  : fileId = Uint8List.fromList(fileId),
        sha256 = Uint8List.fromList(sha256) {
    _checkFileId(this.fileId);
    if (this.sha256.length != 32) {
      throw ArgumentError('sha256 must be 32 bytes, got ${this.sha256.length}');
    }
    if (size < 0) {
      throw ArgumentError('size must be non-negative, got $size');
    }
  }
}

/// Fixed prefix before the variable-length name: fileId(16)+size(8)+sha256(32)+nameLen(2).
const int _offerFixedPrefixLength = 16 + 8 + 32 + 2;

Uint8List encodeOffer(FileOffer offer) {
  final nameBytes = utf8.encode(offer.name);
  final mimeBytes = utf8.encode(offer.mime);
  if (nameBytes.length > 0xFFFF) {
    throw ArgumentError('name too long: ${nameBytes.length} bytes');
  }
  if (mimeBytes.length > 0xFFFF) {
    throw ArgumentError('mime too long: ${mimeBytes.length} bytes');
  }
  final flags = offer.viewOnce ? FileOfferFlags.viewOnce : 0;
  final out = Uint8List(_offerFixedPrefixLength +
      nameBytes.length +
      2 +
      mimeBytes.length +
      (flags != 0 ? 1 : 0));
  final bd = ByteData.sublistView(out);
  var o = 0;
  out.setRange(o, o + 16, offer.fileId);
  o += 16;
  bd.setUint64(o, offer.size, Endian.little);
  o += 8;
  out.setRange(o, o + 32, offer.sha256);
  o += 32;
  bd.setUint16(o, nameBytes.length, Endian.little);
  o += 2;
  out.setRange(o, o + nameBytes.length, nameBytes);
  o += nameBytes.length;
  bd.setUint16(o, mimeBytes.length, Endian.little);
  o += 2;
  out.setRange(o, o + mimeBytes.length, mimeBytes);
  o += mimeBytes.length;
  if (flags != 0) {
    out[o] = flags;
  }
  return out;
}

FileOffer decodeOffer(Uint8List bytes) {
  if (bytes.length < _offerFixedPrefixLength) {
    throw PacketFormatException('file offer too short: ${bytes.length}');
  }
  final bd = ByteData.sublistView(bytes);
  final fileId = Uint8List.fromList(bytes.sublist(0, 16));
  final size = bd.getUint64(16, Endian.little);
  final sha256 = Uint8List.fromList(bytes.sublist(24, 56));
  final nameLen = bd.getUint16(56, Endian.little);
  final nameStart = _offerFixedPrefixLength;
  final nameEnd = nameStart + nameLen;
  if (bytes.length < nameEnd + 2) {
    throw PacketFormatException('file offer truncated (name/mimeLen)');
  }
  final String name;
  try {
    name = utf8.decode(bytes.sublist(nameStart, nameEnd));
  } on FormatException {
    throw PacketFormatException('file offer name is not valid UTF-8');
  }
  final mimeLen = bd.getUint16(nameEnd, Endian.little);
  final mimeStart = nameEnd + 2;
  final mimeEnd = mimeStart + mimeLen;
  if (bytes.length != mimeEnd && bytes.length != mimeEnd + 1) {
    throw PacketFormatException(
        'file offer length mismatch: expected $mimeEnd or ${mimeEnd + 1}, '
        'have ${bytes.length}');
  }
  final String mime;
  try {
    mime = utf8.decode(bytes.sublist(mimeStart, mimeEnd));
  } on FormatException {
    throw PacketFormatException('file offer mime is not valid UTF-8');
  }
  final flags = bytes.length == mimeEnd + 1 ? bytes[mimeEnd] : 0;
  return FileOffer(
    fileId: fileId,
    name: name,
    mime: mime,
    size: size,
    sha256: sha256,
    viewOnce: flags & FileOfferFlags.viewOnce != 0,
  );
}

// ---------------------------------------------------------------------------
// FILE_ACCEPT — fileId(16)
// ---------------------------------------------------------------------------

class FileAccept {
  final Uint8List fileId;
  FileAccept(Uint8List fileId) : fileId = Uint8List.fromList(fileId) {
    _checkFileId(this.fileId);
  }
}

Uint8List encodeAccept(FileAccept accept) => Uint8List.fromList(accept.fileId);

FileAccept decodeAccept(Uint8List bytes) {
  if (bytes.length != 16) {
    throw PacketFormatException(
        'file accept must be 16 bytes, got ${bytes.length}');
  }
  return FileAccept(bytes);
}

// ---------------------------------------------------------------------------
// FILE_COMPLETE — fileId(16)
// ---------------------------------------------------------------------------

class FileComplete {
  final Uint8List fileId;
  FileComplete(Uint8List fileId) : fileId = Uint8List.fromList(fileId) {
    _checkFileId(this.fileId);
  }
}

Uint8List encodeComplete(FileComplete complete) =>
    Uint8List.fromList(complete.fileId);

FileComplete decodeComplete(Uint8List bytes) {
  if (bytes.length != 16) {
    throw PacketFormatException(
        'file complete must be 16 bytes, got ${bytes.length}');
  }
  return FileComplete(bytes);
}

// ---------------------------------------------------------------------------
// FILE_CANCEL — fileId(16) ‖ [reason(1)] (reason byte is optional)
// ---------------------------------------------------------------------------

class FileCancel {
  final Uint8List fileId;
  final int? reason;

  FileCancel({required Uint8List fileId, this.reason})
      : fileId = Uint8List.fromList(fileId) {
    _checkFileId(this.fileId);
    if (reason != null && (reason! < 0 || reason! > 0xFF)) {
      throw ArgumentError('reason must be a single byte (0-255)');
    }
  }
}

Uint8List encodeCancel(FileCancel cancel) {
  if (cancel.reason == null) {
    return Uint8List.fromList(cancel.fileId);
  }
  final out = Uint8List(17);
  out.setRange(0, 16, cancel.fileId);
  out[16] = cancel.reason!;
  return out;
}

FileCancel decodeCancel(Uint8List bytes) {
  if (bytes.length != 16 && bytes.length != 17) {
    throw PacketFormatException(
        'file cancel must be 16 or 17 bytes, got ${bytes.length}');
  }
  final fileId = Uint8List.fromList(bytes.sublist(0, 16));
  final reason = bytes.length == 17 ? bytes[16] : null;
  return FileCancel(fileId: fileId, reason: reason);
}

// ---------------------------------------------------------------------------
// FILE_CHUNK — fileId(16) ‖ seq(4 LE) ‖ bytes (rest of payload)
// ---------------------------------------------------------------------------

class FileChunk {
  final Uint8List fileId;
  final int seq;
  final Uint8List bytes;

  FileChunk({
    required Uint8List fileId,
    required this.seq,
    required Uint8List bytes,
  })  : fileId = Uint8List.fromList(fileId),
        bytes = Uint8List.fromList(bytes) {
    _checkFileId(this.fileId);
    if (seq < 0 || seq > 0xFFFFFFFF) {
      throw ArgumentError('seq must fit in u32, got $seq');
    }
  }
}

const int _chunkHeaderLength = 16 + 4;

Uint8List encodeChunk(FileChunk chunk) {
  final out = Uint8List(_chunkHeaderLength + chunk.bytes.length);
  final bd = ByteData.sublistView(out);
  out.setRange(0, 16, chunk.fileId);
  bd.setUint32(16, chunk.seq, Endian.little);
  out.setRange(_chunkHeaderLength, out.length, chunk.bytes);
  return out;
}

FileChunk decodeChunk(Uint8List bytes) {
  if (bytes.length < _chunkHeaderLength) {
    throw PacketFormatException('file chunk too short: ${bytes.length}');
  }
  final bd = ByteData.sublistView(bytes);
  final fileId = Uint8List.fromList(bytes.sublist(0, 16));
  final seq = bd.getUint32(16, Endian.little);
  final data = Uint8List.fromList(bytes.sublist(_chunkHeaderLength));
  return FileChunk(fileId: fileId, seq: seq, bytes: data);
}

// ---------------------------------------------------------------------------
// FILE_ACK — fileId(16) ‖ totalChunks(4 LE) ‖ bitmap(ceil(totalChunks/8) bytes)
//
// Bitmap scheme: bit i of the bitmap (byte i>>3, bit i&7, LSB-first within
// each byte — mask `1 << (i & 7)`) is set (1) iff chunk seq `i` has been
// received. Any padding bits beyond `totalChunks - 1` in the final byte are
// ignored on decode and written as 0 by `bitmapFromReceived`.
// ---------------------------------------------------------------------------

class FileAck {
  final Uint8List fileId;
  final int totalChunks;
  final Uint8List bitmap;

  FileAck({
    required Uint8List fileId,
    required this.totalChunks,
    required Uint8List bitmap,
  })  : fileId = Uint8List.fromList(fileId),
        bitmap = Uint8List.fromList(bitmap) {
    _checkFileId(this.fileId);
    if (totalChunks < 0) {
      throw ArgumentError('totalChunks must be non-negative');
    }
    final expected = bitmapLengthFor(totalChunks);
    if (this.bitmap.length != expected) {
      throw ArgumentError(
          'bitmap length mismatch: expected $expected, got ${this.bitmap.length}');
    }
  }
}

/// Number of bytes needed to hold a bitmap for `totalChunks` sequence numbers.
int bitmapLengthFor(int totalChunks) => (totalChunks + 7) >> 3;

const int _ackFixedPrefixLength = 16 + 4;

Uint8List encodeAck(FileAck ack) {
  final out = Uint8List(_ackFixedPrefixLength + ack.bitmap.length);
  final bd = ByteData.sublistView(out);
  out.setRange(0, 16, ack.fileId);
  bd.setUint32(16, ack.totalChunks, Endian.little);
  out.setRange(_ackFixedPrefixLength, out.length, ack.bitmap);
  return out;
}

FileAck decodeAck(Uint8List bytes) {
  if (bytes.length < _ackFixedPrefixLength) {
    throw PacketFormatException('file ack too short: ${bytes.length}');
  }
  final bd = ByteData.sublistView(bytes);
  final fileId = Uint8List.fromList(bytes.sublist(0, 16));
  final totalChunks = bd.getUint32(16, Endian.little);
  final expectedBitmapLen = bitmapLengthFor(totalChunks);
  if (bytes.length != _ackFixedPrefixLength + expectedBitmapLen) {
    throw PacketFormatException(
        'file ack length mismatch: expected ${_ackFixedPrefixLength + expectedBitmapLen}, have ${bytes.length}');
  }
  final bitmap = Uint8List.fromList(bytes.sublist(_ackFixedPrefixLength));
  return FileAck(fileId: fileId, totalChunks: totalChunks, bitmap: bitmap);
}

/// Build a FILE_ACK bitmap from the set of received chunk sequence numbers.
/// Every seq must be in `[0, totalChunks)`.
Uint8List bitmapFromReceived(Set<int> received, int totalChunks) {
  final bitmap = Uint8List(bitmapLengthFor(totalChunks));
  for (final seq in received) {
    if (seq < 0 || seq >= totalChunks) {
      throw RangeError.range(seq, 0, totalChunks - 1, 'seq');
    }
    bitmap[seq >> 3] |= 1 << (seq & 7);
  }
  return bitmap;
}

/// Read the set of received chunk sequence numbers out of a bitmap.
Set<int> receivedFromBitmap(Uint8List bitmap, int totalChunks) {
  final expected = bitmapLengthFor(totalChunks);
  if (bitmap.length != expected) {
    throw ArgumentError(
        'bitmap length mismatch: expected $expected, got ${bitmap.length}');
  }
  final received = <int>{};
  for (var seq = 0; seq < totalChunks; seq++) {
    if ((bitmap[seq >> 3] >> (seq & 7)) & 1 == 1) {
      received.add(seq);
    }
  }
  return received;
}

/// Read the set of missing (not-yet-received) chunk sequence numbers out of
/// a bitmap, for `seq` in `[0, totalChunks)`.
Set<int> missingFromBitmap(Uint8List bitmap, int totalChunks) {
  final expected = bitmapLengthFor(totalChunks);
  if (bitmap.length != expected) {
    throw ArgumentError(
        'bitmap length mismatch: expected $expected, got ${bitmap.length}');
  }
  final missing = <int>{};
  for (var seq = 0; seq < totalChunks; seq++) {
    if ((bitmap[seq >> 3] >> (seq & 7)) & 1 == 0) {
      missing.add(seq);
    }
  }
  return missing;
}
