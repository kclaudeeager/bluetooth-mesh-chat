import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bluetooth_chat/core/file/chunker.dart';

Uint8List _bytes(int length, {int seed = 0}) => Uint8List.fromList(
    List.generate(length, (i) => (i * 31 + seed) & 0xFF));

void main() {
  group('splitIntoChunks / reassemble', () {
    test('round-trips a size that is an exact multiple of chunkSize', () {
      final data = _bytes(300);
      final chunks = splitIntoChunks(data, 100);
      expect(chunks.length, 3);
      expect(chunks.every((c) => c.length == 100), isTrue);
      final bySeq = {for (var i = 0; i < chunks.length; i++) i: chunks[i]};
      expect(reassemble(bySeq, chunks.length), data);
    });

    test('round-trips a size not a multiple of chunkSize (short tail)', () {
      final data = _bytes(250);
      final chunks = splitIntoChunks(data, 100);
      expect(chunks.length, 3);
      expect(chunks[0].length, 100);
      expect(chunks[1].length, 100);
      expect(chunks[2].length, 50);
      final bySeq = {for (var i = 0; i < chunks.length; i++) i: chunks[i]};
      expect(reassemble(bySeq, chunks.length), data);
    });

    test('round-trips a size smaller than chunkSize (single short chunk)',
        () {
      final data = _bytes(17);
      final chunks = splitIntoChunks(data, 100);
      expect(chunks.length, 1);
      expect(chunks[0].length, 17);
      expect(reassemble({0: chunks[0]}, 1), data);
    });

    test('round-trips empty data as zero chunks', () {
      final data = Uint8List(0);
      final chunks = splitIntoChunks(data, 100);
      expect(chunks, isEmpty);
      expect(reassemble({}, 0), isEmpty);
    });

    test('splitIntoChunks rejects a non-positive chunkSize', () {
      expect(() => splitIntoChunks(_bytes(10), 0), throwsArgumentError);
      expect(() => splitIntoChunks(_bytes(10), -1), throwsArgumentError);
    });

    test('reassemble throws when a seq in range is missing', () {
      final data = _bytes(250);
      final chunks = splitIntoChunks(data, 100);
      final bySeq = {0: chunks[0], 2: chunks[2]}; // seq 1 missing
      expect(() => reassemble(bySeq, chunks.length), throwsStateError);
    });

    test('reassemble reconstructs bytes exactly (identity check)', () {
      final data = _bytes(10007, seed: 7); // odd, prime-ish length
      final chunks = splitIntoChunks(data, 517);
      final bySeq = {for (var i = 0; i < chunks.length; i++) i: chunks[i]};
      final result = reassemble(bySeq, chunks.length);
      expect(result.length, data.length);
      expect(result, data);
    });
  });

  group('sha256Of', () {
    test('matches Sha256().hash(data) computed independently', () async {
      final data = _bytes(1000, seed: 3);
      final expected = await Sha256().hash(data);
      final actual = await sha256Of(data);
      expect(actual, Uint8List.fromList(expected.bytes));
      expect(actual.length, 32);
    });

    test('matches the known SHA-256 vector for the empty string', () async {
      final digest = await sha256Of(Uint8List(0));
      expect(
        digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });

    test('matches the known SHA-256 vector for "abc"', () async {
      final digest = await sha256Of(Uint8List.fromList('abc'.codeUnits));
      expect(
        digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });
  });

  group('chunkCountFor', () {
    test('0 bytes -> 0 chunks', () {
      expect(chunkCountFor(0, 100), 0);
    });

    test('exact multiple of chunkSize', () {
      expect(chunkCountFor(300, 100), 3);
    });

    test('one byte over an exact multiple needs one more chunk', () {
      expect(chunkCountFor(301, 100), 4);
    });

    test('one byte under an exact multiple stays at the same count', () {
      expect(chunkCountFor(299, 100), 3);
    });

    test('rejects a non-positive chunkSize', () {
      expect(() => chunkCountFor(10, 0), throwsArgumentError);
      expect(() => chunkCountFor(10, -5), throwsArgumentError);
    });
  });
}
