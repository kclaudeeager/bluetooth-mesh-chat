import 'dart:async';
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

import '../../core/transport/transport.dart';
import 'ble_constants.dart';
import 'ble_peer.dart';

/// A [Transport] implemented over the `bluetooth_low_energy` plugin,
/// operating in BOTH the central and peripheral BLE roles at once.
///
/// ## Why dual role
/// Mesh chat requires every phone to be simultaneously discoverable
/// (peripheral: advertise a GATT service) AND able to discover others
/// (central: scan + connect) — otherwise two nodes running the same "only
/// scans" or "only advertises" role could never find each other, and a
/// three-node relay (A talks to C via B) would be impossible. So a single
/// [BleTransport] instance runs a [CentralManager] and a [PeripheralManager]
/// side by side.
///
/// ## Custom GATT service and the TX/RX framing convention
/// Every node publishes one custom GATT service ([BleConstants.serviceUuid])
/// with two characteristics, defined once in [BleConstants]:
///
///  - **TX** ([BleConstants.txCharacteristicUuid], write/write-without-
///    response): a remote central WRITES frames here. This node (acting as
///    peripheral/GATT server) receives them via
///    [PeripheralManager.characteristicWriteRequested].
///  - **RX** ([BleConstants.rxCharacteristicUuid], notify): this node
///    (acting as peripheral/GATT server) NOTIFIES frames on this
///    characteristic to whichever centrals have subscribed. A remote
///    central receives them via [CentralManager.characteristicNotified]
///    after calling [CentralManager.setCharacteristicNotifyState].
///
/// Because *every* node runs both roles, "TX" and "RX" always refer to a
/// single node's own GATT server, not to a fixed pair of nodes. A link
/// between node A and node B is therefore made of two independent BLE-level
/// operations depending on who connected to whom:
///
///  - If A discovered/connected to B (A = central, B = peripheral): A sends
///    to B by writing B's TX characteristic; A receives from B via
///    notifications on B's RX characteristic (after subscribing).
///  - If B discovered/connected to A instead (B = central, A = peripheral):
///    the same rules apply with A and B swapped — B writes A's TX char, and
///    A notifies B on A's RX char.
///
/// In other words: **you always write the far side's TX characteristic to
/// send, and you always notify your own RX characteristic to send** — the
/// specific operation used for a given peer depends on which one of the two
/// possible roles that particular link was established in, not on which
/// node "started" the conversation at the app layer.
///
/// ## Known dual-role race (documented, not fully solved here)
/// Two nodes can discover each other at roughly the same time and each try
/// to become the central for the other, briefly producing two independent
/// physical links for the same logical peer. This class mitigates the
/// common case cheaply: before initiating a central-role connection to a
/// newly-discovered peripheral, it skips the attempt if that peer is
/// already connected to us in the peripheral role (see [_onDiscovered]).
/// This narrows but does not eliminate the race (there is no cross-node
/// tie-breaking handshake). If duplicate links are observed in device
/// testing, the mesh-level dedup (`DedupCache`) still prevents duplicate
/// message delivery, but a proper fix would add an explicit role
/// arbitration (e.g. "the peer with the lexicographically smaller
/// UUID is always central").
///
/// ## Out-of-order connect/disconnect
/// GATT setup ([_setUpCentralLink]: discover services, find TX/RX
/// characteristics, subscribe to RX) is asynchronous and can still be in
/// flight when a disconnect arrives for the same peer. `_centralConnecting`
/// doubles as an in-flight marker for this: a disconnect clears it, and
/// [_setUpCentralLink] checks it's still present right before declaring the
/// peer connected, so a late-arriving success after an intervening
/// disconnect is discarded instead of resurrecting a dead link.
///
/// ## MTU
/// [mtuFor] must be synchronous per the [Transport] contract, but the
/// plugin's own MTU queries ([CentralManager.getMaximumWriteLength],
/// [PeripheralManager.getMaximumNotifyLength]) are asynchronous. So this
/// class caches the last known negotiated ATT payload size per peer
/// (refreshed right after a link becomes usable) and [mtuFor] just reads
/// that cache, falling back to [_defaultMtu] (20 bytes — the minimum ATT
/// payload for the default 23-byte ATT MTU) if no value has been cached
/// yet (e.g. queried before the async refresh completes, or on a platform/
/// plugin quirk where the query fails).
///
/// ## Reliance on Phase 1's `LinkFramer`
/// `MeshRouter` (Phase 1) already calls `LinkFramer.frame(packetBytes,
/// transport.mtuFor(peer))` and sends each resulting fragment through
/// [send] individually — so by the time [send] is called, `frame` is
/// already sized to fit in a single GATT write/notification. This class
/// therefore does NOT do its own chunking; each [send] is one
/// [CentralManager.writeCharacteristic] or
/// [PeripheralManager.notifyCharacteristic] call. If `mtuFor` under- or
/// over-reports the true negotiated size, that's a framing-layer concern,
/// not something this class compensates for.
///
/// ## What is and isn't verified
/// This class is glue over three plugin managers and cannot be exercised
/// without a real BLE radio (no emulator provides one). It has NOT been
/// run against real hardware. See `.superpowers/sdd/task-2-report.md` for
/// the full device-test checklist. The parts that don't touch the radio —
/// [BleConstants], [BlePeer] — are unit-tested; this class is not.
class BleTransport implements Transport {
  BleTransport({CentralManager? centralManager, PeripheralManager? peripheralManager})
    : _central = centralManager ?? CentralManager(),
      _peripheral = peripheralManager ?? PeripheralManager();

  /// Fallback ATT payload size (bytes) used by [mtuFor] until a real value
  /// has been queried from the plugin for that peer. 20 is the maximum
  /// application payload of the default (unnegotiated) 23-byte ATT MTU
  /// (23 - 3 bytes of ATT header), i.e. the safest assumption.
  static const int _defaultMtu = 20;

  final CentralManager _central;
  final PeripheralManager _peripheral;

  final _peerEventsController = StreamController<PeerEvent>.broadcast();
  final _inboundController = StreamController<InboundFrame>.broadcast();
  final List<StreamSubscription<Object?>> _subscriptions = [];

  // --- Central-role bookkeeping: peers we discovered and connected to ---
  // (they are the GATT server / peripheral for this link).
  final Map<PeerId, Peripheral> _centralPeers = {};
  final Map<PeerId, GATTCharacteristic> _centralTxCharacteristics = {};
  final Set<PeerId> _centralConnecting = {};

  // --- Peripheral-role bookkeeping: centrals that connected to us and ---
  // subscribed to our RX characteristic.
  final Map<PeerId, Central> _peripheralPeers = {};

  // Our own GATT characteristics, set once in [_registerGattService].
  GATTCharacteristic? _ownRxCharacteristic;

  // Cached negotiated ATT payload size per connected peer, either role.
  final Map<PeerId, int> _mtuByPeer = {};

  bool _started = false;

  @override
  Stream<PeerEvent> get peerEvents => _peerEventsController.stream;

  @override
  Stream<InboundFrame> get inbound => _inboundController.stream;

  @override
  Set<PeerId> get connectedPeers => <PeerId>{
    ..._centralPeers.keys,
    ..._peripheralPeers.keys,
  };

  @override
  Future<void> send(PeerId peer, Uint8List frame) async {
    final peripheral = _centralPeers[peer];
    if (peripheral != null) {
      final txCharacteristic = _centralTxCharacteristics[peer];
      if (txCharacteristic == null) {
        // Should not happen: both maps are always written together.
        throw StateError('BleTransport: no TX characteristic cached for $peer');
      }
      await _central.writeCharacteristic(
        peripheral,
        txCharacteristic,
        value: frame,
        type: GATTCharacteristicWriteType.withResponse,
      );
      return;
    }

    final central = _peripheralPeers[peer];
    if (central != null) {
      final rxCharacteristic = _ownRxCharacteristic;
      if (rxCharacteristic == null) {
        throw StateError('BleTransport: not started (no RX characteristic)');
      }
      await _peripheral.notifyCharacteristic(
        central,
        rxCharacteristic,
        value: frame,
      );
      return;
    }

    throw StateError('BleTransport: $peer is not connected');
  }

  @override
  int mtuFor(PeerId peer) => _mtuByPeer[peer] ?? _defaultMtu;

  @override
  Future<void> start() async {
    if (_started) return;
    _started = true;

    _subscriptions.addAll([
      _central.discovered.listen(_onDiscovered),
      _central.connectionStateChanged.listen(_onCentralConnectionStateChanged),
      _central.characteristicNotified.listen(_onCharacteristicNotified),
      _peripheral.connectionStateChanged.listen(
        _onPeripheralConnectionStateChanged,
      ),
      _peripheral.characteristicWriteRequested.listen(
        _onCharacteristicWriteRequested,
      ),
      _peripheral.characteristicNotifyStateChanged.listen(
        _onNotifyStateChanged,
      ),
    ]);

    await _registerGattService();
    await _peripheral.startAdvertising(
      Advertisement(serviceUUIDs: [BleConstants.serviceUuid]),
    );
    await _central.startDiscovery(serviceUUIDs: [BleConstants.serviceUuid]);
  }

  @override
  Future<void> stop() async {
    _started = false;

    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();

    await _guarded(_central.stopDiscovery);
    await _guarded(_peripheral.stopAdvertising);
    for (final peripheral in List.of(_centralPeers.values)) {
      await _guarded(() => _central.disconnect(peripheral));
    }
    await _guarded(_peripheral.removeAllServices);

    _centralPeers.clear();
    _centralTxCharacteristics.clear();
    _centralConnecting.clear();
    _peripheralPeers.clear();
    _mtuByPeer.clear();
    _ownRxCharacteristic = null;

    await _peerEventsController.close();
    await _inboundController.close();
  }

  /// Runs [action], swallowing errors. Used during [stop] so that a plugin
  /// call failing on a peer/manager that's already torn down doesn't
  /// prevent the rest of teardown from running.
  Future<void> _guarded(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Best-effort teardown; nothing useful to do with the error here.
    }
  }

  // ---------------------------------------------------------------------
  // Peripheral role: publish the service, react to writes/subscriptions.
  // ---------------------------------------------------------------------

  Future<void> _registerGattService() async {
    await _peripheral.removeAllServices();
    final txCharacteristic = GATTCharacteristic.mutable(
      uuid: BleConstants.txCharacteristicUuid,
      properties: [
        GATTCharacteristicProperty.write,
        GATTCharacteristicProperty.writeWithoutResponse,
      ],
      permissions: [GATTCharacteristicPermission.write],
      descriptors: [],
    );
    final rxCharacteristic = GATTCharacteristic.mutable(
      uuid: BleConstants.rxCharacteristicUuid,
      properties: [GATTCharacteristicProperty.notify],
      permissions: [GATTCharacteristicPermission.read],
      descriptors: [],
    );
    _ownRxCharacteristic = rxCharacteristic;
    final service = GATTService(
      uuid: BleConstants.serviceUuid,
      isPrimary: true,
      includedServices: const [],
      characteristics: [txCharacteristic, rxCharacteristic],
    );
    await _peripheral.addService(service);
  }

  void _onCharacteristicWriteRequested(
    GATTCharacteristicWriteRequestedEventArgs args,
  ) {
    if (args.characteristic.uuid == BleConstants.txCharacteristicUuid) {
      final peerId = BlePeer.idOf(args.central);
      _inboundController.add(InboundFrame(peerId, args.request.value));
    }
    // Always respond: a no-op for writes-without-response (the plugin
    // checks GATTWriteRequest.responseNeeded internally), required for
    // writes-with-response.
    unawaited(_peripheral.respondWriteRequest(args.request));
  }

  void _onNotifyStateChanged(
    GATTCharacteristicNotifyStateChangedEventArgs args,
  ) {
    if (args.characteristic.uuid != BleConstants.rxCharacteristicUuid) return;
    final peerId = BlePeer.idOf(args.central);
    if (args.state) {
      _peripheralPeers[peerId] = args.central;
      unawaited(_refreshPeripheralMtu(args.central, peerId));
      _peerEventsController.add(PeerEvent(peerId, connected: true));
    } else if (_peripheralPeers.remove(peerId) != null) {
      _peerEventsController.add(PeerEvent(peerId, connected: false));
    }
  }

  void _onPeripheralConnectionStateChanged(
    CentralConnectionStateChangedEventArgs args,
  ) {
    if (args.state == ConnectionState.connected) return;
    // Disconnected: if this central had subscribed (and so was reported as
    // connected), tell the router. If it never subscribed, it was never
    // added, so there's nothing to report.
    final peerId = BlePeer.idOf(args.central);
    if (_peripheralPeers.remove(peerId) != null) {
      _peerEventsController.add(PeerEvent(peerId, connected: false));
    }
  }

  Future<void> _refreshPeripheralMtu(Central central, PeerId peerId) async {
    try {
      final length = await _peripheral.getMaximumNotifyLength(central);
      _mtuByPeer[peerId] = length;
    } catch (_) {
      // Leave the cached/default value in place.
    }
  }

  // ---------------------------------------------------------------------
  // Central role: scan, connect, discover GATT, subscribe, react.
  // ---------------------------------------------------------------------

  void _onDiscovered(DiscoveredEventArgs args) {
    final peerId = BlePeer.idOf(args.peripheral);
    if (_centralPeers.containsKey(peerId) ||
        _centralConnecting.contains(peerId)) {
      return;
    }
    if (_peripheralPeers.containsKey(peerId)) {
      // Already linked to this peer with us as the peripheral; skip the
      // reverse-direction connection attempt (see class doc, "dual-role
      // race").
      return;
    }
    _centralConnecting.add(peerId);
    unawaited(_connect(args.peripheral, peerId));
  }

  Future<void> _connect(Peripheral peripheral, PeerId peerId) async {
    try {
      await _central.connect(peripheral);
      // Completion (or failure) of the actual link is reported
      // asynchronously via connectionStateChanged, handled below.
    } catch (_) {
      _centralConnecting.remove(peerId);
    }
  }

  void _onCentralConnectionStateChanged(
    PeripheralConnectionStateChangedEventArgs args,
  ) {
    final peerId = BlePeer.idOf(args.peripheral);
    if (args.state == ConnectionState.connected) {
      if (_centralPeers.containsKey(peerId)) return; // already fully linked
      unawaited(_setUpCentralLink(args.peripheral, peerId));
      return;
    }
    // Disconnected.
    _centralConnecting.remove(peerId);
    _centralTxCharacteristics.remove(peerId);
    _mtuByPeer.remove(peerId);
    if (_centralPeers.remove(peerId) != null) {
      _peerEventsController.add(PeerEvent(peerId, connected: false));
    }
  }

  /// Discovers the peer's GATT service/characteristics, subscribes to its
  /// RX characteristic, and — only once all of that succeeds — marks the
  /// peer as connected. If any step fails (peer doesn't run this app's
  /// service, GATT discovery times out, etc.) the link is disconnected
  /// rather than left half set-up.
  Future<void> _setUpCentralLink(Peripheral peripheral, PeerId peerId) async {
    try {
      final services = await _central.discoverGATT(peripheral);
      final service = services.firstWhere(
        (s) => s.uuid == BleConstants.serviceUuid,
        orElse: () => throw StateError('peer has no mesh chat service'),
      );
      final txCharacteristic = service.characteristics.firstWhere(
        (c) => c.uuid == BleConstants.txCharacteristicUuid,
        orElse: () => throw StateError('peer service missing TX characteristic'),
      );
      final rxCharacteristic = service.characteristics.firstWhere(
        (c) => c.uuid == BleConstants.rxCharacteristicUuid,
        orElse: () => throw StateError('peer service missing RX characteristic'),
      );
      await _central.setCharacteristicNotifyState(
        peripheral,
        rxCharacteristic,
        state: true,
      );

      if (!_centralConnecting.contains(peerId)) {
        // A disconnect arrived (and cleared _centralConnecting) while this
        // GATT setup was still in flight; abandon rather than reporting a
        // peer that already went away.
        return;
      }
      _centralTxCharacteristics[peerId] = txCharacteristic;
      _centralPeers[peerId] = peripheral;
      _centralConnecting.remove(peerId);
      unawaited(_refreshCentralMtu(peripheral, peerId));
      _peerEventsController.add(PeerEvent(peerId, connected: true));
    } catch (_) {
      _centralConnecting.remove(peerId);
      await _guarded(() => _central.disconnect(peripheral));
    }
  }

  Future<void> _refreshCentralMtu(Peripheral peripheral, PeerId peerId) async {
    try {
      final length = await _central.getMaximumWriteLength(
        peripheral,
        type: GATTCharacteristicWriteType.withResponse,
      );
      _mtuByPeer[peerId] = length;
    } catch (_) {
      // Leave the cached/default value in place.
    }
  }

  void _onCharacteristicNotified(GATTCharacteristicNotifiedEventArgs args) {
    if (args.characteristic.uuid != BleConstants.rxCharacteristicUuid) return;
    final peerId = BlePeer.idOf(args.peripheral);
    if (!_centralPeers.containsKey(peerId)) return;
    _inboundController.add(InboundFrame(peerId, args.value));
  }
}
