import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:bluetooth_chat/core/file/file_transfer_codec.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';

Uint8List _fileId(int seed) {
  final out = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    out[i] = (seed + i) & 0xFF;
  }
  return out;
}

void main() {
  group('newFileId', () {
    test('returns 16 random-looking, distinct bytes', () {
      final a = newFileId();
      final b = newFileId();
      expect(a.length, 16);
      expect(b.length, 16);
      expect(a, isNot(equals(b)));
    });
  });

  group('FILE_OFFER', () {
    test('encode/decode round-trip with multi-byte UTF-8 name + mime', () {
      final offer = FileOffer(
        fileId: _fileId(1),
        name: '日本語ファイル名📎.png',
        mime: 'image/png',
        size: 123456789,
        sha256: Uint8List.fromList(List.generate(32, (i) => i)),
      );
      final decoded = decodeOffer(encodeOffer(offer));
      expect(decoded.fileId, offer.fileId);
      expect(decoded.name, offer.name);
      expect(decoded.mime, offer.mime);
      expect(decoded.size, offer.size);
      expect(decoded.sha256, offer.sha256);
    });

    test('round-trips a zero size and empty name/mime', () {
      final offer = FileOffer(
        fileId: _fileId(2),
        name: '',
        mime: '',
        size: 0,
        sha256: Uint8List(32),
      );
      final decoded = decodeOffer(encodeOffer(offer));
      expect(decoded.name, '');
      expect(decoded.mime, '');
      expect(decoded.size, 0);
    });

    test('round-trips a large u64 size (beyond u32 range)', () {
      final offer = FileOffer(
        fileId: _fileId(3),
        name: 'big.bin',
        mime: 'application/octet-stream',
        size: 5000000000, // > 2^32
        sha256: Uint8List(32),
      );
      final decoded = decodeOffer(encodeOffer(offer));
      expect(decoded.size, 5000000000);
    });

    test('constructor rejects wrong-length fileId/sha256 and negative size',
        () {
      expect(
        () => FileOffer(
            fileId: Uint8List(15),
            name: 'a',
            mime: 'b',
            size: 0,
            sha256: Uint8List(32)),
        throwsArgumentError,
      );
      expect(
        () => FileOffer(
            fileId: Uint8List(16),
            name: 'a',
            mime: 'b',
            size: 0,
            sha256: Uint8List(31)),
        throwsArgumentError,
      );
      expect(
        () => FileOffer(
            fileId: Uint8List(16),
            name: 'a',
            mime: 'b',
            size: -1,
            sha256: Uint8List(32)),
        throwsArgumentError,
      );
    });

    test('decode throws PacketFormatException on truncated input', () {
      final full = encodeOffer(FileOffer(
        fileId: _fileId(4),
        name: 'hello.txt',
        mime: 'text/plain',
        size: 42,
        sha256: Uint8List(32),
      ));
      // Too short for even the fixed prefix.
      expect(() => decodeOffer(Uint8List(57)),
          throwsA(isA<PacketFormatException>()));
      // Truncated partway through the mime bytes.
      expect(() => decodeOffer(full.sublist(0, full.length - 3)),
          throwsA(isA<PacketFormatException>()));
      // Truncated right before the mimeLen field is fully readable.
      expect(
          () => decodeOffer(full.sublist(0, 58 + 'hello.txt'.length + 2 - 1)),
          throwsA(isA<PacketFormatException>()));
    });

    test('decode throws PacketFormatException on invalid UTF-8 name', () {
      final bytes = Uint8List(60); // 58 fixed + 2 name bytes
      final bd = ByteData.sublistView(bytes);
      bd.setUint16(56, 2, Endian.little); // nameLen = 2
      bytes[58] = 0xC3; // starts a 2-byte UTF-8 sequence
      bytes[59] = 0x28; // invalid continuation byte
      expect(() => decodeOffer(bytes), throwsA(isA<PacketFormatException>()));
    });
  });

  group('FILE_ACCEPT', () {
    test('encode/decode round-trip', () {
      final accept = FileAccept(_fileId(5));
      final decoded = decodeAccept(encodeAccept(accept));
      expect(decoded.fileId, accept.fileId);
    });

    test('constructor rejects wrong-length fileId', () {
      expect(() => FileAccept(Uint8List(10)), throwsArgumentError);
    });

    test('decode throws PacketFormatException on wrong length', () {
      expect(() => decodeAccept(Uint8List(15)),
          throwsA(isA<PacketFormatException>()));
      expect(() => decodeAccept(Uint8List(17)),
          throwsA(isA<PacketFormatException>()));
    });
  });

  group('FILE_COMPLETE', () {
    test('encode/decode round-trip', () {
      final complete = FileComplete(_fileId(6));
      final decoded = decodeComplete(encodeComplete(complete));
      expect(decoded.fileId, complete.fileId);
    });

    test('decode throws PacketFormatException on wrong length', () {
      expect(() => decodeComplete(Uint8List(0)),
          throwsA(isA<PacketFormatException>()));
    });
  });

  group('FILE_CANCEL', () {
    test('encode/decode round-trip without a reason', () {
      final cancel = FileCancel(fileId: _fileId(7));
      final decoded = decodeCancel(encodeCancel(cancel));
      expect(decoded.fileId, cancel.fileId);
      expect(decoded.reason, isNull);
    });

    test('encode/decode round-trip with a reason byte', () {
      final cancel = FileCancel(fileId: _fileId(8), reason: 0x02);
      final decoded = decodeCancel(encodeCancel(cancel));
      expect(decoded.fileId, cancel.fileId);
      expect(decoded.reason, 0x02);
    });

    test('decode throws PacketFormatException on wrong length', () {
      expect(() => decodeCancel(Uint8List(14)),
          throwsA(isA<PacketFormatException>()));
      expect(() => decodeCancel(Uint8List(18)),
          throwsA(isA<PacketFormatException>()));
    });
  });

  group('FILE_CHUNK', () {
    test('encode/decode round-trip with binary bytes', () {
      final bytes = Uint8List.fromList(
          List.generate(300, (i) => (i * 37 + 5) & 0xFF)); // arbitrary binary
      final chunk = FileChunk(fileId: _fileId(9), seq: 12345, bytes: bytes);
      final decoded = decodeChunk(encodeChunk(chunk));
      expect(decoded.fileId, chunk.fileId);
      expect(decoded.seq, 12345);
      expect(decoded.bytes, bytes);
    });

    test('round-trips an empty chunk payload', () {
      final chunk = FileChunk(fileId: _fileId(10), seq: 0, bytes: Uint8List(0));
      final decoded = decodeChunk(encodeChunk(chunk));
      expect(decoded.bytes, isEmpty);
    });

    test('round-trips the max u32 seq', () {
      final chunk = FileChunk(
          fileId: _fileId(11), seq: 0xFFFFFFFF, bytes: Uint8List.fromList([1]));
      final decoded = decodeChunk(encodeChunk(chunk));
      expect(decoded.seq, 0xFFFFFFFF);
    });

    test('decode throws PacketFormatException on truncated input', () {
      expect(() => decodeChunk(Uint8List(19)),
          throwsA(isA<PacketFormatException>()));
    });
  });

  group('FILE_ACK bitmap', () {
    test('encode/decode round-trip', () {
      final bitmap = bitmapFromReceived({0, 1, 5, 19}, 20);
      final ack = FileAck(fileId: _fileId(12), totalChunks: 20, bitmap: bitmap);
      final decoded = decodeAck(encodeAck(ack));
      expect(decoded.fileId, ack.fileId);
      expect(decoded.totalChunks, 20);
      expect(decoded.bitmap, bitmap);
    });

    test('bitmapFromReceived <-> missingFromBitmap round-trip', () {
      final received = {0, 1, 5, 19};
      final bitmap = bitmapFromReceived(received, 20);
      final missing = missingFromBitmap(bitmap, 20);
      expect(missing, {2, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18});
    });

    test('bitmapFromReceived <-> receivedFromBitmap round-trip', () {
      final received = {0, 1, 5, 19};
      final bitmap = bitmapFromReceived(received, 20);
      expect(receivedFromBitmap(bitmap, 20), received);
    });

    test('all received -> empty missing set', () {
      final all = Set<int>.from(List.generate(20, (i) => i));
      final bitmap = bitmapFromReceived(all, 20);
      expect(missingFromBitmap(bitmap, 20), isEmpty);
    });

    test('none received -> all missing', () {
      final bitmap = bitmapFromReceived(<int>{}, 20);
      expect(missingFromBitmap(bitmap, 20), Set<int>.from(List.generate(20, (i) => i)));
    });

    test('totalChunks = 0 produces an empty bitmap', () {
      final bitmap = bitmapFromReceived(<int>{}, 0);
      expect(bitmap, isEmpty);
      expect(missingFromBitmap(bitmap, 0), isEmpty);
    });

    test('bitmapLengthFor matches ceil(total/8)', () {
      expect(bitmapLengthFor(0), 0);
      expect(bitmapLengthFor(1), 1);
      expect(bitmapLengthFor(8), 1);
      expect(bitmapLengthFor(9), 2);
      expect(bitmapLengthFor(20), 3);
    });

    test('bitmapFromReceived rejects out-of-range seq', () {
      expect(() => bitmapFromReceived({20}, 20), throwsRangeError);
      expect(() => bitmapFromReceived({-1}, 20), throwsRangeError);
    });

    test('FileAck constructor rejects a bitmap of the wrong length', () {
      expect(
        () => FileAck(fileId: _fileId(13), totalChunks: 20, bitmap: Uint8List(2)),
        throwsArgumentError,
      );
    });

    test('decode throws PacketFormatException on truncated input', () {
      expect(() => decodeAck(Uint8List(19)),
          throwsA(isA<PacketFormatException>()));
      // Fixed prefix present but bitmap shorter than totalChunks implies.
      final bytes = Uint8List(20 + 1);
      ByteData.sublistView(bytes).setUint32(16, 20, Endian.little); // needs 3 bytes
      expect(() => decodeAck(bytes), throwsA(isA<PacketFormatException>()));
    });
  });
}
