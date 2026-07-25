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

    test(
        'golden vector: a non-view-once offer encodes byte-identical to the '
        'pre-flags-byte wire format', () {
      final offer = FileOffer(
        fileId: _fileId(9),
        name: 'a.txt',
        mime: 'text/plain',
        size: 1000,
        sha256: Uint8List.fromList(List.generate(32, (i) => i + 1)),
      );
      // Hardcoded expected bytes, captured from the codec before the
      // optional trailing flags byte was introduced. No trailing byte:
      // length stays 75 (mimeEnd), pinning wire compat for the common case.
      const expected = <int>[
        9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, //
        232, 3, 0, 0, 0, 0, 0, 0, //
        1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, //
        17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, //
        5, 0, 97, 46, 116, 120, 116, //
        10, 0, 116, 101, 120, 116, 47, 112, 108, 97, 105, 110, //
      ];
      final encoded = encodeOffer(offer);
      expect(encoded, expected);
      expect(encoded.length, 75);
      expect(offer.viewOnce, isFalse);

      final decoded = decodeOffer(encoded);
      expect(decoded.viewOnce, isFalse);
    });

    test('view-once offer round-trips with viewOnce == true and an extra '
        'trailing flags byte', () {
      final offer = FileOffer(
        fileId: _fileId(9),
        name: 'a.txt',
        mime: 'text/plain',
        size: 1000,
        sha256: Uint8List.fromList(List.generate(32, (i) => i + 1)),
        viewOnce: true,
      );
      final encoded = encodeOffer(offer);
      expect(encoded.length, 76); // 75 + 1 flags byte
      expect(encoded.last, FileOfferFlags.viewOnce);

      final decoded = decodeOffer(encoded);
      expect(decoded.viewOnce, isTrue);
      expect(decoded.fileId, offer.fileId);
      expect(decoded.name, offer.name);
      expect(decoded.mime, offer.mime);
      expect(decoded.size, offer.size);
      expect(decoded.sha256, offer.sha256);
    });

    test('decode still throws on truncated/overlong input with a flags '
        'byte present', () {
      final full = encodeOffer(FileOffer(
        fileId: _fileId(4),
        name: 'hello.txt',
        mime: 'text/plain',
        size: 42,
        sha256: Uint8List(32),
        viewOnce: true,
      ));
      expect(full.length, 80); // 58 fixed + 9 name + 2 mimeLen + 10 mime + 1 flags
      // Truncated: missing the flags byte entirely is fine (mimeEnd exact,
      // decodes as viewOnce=false) but one byte short of that is not.
      expect(() => decodeOffer(full.sublist(0, full.length - 2)),
          throwsA(isA<PacketFormatException>()));
      // Overlong: mimeEnd + 2 (two extra trailing bytes) still throws.
      final overlong = Uint8List(full.length + 1)..setRange(0, full.length, full);
      expect(() => decodeOffer(overlong), throwsA(isA<PacketFormatException>()));
    });

    test('unknown flag bit decodes with viewOnce == false and does not '
        'throw', () {
      final full = encodeOffer(FileOffer(
        fileId: _fileId(9),
        name: 'a.txt',
        mime: 'text/plain',
        size: 1000,
        sha256: Uint8List.fromList(List.generate(32, (i) => i + 1)),
      ));
      // full has no flags byte (viewOnce=false); append an unknown bit.
      final withUnknownFlag = Uint8List(full.length + 1)
        ..setRange(0, full.length, full);
      withUnknownFlag[full.length] = 0x02;
      final decoded = decodeOffer(withUnknownFlag);
      expect(decoded.viewOnce, isFalse);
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
