import 'dart:async';
import 'dart:typed_data';

import 'package:bluetooth_chat/core/transport/transport.dart';

export 'package:bluetooth_chat/core/transport/transport.dart';

/// Simulated multi-node network for mesh tests (spec §14.2).
/// Topology is explicit: only linked nodes can exchange frames.
class InMemoryNetwork {
  final Map<String, InMemoryTransport> _nodes = {};
  int mtu = 512;

  InMemoryTransport node(String name) =>
      _nodes.putIfAbsent(name, () => InMemoryTransport._(name, this));

  void link(String a, String b) {
    _nodes[a]!._connect(b);
    _nodes[b]!._connect(a);
  }

  void unlink(String a, String b) {
    _nodes[a]!._disconnect(b);
    _nodes[b]!._disconnect(a);
  }

  void _deliver(String from, String to, Uint8List frame) {
    final target = _nodes[to];
    if (target == null) return;
    scheduleMicrotask(() {
      if (target._peers.contains(from)) {
        target._inbound.add(InboundFrame(from, frame));
      }
    });
  }
}

class InMemoryTransport implements Transport {
  final String name;
  final InMemoryNetwork _net;
  final Set<PeerId> _peers = {};
  final _events = StreamController<PeerEvent>.broadcast(sync: false);
  final _inbound = StreamController<InboundFrame>.broadcast(sync: false);

  InMemoryTransport._(this.name, this._net);

  void _connect(String peer) {
    if (_peers.add(peer)) {
      _events.add(PeerEvent(peer, connected: true));
    }
  }

  void _disconnect(String peer) {
    if (_peers.remove(peer)) {
      _events.add(PeerEvent(peer, connected: false));
    }
  }

  @override
  Stream<PeerEvent> get peerEvents => _events.stream;

  @override
  Stream<InboundFrame> get inbound => _inbound.stream;

  @override
  Set<PeerId> get connectedPeers => Set.unmodifiable(_peers);

  @override
  Future<void> send(PeerId peer, Uint8List frame) async {
    if (!_peers.contains(peer)) {
      throw StateError('$name is not connected to $peer');
    }
    _net._deliver(name, peer, frame);
  }

  @override
  int mtuFor(PeerId peer) => _net.mtu;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {
    for (final p in List.of(_peers)) {
      _net.unlink(name, p); // symmetric: notifies BOTH sides
    }
    await _events.close();
    await _inbound.close();
  }
}
