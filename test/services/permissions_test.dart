import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:bluetooth_chat/services/permissions.dart';

import '../support/fake_ble_permissions.dart';

void main() {
  group('aggregateBlePermissionStatus', () {
    test('all granted -> granted', () {
      expect(
        aggregateBlePermissionStatus([
          PermissionStatus.granted,
          PermissionStatus.granted,
          PermissionStatus.granted,
        ]),
        BlePermissionStatus.granted,
      );
    });

    test('any permanentlyDenied -> permanentlyDenied', () {
      expect(
        aggregateBlePermissionStatus([
          PermissionStatus.granted,
          PermissionStatus.permanentlyDenied,
          PermissionStatus.granted,
        ]),
        BlePermissionStatus.permanentlyDenied,
      );
    });

    test(
      'permanentlyDenied wins even alongside a plain denied (permanently '
      'denied is the stronger/blocking outcome the UI must act on)',
      () {
        expect(
          aggregateBlePermissionStatus([
            PermissionStatus.denied,
            PermissionStatus.permanentlyDenied,
          ]),
          BlePermissionStatus.permanentlyDenied,
        );
      },
    );

    test('a plain denied with no permanentlyDenied -> denied', () {
      expect(
        aggregateBlePermissionStatus([
          PermissionStatus.granted,
          PermissionStatus.denied,
        ]),
        BlePermissionStatus.denied,
      );
    });

    test('restricted (neither granted nor permanentlyDenied) -> denied', () {
      expect(
        aggregateBlePermissionStatus([
          PermissionStatus.granted,
          PermissionStatus.restricted,
        ]),
        BlePermissionStatus.denied,
      );
    });

    test('empty input -> granted (vacuously all-granted)', () {
      expect(aggregateBlePermissionStatus(const []), BlePermissionStatus.granted);
    });
  });

  group('FakeBlePermissions', () {
    test('request() returns the scripted result and records the call', () async {
      final fake = FakeBlePermissions(
        requestResult: BlePermissionStatus.permanentlyDenied,
      );

      expect(await fake.request(), BlePermissionStatus.permanentlyDenied);
      expect(fake.requestCallCount, 1);
      expect(fake.statusCallCount, 0);
    });

    test('status() returns the scripted result and records the call', () async {
      final fake = FakeBlePermissions(statusResult: BlePermissionStatus.granted);

      expect(await fake.status(), BlePermissionStatus.granted);
      expect(fake.statusCallCount, 1);
      expect(fake.requestCallCount, 0);
    });

    test('scripted results can be changed between calls', () async {
      final fake = FakeBlePermissions(requestResult: BlePermissionStatus.denied);

      expect(await fake.request(), BlePermissionStatus.denied);

      fake.requestResult = BlePermissionStatus.granted;
      expect(await fake.request(), BlePermissionStatus.granted);
      expect(fake.requestCallCount, 2);
    });
  });
}
