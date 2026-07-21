import 'dart:typed_data';

/// Transport-level peer address (BLE address, RFCOMM MAC, node name in tests).
typedef PeerId = String;

class PeerEvent {
  final PeerId peer;
  final bool connected;
  const PeerEvent(this.peer, {required this.connected});
}

class InboundFrame {
  final PeerId from;
  final Uint8List bytes;
  const InboundFrame(this.from, this.bytes);
}

/// A duplex frame pipe to directly connected peers (spec §4).
/// Implementations: InMemoryNetwork (tests, P1), BLE (P2), RFCOMM (P3).
abstract class Transport {
  Stream<PeerEvent> get peerEvents;
  Stream<InboundFrame> get inbound;
  Set<PeerId> get connectedPeers;

  /// Throws [StateError] if [peer] is not currently connected.
  Future<void> send(PeerId peer, Uint8List frame);

  int mtuFor(PeerId peer);
  Future<void> start();
  Future<void> stop();
}
