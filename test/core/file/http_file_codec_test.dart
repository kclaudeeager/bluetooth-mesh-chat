import 'dart:typed_data';

import 'package:bluetooth_chat/core/file/http_file_codec.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _fileId(int seed) =>
    Uint8List.fromList(List.generate(16, (i) => (seed + i) & 0xFF));

void main() {
  group('FILE_HTTP_OFFER', () {
    test('round-trip with all fields', () {
      final offer = FileHttpOffer(
        fileId: _fileId(0x10),
        port: 8080,
        plaintextSize: 123456,
        sha256: Uint8List.fromList(List.generate(32, (i) => i)),
        viewOnce: true,
        ip: '192.168.1.42',
        name: 'photo.jpg',
        mime: 'image/jpeg',
        token: Uint8List.fromList('abc123'.codeUnits),
      );
      final decoded = decodeHttpOffer(encodeHttpOffer(offer));
      expect(decoded.fileId, equals(offer.fileId));
      expect(decoded.port, 8080);
      expect(decoded.plaintextSize, 123456);
      expect(decoded.sha256, equals(offer.sha256));
      expect(decoded.viewOnce, isTrue);
      expect(decoded.ip, '192.168.1.42');
      expect(decoded.name, 'photo.jpg');
      expect(decoded.mime, 'image/jpeg');
      expect(decoded.token, equals(offer.token));
    });

    test('round-trip without viewOnce', () {
      final offer = FileHttpOffer(
        fileId: _fileId(0x20),
        port: 9090,
        plaintextSize: 0,
        sha256: Uint8List(32),
        ip: '10.0.0.1',
        name: 'test.bin',
        mime: 'application/octet-stream',
        token: Uint8List.fromList('tok'.codeUnits),
      );
      final decoded = decodeHttpOffer(encodeHttpOffer(offer));
      expect(decoded.viewOnce, isFalse);
      expect(decoded.plaintextSize, 0);
      expect(decoded.ip, '10.0.0.1');
    });

    test('constructor rejects empty ip', () {
      expect(
        () => FileHttpOffer(
          fileId: _fileId(1),
          port: 80,
          plaintextSize: 100,
          sha256: Uint8List(32),
          ip: '',
          name: 'a',
          mime: 'a',
          token: Uint8List(1),
        ),
        throwsArgumentError,
      );
    });

    test('constructor rejects empty token', () {
      expect(
        () => FileHttpOffer(
          fileId: _fileId(1),
          port: 80,
          plaintextSize: 100,
          sha256: Uint8List(32),
          ip: '1.2.3.4',
          name: 'a',
          mime: 'a',
          token: Uint8List(0),
        ),
        throwsArgumentError,
      );
    });

    test('decode throws on truncated input', () {
      expect(
        () => decodeHttpOffer(Uint8List(10)),
        throwsA(isA<PacketFormatException>()),
      );
    });

    test('golden vector: fixed-prefix bytes', () {
      final offer = FileHttpOffer(
        fileId: _fileId(0),
        port: 80,
        plaintextSize: 256,
        sha256: Uint8List(32),
        ip: 'a',
        name: 'b',
        mime: 'c',
        token: Uint8List(1),
      );
      final bytes = encodeHttpOffer(offer);
      // fileId(16) + port(2 LE) + plaintextSize(8 LE) + sha256(32) +
      // viewOnce(1) + ipLen(1) + ip(1) + nameLen(2 LE) + name(1) +
      // mimeLen(2 LE) + mime(1) + token(1) = 68
      expect(bytes.length, 68);
      // port 80 = 0x0050 LE
      expect(bytes[16], 0x50);
      expect(bytes[17], 0x00);
      // plaintextSize 256 = 0x0100 LE
      expect(bytes[18], 0x00);
      expect(bytes[19], 0x01);
    });
  });

  group('FILE_HTTP_ACK', () {
    test('round-trip', () {
      final ack = FileHttpAck(_fileId(0x42));
      final decoded = decodeHttpAck(encodeHttpAck(ack));
      expect(decoded.fileId, equals(ack.fileId));
    });

    test('decode rejects wrong length', () {
      expect(
        () => decodeHttpAck(Uint8List(15)),
        throwsA(isA<PacketFormatException>()),
      );
      expect(
        () => decodeHttpAck(Uint8List(17)),
        throwsA(isA<PacketFormatException>()),
      );
    });
  });

  group('FILE_HTTP_NACK', () {
    test('round-trip', () {
      final nack = FileHttpNack(
        fileId: _fileId(0x55),
        reason: FileHttpNackReason.fetchFailed,
      );
      final decoded = decodeHttpNack(encodeHttpNack(nack));
      expect(decoded.fileId, equals(nack.fileId));
      expect(decoded.reason, FileHttpNackReason.fetchFailed);
    });

    test('all reason codes round-trip', () {
      for (final reason in [
        FileHttpNackReason.fetchFailed,
        FileHttpNackReason.decryptFailed,
        FileHttpNackReason.integrityFailed,
        FileHttpNackReason.rejected,
      ]) {
        final nack = FileHttpNack(fileId: _fileId(1), reason: reason);
        final decoded = decodeHttpNack(encodeHttpNack(nack));
        expect(decoded.reason, reason);
      }
    });

    test('decode rejects wrong length', () {
      expect(
        () => decodeHttpNack(Uint8List(16)),
        throwsA(isA<PacketFormatException>()),
      );
      expect(
        () => decodeHttpNack(Uint8List(18)),
        throwsA(isA<PacketFormatException>()),
      );
    });
  });
}
