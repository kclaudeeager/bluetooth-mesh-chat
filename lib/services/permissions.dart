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

/// The permissions the BLE mesh transport requires.
///
/// On Android versions where a given permission doesn't apply (e.g.
/// `bluetoothScan`/`bluetoothConnect`/`bluetoothAdvertise` are no-ops below
/// API 31, `notification` is a no-op below API 33), `permission_handler`
/// reports them as already granted, so [aggregateBlePermissionStatus] treats
/// them the same as any other granted permission — no special-casing needed
/// here.
const _requiredPermissions = <Permission>[
  Permission.bluetoothScan,
  Permission.bluetoothConnect,
  Permission.bluetoothAdvertise,
  Permission.notification,
];

/// Thin [BlePermissions] implementation backed by the real
/// `permission_handler` plugin. Kept intentionally small — the only logic
/// here is calling the plugin and delegating to
/// [aggregateBlePermissionStatus]; everything testable is in that pure
/// helper.
class PermissionHandlerBlePermissions implements BlePermissions {
  @override
  Future<BlePermissionStatus> request() async {
    final results = await _requiredPermissions.request();
    return aggregateBlePermissionStatus(results.values);
  }

  @override
  Future<BlePermissionStatus> status() async {
    final statuses = await Future.wait(
      _requiredPermissions.map((p) => p.status),
    );
    return aggregateBlePermissionStatus(statuses);
  }
}
