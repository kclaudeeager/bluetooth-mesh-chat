import 'dart:async';
import 'dart:typed_data';

import 'package:bluetooth_chat/core/transport/transport.dart';

export 'package:bluetooth_chat/core/transport/transport.dart';

/// Simulated multi-node network for mesh tests (spec §14.2).
/// Topology is explicit: only linked nodes can exchange frames.
class InMemoryNetwork {
  final Map<String, InMemoryTransport> _nodes = {};
  int mtu = 512;

  // Deterministic frame loss for a single directed link (see `dropAfter`),
  // keyed "from->to". A present entry counts down: each frame sent on that
  // directed link decrements it, and once it reaches zero every subsequent
  // frame on that link is silently discarded (as if it never arrived) until
  // the entry is cleared. No entry (the common case) means "never drop".
  final Map<String, int> _allowRemaining = {};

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

  /// From now on, allow exactly [allowCount] more frames through on the
  /// directed link `from -> to`, then silently drop every frame after that
  /// (simulating a link that goes lossy mid-stream, independent of the real
  /// per-peer rate limiter). Counts raw link frames (post-fragmentation), not
  /// logical packets — fine for tests that keep payloads within one MTU so
  /// each packet is exactly one frame. Call [clearDrop] to stop dropping.
  void dropAfter(String from, String to, int allowCount) {
    _allowRemaining['$from->$to'] = allowCount;
  }

  /// Stops dropping frames on the directed link `from -> to` (a no-op if
  /// nothing was being dropped).
  void clearDrop(String from, String to) {
    _allowRemaining.remove('$from->$to');
  }

  void _deliver(String from, String to, Uint8List frame) {
    final target = _nodes[to];
    if (target == null) return;
    final key = '$from->$to';
    final remaining = _allowRemaining[key];
    if (remaining != null) {
      if (remaining <= 0) return; // link is lossy now; drop this frame
      _allowRemaining[key] = remaining - 1;
    }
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
