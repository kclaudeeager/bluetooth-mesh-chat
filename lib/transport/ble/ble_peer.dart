import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

import '../../core/transport/transport.dart';

/// Pure conversions between a remote BLE device's plugin-level [UUID]
/// identity and the transport-level [PeerId] (a [String], per [Transport]).
///
/// The `bluetooth_low_energy` plugin identifies both a remote [Peripheral]
/// (seen when we act as central) and a remote [Central] (seen when we act
/// as peripheral) by a stable [UUID] — [BluetoothLowEnergyPeer.uuid]. Since
/// [Peripheral] and [Central] both implement [BluetoothLowEnergyPeer], the
/// same mapping works for either role, which is what lets [BleTransport]
/// key its connected-peer bookkeeping by a single [PeerId] regardless of
/// which role discovered/connected that peer.
///
/// This class touches no plugin/platform channel — [UUID] and
/// [BluetoothLowEnergyPeer] are plain Dart types — so it is fully
/// unit-testable without a radio.
class BlePeer {
  BlePeer._();

  /// The [PeerId] for a remote device, derived from its plugin [UUID].
  ///
  /// Works for a discovered/connected [Peripheral] (central role) or a
  /// connected [Central] (peripheral role) since both implement
  /// [BluetoothLowEnergyPeer].
  static PeerId idOf(BluetoothLowEnergyPeer peer) => uuidToPeerId(peer.uuid);

  /// Converts a plugin [UUID] to the [PeerId] string used throughout the
  /// [Transport] layer. Stable: the same [UUID] value always yields the
  /// same [PeerId] string (this is just [UUID.toString], which is a pure
  /// function of the UUID's 16 bytes).
  static PeerId uuidToPeerId(UUID uuid) => uuid.toString();

  /// The inverse of [uuidToPeerId]: reconstructs the plugin [UUID] from a
  /// [PeerId] string that was produced by [uuidToPeerId]/[idOf].
  ///
  /// Throws [FormatException] if [id] is not a well-formed UUID string.
  static UUID peerIdToUuid(PeerId id) => UUID.fromString(id);
}
