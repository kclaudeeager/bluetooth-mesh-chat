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
}
