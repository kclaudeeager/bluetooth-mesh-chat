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
  int bufferedBytes = 0;
  _Partial(this.count, this.startedAt);
}

/// Per-peer fragment reassembly with timeout for stale partials.
///
/// Bounded against a fragment-flood memory DoS: since the mesh router rate-
/// limits per REASSEMBLED PACKET (not per fragment, so a legitimately large
/// packet split into many small frames isn't rate-limit-dropped mid-transfer;
/// see MeshRouter._onFrame), an attacker could otherwise open unbounded
/// concurrent partial reassemblies — or a few partials each declaring a huge
/// fragment count — and grow memory without ever completing a packet (which
/// is the only place tokens get charged). [maxConcurrentPartials] bounds the
/// number of in-flight (from, fragId) reassemblies; [maxBufferedBytes] bounds
/// the total bytes buffered across all of them. Both are checked only when a
/// NEW partial would be created (the first fragment of a fresh fragId) — if
/// the cap would be exceeded, that fragment is dropped and no slot is
/// allocated for it. Once a partial has been admitted, its later fragments
/// are never rejected by these caps: an in-progress, already-buffered
/// reassembly is never aborted mid-flight (that would just strand its bytes
/// until the timeout anyway, with nothing gained) — it can only be evicted
/// by the existing timeout prune. This bounds how much NEW memory an
/// attacker can commit, while letting legitimate in-flight fragmented
/// packets (e.g. a file chunk) run to completion even if the global total
/// climbs past the cap while they do.
class Reassembler {
  final Duration timeout;
  final int maxConcurrentPartials;
  final int maxBufferedBytes;
  final DateTime Function() _clock;
  final Map<String, _Partial> _partials = {};
  int _totalBufferedBytes = 0;

  Reassembler({
    this.timeout = const Duration(seconds: 30),
    this.maxConcurrentPartials = 256,
    this.maxBufferedBytes = 8 * 1024 * 1024,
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
    for (final entry in _partials.entries.toList()) {
      if (now.difference(entry.value.startedAt) > timeout) {
        _totalBufferedBytes -= entry.value.bufferedBytes;
        _partials.remove(entry.key);
      }
    }

    final key = '$from/$fragIdHex';
    final chunk =
        Uint8List.fromList(frame.sublist(LinkFramer.fragmentHeaderLength));
    var partial = _partials[key];
    if (partial == null) {
      // First fragment of a new fragId: enforce both caps before allocating
      // a new reassembly slot. Silently drop (mirrors token-bucket denial)
      // rather than throw — a capacity limit isn't a malformed frame. Once a
      // partial has been admitted here, its later fragments are never
      // rejected by these caps — only the timeout prune can evict it — so a
      // legitimate in-flight fragmented packet is never stuck partway
      // through by a cap that was fine at admission time but crossed later
      // by unrelated partials' growth.
      if (_partials.length >= maxConcurrentPartials) return null;
      if (_totalBufferedBytes + chunk.length > maxBufferedBytes) return null;
      partial = _Partial(count, now);
      _partials[key] = partial;
    } else if (partial.count != count) {
      _totalBufferedBytes -= partial.bufferedBytes;
      _partials.remove(key);
      throw PacketFormatException('fragment count mismatch');
    }

    final previous = partial.chunks[index];
    final deltaBytes = chunk.length - (previous?.length ?? 0);
    partial.chunks[index] = chunk;
    partial.bufferedBytes += deltaBytes;
    _totalBufferedBytes += deltaBytes;
    if (partial.chunks.length < count) return null;

    _totalBufferedBytes -= partial.bufferedBytes;
    _partials.remove(key);
    final out = BytesBuilder();
    for (var i = 0; i < count; i++) {
      out.add(partial.chunks[i]!);
    }
    return out.toBytes();
  }
}
