import 'dart:async';
import 'dart:typed_data';

import '../core/transport/transport.dart';

/// A [Transport] with no peers, ever.
///
/// `transportProvider` (see `lib/app/providers.dart`) needs a concrete
/// [Transport] to construct a `MeshRouter` — but the real BLE transport
/// (`BleTransport`, over `bluetooth_low_energy`, dual central+peripheral
/// role, custom GATT service, MTU negotiation) is Phase 2b work that needs
/// Android hardware to validate and does not exist yet.
///
/// This class is the placeholder the app runs on until then: identity
/// loading, the database, and the mesh router/chat service all start up
/// normally, but nothing is ever discovered or connected, so nothing is
/// ever sent or received over the air.
/// - [peerEvents]/[inbound] are empty broadcast streams (no peer ever
///   connects, so nothing is ever emitted).
/// - [connectedPeers] is always empty.
/// - [send] always throws [StateError] — matching [Transport.send]'s
///   documented contract for "peer not connected", since with
///   [NullTransport] no peer is ever connected.
/// - [mtuFor] returns a constant MTU (512, matching the value
///   `InMemoryNetwork` uses in tests) since there is no real link to
///   negotiate one with.
/// - [start]/[stop] are no-ops (beyond closing the stream controllers on
///   [stop], mirroring `InMemoryTransport`'s teardown).
///
/// Replace with `BleTransport` in Phase 2b; no other code needs to change,
/// since every consumer (`MeshRouter`, tests, this provider file) depends
/// only on the [Transport] interface.
class NullTransport implements Transport {
  final _peerEvents = StreamController<PeerEvent>.broadcast();
  final _inbound = StreamController<InboundFrame>.broadcast();

  static const _mtu = 512;

  @override
  Stream<PeerEvent> get peerEvents => _peerEvents.stream;

  @override
  Stream<InboundFrame> get inbound => _inbound.stream;

  @override
  Set<PeerId> get connectedPeers => const <PeerId>{};

  @override
  Future<void> send(PeerId peer, Uint8List frame) async {
    throw StateError('NullTransport has no peers; cannot send to $peer');
  }

  @override
  int mtuFor(PeerId peer) => _mtu;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {
    await _peerEvents.close();
    await _inbound.close();
  }
}
