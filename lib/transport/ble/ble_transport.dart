import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

import '../../core/protocol/fragmenter.dart' show LinkFramer;
import '../../core/protocol/packet.dart' show PacketType;
import '../../core/transport/transport.dart';
import 'ble_constants.dart';
import 'ble_log.dart';
import 'ble_peer.dart';

/// Log name every diagnostic call in this file uses (`developer.log(...,
/// name: _logName)`, via the [BleTransport._log] helper), so the user can
/// filter Xcode's console (Window -> Devices and Simulators -> Open
/// Console) or Console.app for "BLE" and capture exactly (and only) this
/// transport's activity.
///
/// In practice `developer.log` output does not surface at all when the app
/// is launched from Xcode (it only shows up for `flutter run`/`flutter
/// attach`), so [BleTransport._log] ALSO appends every line to
/// [BleLogSink.instance], which backs the on-screen "Bluetooth diagnostics"
/// screen (`lib/ui/diagnostics/ble_diagnostics_screen.dart`) -- the
/// reliable way to read this transport's trace directly on-device.
const String _logName = 'BLE';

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
///
/// ## Gating on `poweredOn` (iOS: "Bluetooth never granted" fix)
/// On iOS, `CBCentralManager`/`CBPeripheralManager` both start in the
/// [BluetoothLowEnergyState.unknown] state and only reach
/// [BluetoothLowEnergyState.poweredOn] once CoreBluetooth has resolved
/// authorization — and the *first* real scan/advertise call is what
/// actually triggers the system permission prompt. [start] therefore waits
/// (via [_waitForPoweredOn], subscribing to each manager's `stateChanged`)
/// for BOTH [_central] and [_peripheral] to reach `poweredOn` before
/// calling [_registerGattService]/`startAdvertising`/`startDiscovery`.
/// Calling those before `poweredOn` is exactly the bug this fixes: on iOS
/// they silently no-op (or throw) pre-authorization, the permission prompt
/// never fires, discovery never starts, and the transport hangs until
/// `_ResilientTransport`'s 8s timeout gives up — which looks identical to
/// "Bluetooth never granted, nothing scans" on the device. A terminal
/// negative state reached either up front or via `stateChanged`
/// ([BluetoothLowEnergyState.unauthorized], `.poweredOff`, `.unsupported`)
/// makes [start] fail fast (throw) instead of hanging, so
/// `_ResilientTransport` can mark the transport unavailable promptly rather
/// than waiting out the full timeout.
///
/// ## Diagnostics
/// Every meaningful step and state transition is logged via [_log], which
/// both calls `developer.log(..., name: 'BLE')` (see [_logName] — filter
/// Xcode's device console, or Console.app, for "BLE" to get a readable
/// trace of what the radio is doing on a real device) AND appends the same
/// line to [BleLogSink.instance] so it is visible on the in-app Bluetooth
/// diagnostics screen even when `developer.log` output itself is not
/// observable (e.g. launching from Xcode). [state]/[stateChanged] expose
/// the central manager's live [BluetoothLowEnergyState] for the UI to show
/// a status banner without duplicating this logging.
class BleTransport implements Transport {
  BleTransport({CentralManager? centralManager, PeripheralManager? peripheralManager})
    : _central = centralManager ?? CentralManager(),
      _peripheral = peripheralManager ?? PeripheralManager() {
    _log(
      '[init] CentralManager created (state=${_central.state}); '
      'PeripheralManager created (state=${_peripheral.state})',
    );
  }

  /// Logs [message] via `developer.log(..., name: _logName)` AND appends
  /// the identical line to [BleLogSink.instance] (see that class's doc, and
  /// this class's "Diagnostics" section) -- the single place every other
  /// method in this class logs through, so the two sinks can never fall out
  /// of sync with each other.
  void _log(String message, {Object? error, StackTrace? stackTrace}) {
    developer.log(
      message,
      name: _logName,
      error: error,
      stackTrace: stackTrace,
    );
    BleLogSink.instance.add(message);
  }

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

  // Per-peer send queue: serializes GATT writes so that concurrent callers
  // (e.g. file-transfer chunk loop + a DM send) never overlap a write to the
  // same characteristic.  Without this, two `await transport.send(peer, …)`
  // calls can race inside the BLE stack — the second GATT write can collide
  // with or starve the first, silently dropping frames and stalling a file
  // transfer mid-chunk (F7a).
  final Map<PeerId, Future<void>> _sendQueues = {};

  bool _started = false;

  /// The central manager's current [BluetoothLowEnergyState] (permission +
  /// radio power). This is a plain synchronous read of the plugin's cached
  /// value — it does not itself trigger a permission prompt.
  ///
  /// Read via the central manager specifically (rather than a merge of
  /// both managers) because it's the simpler, single source of truth the
  /// UI needs to answer "is Bluetooth usable at all right now" — see
  /// [stateChanged] for the reactive stream this getter's snapshot is
  /// consistent with, and [_waitForPoweredOn] for why [start] additionally
  /// checks the peripheral manager's own state before advertising.
  BluetoothLowEnergyState get state => _central.state;

  /// Emits every change to the central manager's [state] (e.g. `unknown` ->
  /// `poweredOn`, or `poweredOn` -> `poweredOff` if the user turns
  /// Bluetooth off while the app is running). Intended for the UI's
  /// Bluetooth status banner (see `lib/app/providers.dart`'s
  /// `bleRadioStateProvider`) rather than for internal use — [start] uses
  /// [_waitForPoweredOn] directly instead, since that also needs to inspect
  /// terminal failure states and cancel its subscription once resolved.
  Stream<BluetoothLowEnergyState> get stateChanged =>
      _central.stateChanged.map((args) => args.state);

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
    // Serialize per-peer: chain onto any in-flight GATT write to the same
    // peer so only one write/notification is ever in the BLE stack at a
    // time.  Without this, a concurrent DM send can interleave with a
    // file-transfer chunk write, causing the BLE stack to drop or corrupt
    // one of them (F7a).
    final previous = _sendQueues[peer];
    final completer = Completer<void>();
    _sendQueues[peer] = completer.future;

    if (previous != null) {
      try {
        await previous;
      } catch (_) {
        // Previous send failed — continue with this one anyway.
      }
    }

    try {
      _logIfAnnounce(peer, frame, 'sent to');
      final peripheral = _centralPeers[peer];
      if (peripheral != null) {
        final txCharacteristic = _centralTxCharacteristics[peer];
        if (txCharacteristic == null) {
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
    } catch (e, st) {
      _log(
        '[send] failed to send ${frame.length} bytes to $peer: $e',
        error: e,
        stackTrace: st,
      );
      rethrow;
    } finally {
      completer.complete();
    }
  }

  /// The minimum MTU `LinkFramer.frame` can frame with (it needs room for
  /// its fragment header; see `LinkFramer.frame`, which throws below 32).
  /// Any peer whose reported/negotiated write length is below this — most
  /// commonly the 20-byte pre-negotiation ATT floor — would otherwise crash
  /// the router's `announce`/`_sendTo` with an UNHANDLED `ArgumentError`
  /// (framing runs in the router, upstream of this transport's send
  /// try/catch, so it isn't caught there). Clamping up trades that guaranteed
  /// crash for at worst a single recoverable write failure (caught + logged
  /// in [send]) on the vanishingly rare link that genuinely tops out at 20;
  /// between two modern iOS/Android devices the negotiated value is ~185–512,
  /// so the clamp is never actually hit once [_refreshCentralMtu]/
  /// [_refreshPeripheralMtu] have run (which now happens BEFORE the peer is
  /// reported connected).
  static const int _minFramableMtu = 32;

  @override
  int mtuFor(PeerId peer) {
    final mtu = _mtuByPeer[peer] ?? _defaultMtu;
    return mtu < _minFramableMtu ? _minFramableMtu : mtu;
  }

  @override
  Future<void> start() async {
    _log('[start] entered');
    // Logged once up front so a device log trace can confirm both roles
    // (this device's advertise/GATT-server side, and whatever it scans
    // for on the central side) agree on the same UUIDs — a mismatch here
    // (e.g. a stale build on one device) would explain "both radios
    // authorized, neither finds the other" just as well as a poweredOn
    // gating bug would.
    _log(
      '[start] service uuid=${BleConstants.serviceUuidString} '
      'tx(write)=${BleConstants.txCharacteristicUuidString} '
      'rx(notify)=${BleConstants.rxCharacteristicUuidString}',
    );
    if (_started) {
      _log('[start] already started; no-op');
      return;
    }
    _started = true;

    // Everything from subscription registration through the poweredOn gate
    // runs inside this try so that a throw ANYWHERE in startup lands a
    // visible `[start] aborting` line on the in-app diagnostics panel
    // (with the exception + stack). Registering the manager event
    // subscriptions used to sit OUTSIDE the try: if any stream getter or
    // `.listen` threw there, start() failed silently — the device log
    // dead-ended right after the UUID line with no clue why. The
    // fine-grained `[start] ...` markers below pinpoint exactly which step
    // stalls on the next device capture.
    try {
      _log('[start] registering event subscriptions');
      _subscriptions.add(_central.discovered.listen(_onDiscovered));
      _subscriptions.add(
        _central.connectionStateChanged.listen(
          _onCentralConnectionStateChanged,
        ),
      );
      _subscriptions.add(
        _central.characteristicNotified.listen(_onCharacteristicNotified),
      );
      _subscriptions.add(
        _peripheral.characteristicWriteRequested.listen(
          _onCharacteristicWriteRequested,
        ),
      );
      _subscriptions.add(
        _peripheral.characteristicNotifyStateChanged.listen(
          _onNotifyStateChanged,
        ),
      );
      // PeripheralManager.connectionStateChanged is UNIMPLEMENTED on Darwin
      // (iOS/macOS): the plugin throws UnsupportedError the moment this
      // stream is accessed (bluetooth_low_energy_darwin
      // peripheral_manager_impl.dart — CBPeripheralManager exposes no
      // per-central connection state). This single unguarded access WAS the
      // "authorized on both devices but neither ever discovers" bug: it threw
      // during startup and aborted start() before any advertise/scan, so iOS
      // never actually ran the transport. On iOS the peripheral learns a
      // central connected/disconnected from characteristicNotifyStateChanged
      // (didSubscribe/didUnsubscribe — fired on ungraceful disconnect too,
      // handled in _onNotifyStateChanged), so skipping this stream there
      // loses nothing. Guard it per-stream so an unsupported platform
      // degrades gracefully instead of taking down all of start(); Android,
      // where the stream IS supported, still gets the extra disconnect
      // signal.
      try {
        _subscriptions.add(
          _peripheral.connectionStateChanged.listen(
            _onPeripheralConnectionStateChanged,
          ),
        );
        _log('[start] peripheral.connectionStateChanged subscribed');
      } on UnsupportedError catch (e) {
        _log(
          '[start] peripheral.connectionStateChanged unsupported on this '
          'platform ($e) — relying on notify subscribe/unsubscribe for '
          'peripheral-side peer connect/disconnect',
        );
      }
      _log('[start] event subscriptions registered');

      // Wait for BOTH managers to reach poweredOn before scan/advertise (see
      // class doc, "Gating on poweredOn"). CRITICAL: do NOT hard-abort when
      // this is slow. The plugin creates the CBManagers lazily and they sit at
      // `unknown` until iOS resolves Bluetooth AUTHORIZATION — on a fresh
      // install that only happens once the user answers the permission prompt,
      // which can be well after launch. A hard timeout here previously aborted
      // the WHOLE transport at 12s, leaving it permanently dead even after the
      // user granted Bluetooth (the "device not in range" bug). Now we keep
      // waiting: `_waitForPoweredOn` still throws promptly for the genuinely
      // terminal states (poweredOff / unauthorized / unsupported), which DO
      // abort in the catch below; only `unknown` keeps waiting. The outer
      // `_ResilientTransport` timeout still lets the app reach Home meanwhile,
      // and once poweredOn arrives the scan/advertise below runs — the link
      // comes up with no app restart needed.
      _log('[start] entering poweredOn wait');
      final poweredOn = Future.wait([
        _waitForPoweredOn(_central, 'central'),
        _waitForPoweredOn(_peripheral, 'peripheral'),
      ]);
      // Diagnostic ONLY: log if poweredOn is slow, via a SEPARATE derived
      // future so a swallowed timeout here can never abort the real wait.
      unawaited(
        poweredOn.timeout(const Duration(seconds: 12)).then(
          (_) {},
          onError: (Object e) {
            if (e is TimeoutException) {
              _log(
                '[start] still waiting for poweredOn after 12s '
                '(central=${_central.state} peripheral=${_peripheral.state}) — '
                'Bluetooth may be off or its permission not yet granted; the '
                'transport will start automatically once it is authorized/on',
              );
            }
            // Terminal-state errors are logged + handled by `await poweredOn`.
          },
        ),
      );
      await poweredOn;
    } catch (e, st) {
      _log(
        '[start] aborting: startup failed before scan/advertise: $e',
        error: e,
        stackTrace: st,
      );
      _started = false;
      for (final subscription in _subscriptions) {
        await subscription.cancel();
      }
      _subscriptions.clear();
      rethrow;
    }

    // stop() may have run while we were waiting for poweredOn (the wait is now
    // unbounded for the `unknown` case). If so, don't bring the radio up.
    if (!_started) {
      _log('[start] stopped during poweredOn wait; skipping scan/advertise');
      return;
    }

    _log(
      '[start] both managers poweredOn; registering GATT service',
    );

    try {
      await _registerGattService();
      _log(
        '[start] GATT service added (uuid=${BleConstants.serviceUuidString})',
      );
      await _peripheral.startAdvertising(
        Advertisement(serviceUUIDs: [BleConstants.serviceUuid]),
      );
      _log(
        '[start] advertising started, advertising service uuid='
        '${BleConstants.serviceUuidString}',
      );
      await _central.startDiscovery(serviceUUIDs: [BleConstants.serviceUuid]);
      _log(
        '[start] scan (discovery) started, filtering for service uuid='
        '${BleConstants.serviceUuidString}',
      );
    } catch (e, st) {
      _log(
        '[start] error bringing up GATT service/advertising/discovery: $e',
        error: e,
        stackTrace: st,
      );
      rethrow;
    }
  }

  /// Waits for [manager] (either [_central] or [_peripheral], both
  /// implement [BluetoothLowEnergyManager]) to reach
  /// [BluetoothLowEnergyState.poweredOn], logging every state and
  /// transition under [tag] so a device log trace shows exactly which
  /// manager is stuck and in what state.
  ///
  /// Returns normally once `poweredOn` is observed (as the manager's
  /// current [state][BluetoothLowEnergyManager.state] or via its
  /// [BluetoothLowEnergyManager.stateChanged] stream). Throws immediately
  /// — does NOT hang — for any state that cannot resolve to `poweredOn` on
  /// its own: [BluetoothLowEnergyState.unauthorized] (permission denied),
  /// [BluetoothLowEnergyState.poweredOff] (Bluetooth turned off), and
  /// [BluetoothLowEnergyState.unsupported] (no BLE hardware). Only
  /// [BluetoothLowEnergyState.unknown] is treated as "keep waiting" — that
  /// is CoreBluetooth's transient startup state before it has determined
  /// authorization/power.
  ///
  /// [start] wraps calls to this in a try/catch and does not retry — by
  /// design (see `_ResilientTransport`'s doc in `lib/app/providers.dart`),
  /// so a `poweredOff`/`unauthorized` failure here surfaces promptly as
  /// "transport unavailable" rather than silently hanging for the full 8s
  /// composition-root timeout.
  Future<void> _waitForPoweredOn(
    BluetoothLowEnergyManager manager,
    String tag,
  ) async {
    final initial = manager.state;
    _log('[$tag] initial state=$initial');
    if (initial == BluetoothLowEnergyState.poweredOn) {
      _log('[$tag] already poweredOn');
      return;
    }
    _throwIfTerminal(tag, initial);

    _log('[$tag] waiting for poweredOn...');
    final completer = Completer<void>();
    late final StreamSubscription<BluetoothLowEnergyStateChangedEventArgs> sub;
    sub = manager.stateChanged.listen((args) {
      _log('[$tag] stateChanged -> ${args.state}');
      if (args.state == BluetoothLowEnergyState.poweredOn) {
        if (!completer.isCompleted) completer.complete();
        return;
      }
      try {
        _throwIfTerminal(tag, args.state);
      } catch (e) {
        if (!completer.isCompleted) completer.completeError(e);
      }
    });
    try {
      await completer.future;
    } finally {
      await sub.cancel();
    }
  }

  /// Throws a descriptive [StateError] (and logs it) if [state] is a
  /// terminal, non-recoverable-by-waiting state; otherwise returns
  /// normally (covers [BluetoothLowEnergyState.unknown] — keep waiting —
  /// and [BluetoothLowEnergyState.poweredOn] — already resolved by the
  /// caller before this is reached).
  void _throwIfTerminal(String tag, BluetoothLowEnergyState state) {
    switch (state) {
      case BluetoothLowEnergyState.unauthorized:
        _log(
          '[$tag] unauthorized — Bluetooth permission denied',
        );
        throw StateError('$tag: Bluetooth unauthorized (permission denied)');
      case BluetoothLowEnergyState.poweredOff:
        _log(
          '[$tag] poweredOff — Bluetooth is turned off',
        );
        throw StateError('$tag: Bluetooth is powered off');
      case BluetoothLowEnergyState.unsupported:
        _log(
          '[$tag] unsupported — no BLE hardware on this device',
        );
        throw StateError('$tag: Bluetooth unsupported on this device');
      case BluetoothLowEnergyState.unknown:
      case BluetoothLowEnergyState.poweredOn:
        return;
    }
  }

  @override
  Future<void> stop() async {
    _log('[stop] entered');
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
    _sendQueues.clear();
    _ownRxCharacteristic = null;

    await _peerEventsController.close();
    await _inboundController.close();
    _log('[stop] complete');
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
      final value = args.request.value;
      _log(
        '[rx] inbound frame received from $peerId (${value.length} bytes, '
        'peripheral role)',
      );
      _logIfAnnounce(peerId, value, 'observed from');
      _inboundController.add(InboundFrame(peerId, value));
    }
    // Always respond: a no-op for writes-without-response (the plugin
    // checks GATTWriteRequest.responseNeeded internally), required for
    // writes-with-response.
    unawaited(_peripheral.respondWriteRequest(args.request));
  }

  Future<void> _onNotifyStateChanged(
    GATTCharacteristicNotifyStateChangedEventArgs args,
  ) async {
    if (args.characteristic.uuid != BleConstants.rxCharacteristicUuid) return;
    final peerId = BlePeer.idOf(args.central);
    if (args.state) {
      _log(
        '[peripheral] central $peerId subscribed to our RX characteristic',
      );
      _peripheralPeers[peerId] = args.central;
      // Cache the negotiated notify length BEFORE reporting connected (see the
      // matching comment in _setUpCentralLink): the router announces on the
      // connect event and frames with mtuFor(peer), so the real MTU must be
      // cached first or the announce frames with the tiny default.
      await _refreshPeripheralMtu(args.central, peerId);
      _peerEventsController.add(PeerEvent(peerId, connected: true));
    } else if (_peripheralPeers.remove(peerId) != null) {
      _log(
        '[peripheral] central $peerId unsubscribed from our RX '
        'characteristic',
      );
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
      _log(
        '[peripheral] central $peerId disconnected',
      );
      _peerEventsController.add(PeerEvent(peerId, connected: false));
    }
  }

  Future<void> _refreshPeripheralMtu(Central central, PeerId peerId) async {
    try {
      // Bounded for the same reason as [_refreshCentralMtu]: this is awaited
      // before the peripheral-side peer is reported connected, so a stalled
      // notify-length query must not block the link from coming up.
      final length = await _peripheral
          .getMaximumNotifyLength(central)
          .timeout(const Duration(seconds: 3));
      _mtuByPeer[peerId] = length;
    } catch (_) {
      // Timed out or failed — leave the cached/default value in place.
    }
  }

  // ---------------------------------------------------------------------
  // Central role: scan, connect, discover GATT, subscribe, react.
  // ---------------------------------------------------------------------

  void _onDiscovered(DiscoveredEventArgs args) {
    final peerId = BlePeer.idOf(args.peripheral);
    // Detailed on purpose: with permission now granted on both real
    // devices, "authorized but never finds the other side" is a discovery
    // problem, and this line is the one piece of evidence that tells us
    // whether the OTHER device's advertisement (service UUID, in
    // particular) is even reaching this one over the air. Logged for EVERY
    // discovered peripheral, before any filtering below -- even though
    // [_central.startDiscovery] was itself called with an OS-level
    // `serviceUUIDs` filter (see [start]), so in the normal case only
    // matching peripherals should ever reach this callback at all. Logging
    // it explicitly here removes that assumption: if a peer's advertised
    // `serviceUUIDs` ever shows up NOT containing our service (e.g. a
    // platform quirk that ignores the filter, or a stale build advertising
    // a different UUID), this line -- and the match/skip line right after
    // it -- is what will reveal it.
    final serviceUuids = args.advertisement.serviceUUIDs;
    final matchesOurService = serviceUuids.contains(BleConstants.serviceUuid);
    _log(
      '[central] peripheral discovered: $peerId rssi=${args.rssi} '
      'name=${args.advertisement.name} '
      'serviceUUIDs=$serviceUuids',
    );
    // NOTE: purely observational -- does NOT gate the connect attempt
    // below. [_central.startDiscovery] was already called with an OS-level
    // `serviceUUIDs` filter (see [start]), so this app-level check should
    // always agree with "matched" for anything reaching this callback; it
    // is logged (not enforced) so a device trace can prove that agreement
    // holds rather than assuming it.
    _log(
      matchesOurService
          ? '[central] $peerId serviceUUIDs MATCHED our filter '
                '(${BleConstants.serviceUuidString}); considering for connect'
          : '[central] $peerId serviceUUIDs did NOT match our filter '
                '(${BleConstants.serviceUuidString}) despite the OS-level '
                'scan filter -- unexpected; investigate the platform '
                'advertisement/filter behavior',
    );
    if (_centralPeers.containsKey(peerId) ||
        _centralConnecting.contains(peerId)) {
      return;
    }
    if (_peripheralPeers.containsKey(peerId)) {
      // Already linked to this peer with us as the peripheral; skip the
      // reverse-direction connection attempt (see class doc, "dual-role
      // race").
      _log(
        '[central] $peerId already linked in peripheral role; skipping '
        'reverse connect',
      );
      return;
    }
    _centralConnecting.add(peerId);
    unawaited(_connect(args.peripheral, peerId));
  }

  Future<void> _connect(Peripheral peripheral, PeerId peerId) async {
    try {
      _log('[central] GATT connect attempt: $peerId');
      await _central.connect(peripheral);
      // Completion (or failure) of the actual link is reported
      // asynchronously via connectionStateChanged, handled below.
    } catch (e, st) {
      _log(
        '[central] GATT connect attempt failed for $peerId: $e',
        error: e,
        stackTrace: st,
      );
      _centralConnecting.remove(peerId);
    }
  }

  void _onCentralConnectionStateChanged(
    PeripheralConnectionStateChangedEventArgs args,
  ) {
    final peerId = BlePeer.idOf(args.peripheral);
    if (args.state == ConnectionState.connected) {
      _log(
        '[central] connectionStateChanged -> connected: $peerId',
      );
      if (_centralPeers.containsKey(peerId)) return; // already fully linked
      unawaited(_setUpCentralLink(args.peripheral, peerId));
      return;
    }
    // Disconnected.
    _log(
      '[central] connectionStateChanged -> disconnected: $peerId',
    );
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
      _log(
        '[central] discovering GATT services on $peerId',
      );
      final services = await _central.discoverGATT(peripheral);
      _log(
        '[central] $peerId advertised ${services.length} service(s): '
        '${services.map((s) => s.uuid).toList()}',
      );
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
      _log(
        '[central] $peerId mesh chat service+TX+RX characteristics found; '
        'subscribing to RX',
      );
      await _central.setCharacteristicNotifyState(
        peripheral,
        rxCharacteristic,
        state: true,
      );
      _log(
        '[central] subscribed to $peerId RX characteristic',
      );

      if (!_centralConnecting.contains(peerId)) {
        // A disconnect arrived (and cleared _centralConnecting) while this
        // GATT setup was still in flight; abandon rather than reporting a
        // peer that already went away.
        _log(
          '[central] $peerId disconnected mid-setup; abandoning link',
        );
        return;
      }
      _centralTxCharacteristics[peerId] = txCharacteristic;
      _centralPeers[peerId] = peripheral;
      _centralConnecting.remove(peerId);
      // Cache the negotiated write length BEFORE reporting the peer connected
      // (below): the router announces the instant it sees the connect event
      // and frames that announce with mtuFor(peer). If the real MTU isn't
      // cached yet, mtuFor falls back to the tiny default and the announce
      // would frame with an unusable size. Awaiting here closes that race.
      await _refreshCentralMtu(peripheral, peerId);
      _log('[central] connected (link ready): $peerId');
      _peerEventsController.add(PeerEvent(peerId, connected: true));
    } catch (e, st) {
      _log(
        '[central] GATT setup failed for $peerId: $e',
        error: e,
        stackTrace: st,
      );
      _centralConnecting.remove(peerId);
      await _guarded(() => _central.disconnect(peripheral));
    }
  }

  Future<void> _refreshCentralMtu(Peripheral peripheral, PeerId peerId) async {
    try {
      // Bounded: [_setUpCentralLink] awaits this BEFORE reporting the peer
      // connected, so a plugin MTU query that stalls would otherwise block
      // the connect event indefinitely — the mesh would never learn the peer
      // and every message to it fails as "not in range". The timeout caps
      // that at 3s; on timeout we keep the default MTU (mtuFor clamps it to a
      // framable ≥32), so the link still comes up and just uses a safe small
      // frame size until a later refresh caches the real value.
      final length = await _central
          .getMaximumWriteLength(
            peripheral,
            type: GATTCharacteristicWriteType.withResponse,
          )
          .timeout(const Duration(seconds: 3));
      _mtuByPeer[peerId] = length;
    } catch (_) {
      // Timed out or failed — leave the cached/default value in place.
    }
  }

  void _onCharacteristicNotified(GATTCharacteristicNotifiedEventArgs args) {
    if (args.characteristic.uuid != BleConstants.rxCharacteristicUuid) return;
    final peerId = BlePeer.idOf(args.peripheral);
    if (!_centralPeers.containsKey(peerId)) return;
    _log(
      '[central] inbound frame received from $peerId '
      '(${args.value.length} bytes, central role)',
    );
    _logIfAnnounce(peerId, args.value, 'observed from');
    _inboundController.add(InboundFrame(peerId, args.value));
  }

  /// Best-effort diagnostic only: peeks at a link-layer [frame] (see
  /// [LinkFramer]'s doc for the `kind ‖ ...` layout) and logs an "ANNOUNCE
  /// $verb $peerId" line if it looks like an unfragmented ANNOUNCE packet
  /// -- called from both the inbound paths (`$verb` = "observed from") and
  /// [send] (`$verb` = "sent to"), so a device log trace can show the very
  /// first ANNOUNCE exchanged with a newly-connected peer, confirming the
  /// mesh-level handshake actually rides on top of a working link.
  ///
  /// This can only recognize ANNOUNCE when it fits in a single frame
  /// ([LinkFramer] fragments — [LinkFramer.kindFragment] — are opaque
  /// chunks at this layer; recognizing an ANNOUNCE split across fragments
  /// would require reassembly, which belongs to `MeshRouter`/`Reassembler`,
  /// not this transport). Never throws and never affects frame delivery.
  void _logIfAnnounce(PeerId peerId, Uint8List frame, String verb) {
    if (frame.length < 3) return;
    if (frame[0] != LinkFramer.kindPacket) return;
    if (frame[2] != PacketType.announce.wire) return;
    _log('[protocol] ANNOUNCE $verb $peerId');
  }
}
