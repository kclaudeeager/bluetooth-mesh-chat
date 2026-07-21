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

    test('permanentlyDenied wins even alongside a plain denied (permanently '
        'denied is the stronger/blocking outcome the UI must act on)', () {
      expect(
        aggregateBlePermissionStatus([
          PermissionStatus.denied,
          PermissionStatus.permanentlyDenied,
        ]),
        BlePermissionStatus.permanentlyDenied,
      );
    });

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
      expect(
        aggregateBlePermissionStatus(const []),
        BlePermissionStatus.granted,
      );
    });
  });

  group('requiredBlePermissions', () {
    const basePermissions = [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.bluetoothAdvertise,
      Permission.notification,
    ];

    test(
      'Android sdk 30 includes locationWhenInUse alongside the base set',
      () {
        final permissions = requiredBlePermissions(
          isAndroid: true,
          isIOS: false,
          androidSdkInt: 30,
        );

        expect(
          permissions,
          containsAll([...basePermissions, Permission.locationWhenInUse]),
        );
        expect(permissions, contains(Permission.locationWhenInUse));
      },
    );

    test('Android sdk 23 includes locationWhenInUse', () {
      final permissions = requiredBlePermissions(
        isAndroid: true,
        isIOS: false,
        androidSdkInt: 23,
      );

      expect(permissions, contains(Permission.locationWhenInUse));
    });

    test('Android sdk 31 does not include location', () {
      final permissions = requiredBlePermissions(
        isAndroid: true,
        isIOS: false,
        androidSdkInt: 31,
      );

      expect(permissions, isNot(contains(Permission.locationWhenInUse)));
      expect(permissions, unorderedEquals(basePermissions));
    });

    test('Android sdk 33 does not include location', () {
      final permissions = requiredBlePermissions(
        isAndroid: true,
        isIOS: false,
        androidSdkInt: 33,
      );

      expect(permissions, isNot(contains(Permission.locationWhenInUse)));
      expect(permissions, unorderedEquals(basePermissions));
    });

    test('non-Android, non-iOS platform (desktop/other) requires only '
        'notification, regardless of sdk', () {
      for (final sdk in [0, 23, 30, 31, 33]) {
        final permissions = requiredBlePermissions(
          isAndroid: false,
          isIOS: false,
          androidSdkInt: sdk,
        );

        expect(permissions, unorderedEquals(const [Permission.notification]));
        expect(permissions, isNot(contains(Permission.locationWhenInUse)));
      }
    });

    test('iOS returns exactly [bluetooth, notification], regardless of '
        'androidSdkInt, and never the Android-only scan/connect/advertise '
        'permissions or location', () {
      for (final sdk in [0, 23, 30, 31, 33]) {
        final permissions = requiredBlePermissions(
          isAndroid: false,
          isIOS: true,
          androidSdkInt: sdk,
        );

        expect(
          permissions,
          unorderedEquals(const [
            Permission.bluetooth,
            Permission.notification,
          ]),
        );
        expect(permissions, isNot(contains(Permission.bluetoothScan)));
        expect(permissions, isNot(contains(Permission.bluetoothConnect)));
        expect(permissions, isNot(contains(Permission.bluetoothAdvertise)));
        expect(permissions, isNot(contains(Permission.locationWhenInUse)));
      }
    });

    test(
      'iOS takes precedence even if isAndroid is (incorrectly) also true',
      () {
        final permissions = requiredBlePermissions(
          isAndroid: true,
          isIOS: true,
          androidSdkInt: 23,
        );

        expect(
          permissions,
          unorderedEquals(const [
            Permission.bluetooth,
            Permission.notification,
          ]),
        );
      },
    );
  });

  group('FakeBlePermissions', () {
    test(
      'request() returns the scripted result and records the call',
      () async {
        final fake = FakeBlePermissions(
          requestResult: BlePermissionStatus.permanentlyDenied,
        );

        expect(await fake.request(), BlePermissionStatus.permanentlyDenied);
        expect(fake.requestCallCount, 1);
        expect(fake.statusCallCount, 0);
      },
    );

    test('status() returns the scripted result and records the call', () async {
      final fake = FakeBlePermissions(
        statusResult: BlePermissionStatus.granted,
      );

      expect(await fake.status(), BlePermissionStatus.granted);
      expect(fake.statusCallCount, 1);
      expect(fake.requestCallCount, 0);
    });

    test('scripted results can be changed between calls', () async {
      final fake = FakeBlePermissions(
        requestResult: BlePermissionStatus.denied,
      );

      expect(await fake.request(), BlePermissionStatus.denied);

      fake.requestResult = BlePermissionStatus.granted;
      expect(await fake.request(), BlePermissionStatus.granted);
      expect(fake.requestCallCount, 2);
    });
  });
}
