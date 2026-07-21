import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';

/// Fixed, hardcoded 128-bit GATT identifiers for the mesh chat custom BLE
/// service (see [BleTransport] doc comment for how they're used together).
///
/// These UUIDs were generated once (standard random v4 UUIDs) and must
/// NEVER change afterwards: every mesh node advertises/scans for the same
/// [serviceUuid], and a link between two nodes only works if both sides
/// agree on the same characteristic UUIDs. Treat this file as an
/// append-only contract shared by every build of the app.
///
/// Direction convention (also documented in full on `BleTransport`):
///  - [txCharacteristicUuid] ("TX", write): a central WRITES frames to this
///    characteristic on a peripheral's GATT server. The peripheral (GATT
///    server) side is the one that ends up *receiving* data here.
///  - [rxCharacteristicUuid] ("RX", notify): the peripheral NOTIFIES frames
///    on this characteristic. A central that has subscribed to it is the
///    one that ends up *receiving* data here.
///
/// Because every mesh node runs BOTH roles at once (dual central +
/// peripheral, see [BleTransport]), "TX" and "RX" always refer to a single
/// node's own GATT server: writes flow INTO that server's TX characteristic,
/// notifications flow OUT of that server's RX characteristic.
class BleConstants {
  BleConstants._();

  /// The custom GATT service every mesh node registers (peripheral role)
  /// and scans for (central role).
  static const String serviceUuidString =
      'f406ae4e-6767-40f8-94ea-50a6d646548c';

  /// Central-writes / peripheral-receives characteristic ("TX").
  static const String txCharacteristicUuidString =
      '857b037c-ce76-4234-8b88-9829a608952f';

  /// Peripheral-notifies / central-receives characteristic ("RX").
  static const String rxCharacteristicUuidString =
      '6d12f23b-db16-4a61-8268-c4b1350d46db';

  /// Parsed [UUID] for [serviceUuidString].
  static UUID get serviceUuid => UUID.fromString(serviceUuidString);

  /// Parsed [UUID] for [txCharacteristicUuidString].
  static UUID get txCharacteristicUuid =>
      UUID.fromString(txCharacteristicUuidString);

  /// Parsed [UUID] for [rxCharacteristicUuidString].
  static UUID get rxCharacteristicUuid =>
      UUID.fromString(rxCharacteristicUuidString);
}
