import 'package:bluetooth_chat/transport/ble/ble_constants.dart';
import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';
import 'package:flutter_test/flutter_test.dart';

/// Only tests the PURE parts of the BLE transport (the hardcoded UUIDs).
/// Nothing here touches a radio or a plugin platform channel: [UUID] is a
/// plain Dart value type.
void main() {
  group('BleConstants', () {
    const uuidStringPattern =
        r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
    final uuidStringRegExp = RegExp(uuidStringPattern);

    group('well-formed', () {
      for (final entry in {
        'serviceUuidString': BleConstants.serviceUuidString,
        'txCharacteristicUuidString': BleConstants.txCharacteristicUuidString,
        'rxCharacteristicUuidString': BleConstants.rxCharacteristicUuidString,
      }.entries) {
        test('${entry.key} matches the canonical 8-4-4-4-12 hex format', () {
          expect(entry.value, matches(uuidStringRegExp));
        });

        test('${entry.key} parses without throwing', () {
          expect(() => UUID.fromString(entry.value), returnsNormally);
        });

        test('${entry.key} round-trips through UUID.toString()', () {
          final parsed = UUID.fromString(entry.value);
          expect(parsed.toString(), entry.value);
        });
      }
    });

    test('service and characteristic UUIDs are pairwise distinct', () {
      final uuids = [
        BleConstants.serviceUuid,
        BleConstants.txCharacteristicUuid,
        BleConstants.rxCharacteristicUuid,
      ];
      for (var i = 0; i < uuids.length; i++) {
        for (var j = 0; j < uuids.length; j++) {
          if (i == j) continue;
          expect(
            uuids[i],
            isNot(equals(uuids[j])),
            reason: 'uuids[$i] and uuids[$j] must differ',
          );
        }
      }
      // Also distinct as raw strings (defensive: catches accidental
      // copy-paste duplication even before parsing).
      final strings = {
        BleConstants.serviceUuidString,
        BleConstants.txCharacteristicUuidString,
        BleConstants.rxCharacteristicUuidString,
      };
      expect(strings, hasLength(3));
    });

    test('UUID getters are stable across repeated access', () {
      expect(BleConstants.serviceUuid, BleConstants.serviceUuid);
      expect(BleConstants.txCharacteristicUuid, BleConstants.txCharacteristicUuid);
      expect(BleConstants.rxCharacteristicUuid, BleConstants.rxCharacteristicUuid);

      // Hash codes must agree with equality (Set/Map key usage in
      // BleTransport relies on this).
      expect(
        BleConstants.serviceUuid.hashCode,
        BleConstants.serviceUuid.hashCode,
      );
    });

    test('UUID getters match their hardcoded string constants', () {
      expect(
        BleConstants.serviceUuid,
        UUID.fromString(BleConstants.serviceUuidString),
      );
      expect(
        BleConstants.txCharacteristicUuid,
        UUID.fromString(BleConstants.txCharacteristicUuidString),
      );
      expect(
        BleConstants.rxCharacteristicUuid,
        UUID.fromString(BleConstants.rxCharacteristicUuidString),
      );
    });
  });
}
