import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/protocol/fragmenter.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';

Uint8List bytesOf(int length) =>
    Uint8List.fromList(List.generate(length, (i) => i % 256));

Uint8List badFragmentFrame({required int index, required int count}) {
  final f = Uint8List(LinkFramer.fragmentHeaderLength + 4); // header + 4-byte chunk
  f[0] = LinkFramer.kindFragment;
  // fragId bytes [1..9) left as zero
  final bd = ByteData.sublistView(f);
  bd.setUint16(9, index, Endian.little);
  bd.setUint16(11, count, Endian.little);
  return f;
}

void main() {
  final framer = LinkFramer();

  test('small payload → single whole-packet frame', () {
    final frames = framer.frame(bytesOf(100), 512);
    expect(frames.length, 1);
    expect(frames.single[0], LinkFramer.kindPacket);
    expect(frames.single.sublist(1), bytesOf(100));
  });

  test('large payload → fragments within mtu, reassembles in order', () {
    final original = bytesOf(1500);
    final frames = framer.frame(original, 512);
    expect(frames.length, greaterThan(1));
    for (final f in frames) {
      expect(f.length, lessThanOrEqualTo(512));
      expect(f[0], LinkFramer.kindFragment);
    }
    final re = Reassembler();
    Uint8List? out;
    for (final f in frames) {
      out = re.accept('peerA', f);
    }
    expect(out, original);
  });

  test('reassembles out of order', () {
    final original = bytesOf(1200);
    final frames = framer.frame(original, 200);
    final shuffled = [...frames.sublist(1), frames.first];
    final re = Reassembler();
    Uint8List? out;
    for (final f in shuffled) {
      out = re.accept('peerA', f);
    }
    expect(out, original);
  });

  test('fragments from different peers do not mix', () {
    final frames = framer.frame(bytesOf(1200), 200);
    final re = Reassembler();
    for (final f in frames.sublist(0, frames.length - 1)) {
      expect(re.accept('peerA', f), isNull);
    }
    // last fragment arrives from a different peer → no completion
    expect(re.accept('peerB', frames.last), isNull);
  });

  test('stale partial is dropped after timeout', () {
    var now = DateTime.utc(2026, 1, 1);
    final re = Reassembler(
        timeout: const Duration(seconds: 30), clock: () => now);
    final frames = framer.frame(bytesOf(1200), 200);
    expect(re.accept('peerA', frames.first), isNull);
    now = now.add(const Duration(seconds: 31));
    // remaining fragments complete nothing: partial expired
    Uint8List? out;
    for (final f in frames.sublist(1)) {
      out = re.accept('peerA', f);
    }
    expect(out, isNull);
  });

  test('malformed frames throw', () {
    final re = Reassembler();
    expect(() => re.accept('p', Uint8List(0)),
        throwsA(isA<PacketFormatException>()));
    expect(() => re.accept('p', Uint8List.fromList([0x07, 1, 2])),
        throwsA(isA<PacketFormatException>()));
    // fragment header truncated
    expect(() => re.accept('p', Uint8List.fromList([0x01, 1, 2, 3])),
        throwsA(isA<PacketFormatException>()));
  });

  test('mtu too small and oversize inputs are rejected', () {
    expect(() => framer.frame(bytesOf(100), 16), throwsArgumentError);
    // 40000 bytes at mtu 46 (chunk 33) needs ~1213 fragments > maxFragments
    expect(() => framer.frame(bytesOf(40000), 46), throwsArgumentError);
    // just under the cap is fine: 1024 * 33 = 33792 bytes max at mtu 46
    expect(() => framer.frame(bytesOf(33792), 46), returnsNormally);
  });

  test('reassembler rejects fragment with count == 0', () {
    final re = Reassembler();
    expect(() => re.accept('p', badFragmentFrame(index: 0, count: 0)),
        throwsA(isA<PacketFormatException>()));
  });

  test('reassembler rejects fragment with count > maxFragments', () {
    final re = Reassembler();
    expect(
      () => re.accept('p',
          badFragmentFrame(index: 0, count: LinkFramer.maxFragments + 1)),
      throwsA(isA<PacketFormatException>()),
    );
  });

  test('reassembler rejects fragment with index >= count', () {
    final re = Reassembler();
    expect(() => re.accept('p', badFragmentFrame(index: 5, count: 5)),
        throwsA(isA<PacketFormatException>()));
  });

  test('reassembler rejects new partials past the concurrent-partials cap',
      () {
    final re = Reassembler(maxConcurrentPartials: 2);
    // Three different peers each start a fresh (from,fragId) partial by
    // sending only the first fragment of a multi-fragment packet.
    final f1 = framer.frame(bytesOf(1200), 200);
    final f2 = framer.frame(bytesOf(1200), 200);
    final f3 = framer.frame(bytesOf(1200), 200);

    expect(re.accept('peerA', f1.first), isNull); // partial 1/2 accepted
    expect(re.accept('peerB', f2.first), isNull); // partial 2/2 accepted
    expect(re.accept('peerC', f3.first), isNull); // cap reached: dropped

    // peerC's partial was never allocated, so completing peerA's and
    // peerB's partials still works...
    Uint8List? outA, outB;
    for (final f in f1.sublist(1)) {
      outA = re.accept('peerA', f);
    }
    for (final f in f2.sublist(1)) {
      outB = re.accept('peerB', f);
    }
    expect(outA, bytesOf(1200));
    expect(outB, bytesOf(1200));

    // ...but peerC's fragments never reassemble: its first fragment was
    // dropped for capacity, so the remainder can never complete.
    Uint8List? outC;
    for (final f in f3.sublist(1)) {
      outC = re.accept('peerC', f);
    }
    expect(outC, isNull);
  });

  test('reassembler rejects new partials past the buffered-bytes cap', () {
    final frames = framer.frame(bytesOf(1200), 200);
    final chunkBytes = frames.first.length - LinkFramer.fragmentHeaderLength;
    // Cap sized to fit exactly one partial's first chunk and nothing more.
    final re = Reassembler(maxBufferedBytes: chunkBytes);

    expect(re.accept('peerA', frames.first), isNull); // fits under the cap

    // A second peer's partial would need to buffer its own first chunk on
    // top of peerA's already-buffered bytes → over the cap → dropped.
    final otherFrames = framer.frame(bytesOf(1200), 200);
    expect(re.accept('peerB', otherFrames.first), isNull);
    Uint8List? outB;
    for (final f in otherFrames.sublist(1)) {
      outB = re.accept('peerB', f);
    }
    expect(outB, isNull); // peerB's first chunk was never buffered

    // peerA's own partial is unaffected and still completes.
    Uint8List? outA;
    for (final f in frames.sublist(1)) {
      outA = re.accept('peerA', f);
    }
    expect(outA, bytesOf(1200));
  });
}
