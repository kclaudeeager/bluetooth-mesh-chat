import 'dart:typed_data';

import '../crypto/random_bytes.dart';
import '../transport/transport.dart' show PeerId;
import 'packet_codec.dart';

/// Link-layer framing (spec §6 refinement): frames larger than the link MTU
/// are split into fragments and reassembled by the receiving hop.
/// Frame layouts:
///   whole packet: 0x00 ‖ packetBytes
///   fragment:     0x01 ‖ fragId(8) ‖ index(2,LE) ‖ count(2,LE) ‖ chunk
class LinkFramer {
  static const int kindPacket = 0x00;
  static const int kindFragment = 0x01;
  static const int fragmentHeaderLength = 1 + 8 + 2 + 2;
  static const int maxFragments = 1024;

  List<Uint8List> frame(Uint8List packetBytes, int mtu) {
    if (mtu < 32) {
      throw ArgumentError.value(mtu, 'mtu', 'too small to frame');
    }
    if (packetBytes.length + 1 <= mtu) {
      return [
        (BytesBuilder()
              ..addByte(kindPacket)
              ..add(packetBytes))
            .toBytes()
      ];
    }
    final chunkSize = mtu - fragmentHeaderLength;
    final count = (packetBytes.length + chunkSize - 1) ~/ chunkSize;
    if (count > maxFragments) {
      throw ArgumentError('would need $count fragments (max $maxFragments)');
    }
    final fragId = randomBytes(8);
    final frames = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      final start = i * chunkSize;
      final end = (start + chunkSize < packetBytes.length)
          ? start + chunkSize
          : packetBytes.length;
      final header = Uint8List(fragmentHeaderLength);
      header[0] = kindFragment;
      header.setRange(1, 9, fragId);
      ByteData.view(header.buffer)
        ..setUint16(9, i, Endian.little)
        ..setUint16(11, count, Endian.little);
      frames.add((BytesBuilder()
            ..add(header)
            ..add(packetBytes.sublist(start, end)))
          .toBytes());
    }
    return frames;
  }
}

class _Partial {
  final int count;
  final Map<int, Uint8List> chunks = {};
  final DateTime startedAt;
  _Partial(this.count, this.startedAt);
}

/// Per-peer fragment reassembly with timeout for stale partials.
class Reassembler {
  final Duration timeout;
  final DateTime Function() _clock;
  final Map<String, _Partial> _partials = {};

  Reassembler({
    this.timeout = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  Uint8List? accept(PeerId from, Uint8List frame) {
    if (frame.isEmpty) {
      throw PacketFormatException('empty frame');
    }
    switch (frame[0]) {
      case LinkFramer.kindPacket:
        return Uint8List.fromList(frame.sublist(1));
      case LinkFramer.kindFragment:
        return _acceptFragment(from, frame);
      default:
        throw PacketFormatException('unknown frame kind ${frame[0]}');
    }
  }

  Uint8List? _acceptFragment(PeerId from, Uint8List frame) {
    if (frame.length <= LinkFramer.fragmentHeaderLength) {
      throw PacketFormatException('fragment too short: ${frame.length}');
    }
    final bd = ByteData.sublistView(frame);
    final fragIdHex = frame
        .sublist(1, 9)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final index = bd.getUint16(9, Endian.little);
    final count = bd.getUint16(11, Endian.little);
    if (count == 0 || count > LinkFramer.maxFragments || index >= count) {
      throw PacketFormatException('bad fragment index $index/$count');
    }
    final now = _clock();
    _partials.removeWhere(
        (_, p) => now.difference(p.startedAt) > timeout);

    final key = '$from/$fragIdHex';
    final partial = _partials.putIfAbsent(key, () => _Partial(count, now));
    if (partial.count != count) {
      _partials.remove(key);
      throw PacketFormatException('fragment count mismatch');
    }
    partial.chunks[index] =
        Uint8List.fromList(frame.sublist(LinkFramer.fragmentHeaderLength));
    if (partial.chunks.length < count) return null;

    _partials.remove(key);
    final out = BytesBuilder();
    for (var i = 0; i < count; i++) {
      out.add(partial.chunks[i]!);
    }
    return out.toBytes();
  }
}
