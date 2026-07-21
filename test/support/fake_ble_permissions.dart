import 'package:bluetooth_chat/services/permissions.dart';

/// Scriptable [BlePermissions] fake for widget/unit tests that need a
/// permission backend without touching the real `permission_handler`
/// plugin (which isn't available under `flutter test`'s host platform).
///
/// Set [requestResult] / [statusResult] to script what [request] / [status]
/// return; each call is also recorded so tests can assert on call counts
/// (e.g. that a "grant access" button actually calls [request] and not
/// just [status]).
class FakeBlePermissions implements BlePermissions {
  FakeBlePermissions({
    this.requestResult = BlePermissionStatus.granted,
    this.statusResult = BlePermissionStatus.granted,
  });

  /// The value the next [request] call resolves to.
  BlePermissionStatus requestResult;

  /// The value the next [status] call resolves to.
  BlePermissionStatus statusResult;

  int requestCallCount = 0;
  int statusCallCount = 0;

  @override
  Future<BlePermissionStatus> request() async {
    requestCallCount++;
    return requestResult;
  }

  @override
  Future<BlePermissionStatus> status() async {
    statusCallCount++;
    return statusResult;
  }
}
