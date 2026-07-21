import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Aggregate result of checking or requesting the BLE mesh's runtime
/// permissions.
///
/// This deliberately collapses the several individual OS permission
/// statuses (per-permission: granted/denied/permanentlyDenied/restricted/
/// limited/provisional) down to the three outcomes the UI actually needs to
/// branch on: can we start the mesh ([granted]), should we ask again or
/// explain why we need it ([denied]), or must we send the user to app
/// settings because the OS will no longer show a prompt ([permanentlyDenied]).
enum BlePermissionStatus { granted, denied, permanentlyDenied }

/// Injectable interface over the runtime permissions the BLE transport
/// needs, so the UI (onboarding, a permission gate, etc.) and its tests
/// depend on this abstraction rather than calling `permission_handler`
/// statics directly. See `test/support/fake_ble_permissions.dart` for a
/// scriptable fake used in widget/unit tests.
abstract class BlePermissions {
  /// Requests all permissions required to run the BLE mesh (prompting the
  /// OS dialog for any not yet decided) and returns the aggregate result.
  Future<BlePermissionStatus> request();

  /// Reports the current aggregate permission status without prompting.
  Future<BlePermissionStatus> status();
}

/// Reduces a set of individual OS permission statuses to one
/// [BlePermissionStatus]:
///
/// - [BlePermissionStatus.granted] iff every status is granted.
/// - Otherwise [BlePermissionStatus.permanentlyDenied] if any status is
///   permanently denied (the OS will no longer show a prompt for it, so the
///   UI must direct the user to app settings).
/// - Otherwise [BlePermissionStatus.denied].
///
/// Extracted as a standalone pure function (rather than left inline inside
/// the plugin-touching class) specifically so it can be unit-tested without
/// the real `permission_handler` plugin — see
/// `test/services/permissions_test.dart`.
BlePermissionStatus aggregateBlePermissionStatus(
  Iterable<PermissionStatus> statuses,
) {
  final all = statuses.toList(growable: false);
  if (all.every((s) => s.isGranted)) {
    return BlePermissionStatus.granted;
  }
  if (all.any((s) => s.isPermanentlyDenied)) {
    return BlePermissionStatus.permanentlyDenied;
  }
  return BlePermissionStatus.denied;
}

/// The runtime BLE permissions to request for this platform/OS version.
///
/// On Android versions where `bluetoothScan`/`bluetoothConnect`/
/// `bluetoothAdvertise` don't apply (below API 31) or `notification` doesn't
/// apply (below API 33), `permission_handler` reports them as already
/// granted, so [aggregateBlePermissionStatus] treats them the same as any
/// other granted permission — no special-casing needed for those.
///
/// Location, however, needs explicit version branching: on Android API
/// 23-30, BLE scanning returns zero results unless `ACCESS_FINE_LOCATION` is
/// granted at runtime, regardless of what the Bluetooth permissions report —
/// this is exactly why the manifest declares that permission with
/// `maxSdkVersion=30`. So it's only added to the required set on API <= 30;
/// requesting it on Android 12+ would prompt unnecessarily and defeat the
/// `neverForLocation` scan flag's privacy intent.
///
/// iOS has none of `bluetoothScan`/`bluetoothConnect`/`bluetoothAdvertise` —
/// those are Android-only permission_handler entries. Requesting them on iOS
/// doesn't trigger the system prompt at all; `permission_handler` reports
/// them as `permanentlyDenied` immediately (they're simply unsupported on
/// this platform), which used to send the onboarding gate straight to its
/// "permanently denied" dead end without the user ever seeing an OS prompt.
/// iOS instead has a single [Permission.bluetooth] covering all Bluetooth
/// use, gated by `NSBluetoothAlwaysUsageDescription` in `Info.plist`.
///
/// Extracted as a standalone pure function (rather than left inline inside
/// the plugin-touching class) specifically so it can be unit-tested without
/// the real `permission_handler`/`device_info_plus` plugins — see
/// `test/services/permissions_test.dart`.
List<Permission> requiredBlePermissions({
  required bool isAndroid,
  required bool isIOS,
  required int androidSdkInt,
}) {
  if (isIOS) {
    // iOS: a single Bluetooth permission; scan/connect/advertise are
    // Android-only and would report permanentlyDenied without prompting.
    return const <Permission>[Permission.bluetooth, Permission.notification];
  }
  if (isAndroid) {
    final permissions = <Permission>[
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.bluetoothAdvertise,
      Permission.notification,
    ];
    if (androidSdkInt <= 30) {
      permissions.add(Permission.locationWhenInUse);
    }
    return permissions;
  }
  // Desktop/other platforms: no Bluetooth-specific runtime permission model.
  return const <Permission>[Permission.notification];
}

/// Thin [BlePermissions] implementation backed by the real
/// `permission_handler` plugin. Kept intentionally small — the only logic
/// here is resolving the platform/SDK version, calling the plugin, and
/// delegating to [requiredBlePermissions] and
/// [aggregateBlePermissionStatus]; everything testable is in those pure
/// helpers.
class PermissionHandlerBlePermissions implements BlePermissions {
  PermissionHandlerBlePermissions({Future<int> Function()? androidSdkInt})
    : _androidSdkInt = androidSdkInt ?? _resolveAndroidSdkInt;

  final Future<int> Function() _androidSdkInt;

  static Future<int> _resolveAndroidSdkInt() async {
    final info = await DeviceInfoPlugin().androidInfo;
    return info.version.sdkInt;
  }

  Future<List<Permission>> _requiredPermissions() async {
    final isAndroid = Platform.isAndroid;
    final isIOS = Platform.isIOS;
    final sdkInt = isAndroid ? await _androidSdkInt() : 0;
    return requiredBlePermissions(
      isAndroid: isAndroid,
      isIOS: isIOS,
      androidSdkInt: sdkInt,
    );
  }

  @override
  Future<BlePermissionStatus> request() async {
    final permissions = await _requiredPermissions();
    final results = await permissions.request();
    return aggregateBlePermissionStatus(results.values);
  }

  @override
  Future<BlePermissionStatus> status() async {
    final permissions = await _requiredPermissions();
    final statuses = await Future.wait(permissions.map((p) => p.status));
    return aggregateBlePermissionStatus(statuses);
  }
}
