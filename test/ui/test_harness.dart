import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:drift/native.dart';
import 'package:riverpod/misc.dart' show Override;

import '../support/fake_ble_permissions.dart';
import '../support/fake_secure_storage.dart';

/// Shared provider overrides for widget tests under `test/ui/`.
///
/// - [storage] backs [secureStorageProvider] (defaults to a fresh, empty
///   [FakeSecureStorage] -- pass a pre-seeded one to land on a specific
///   identity state, e.g. a corrupted or already-onboarded blob).
/// - [blePermissions] backs [blePermissionsProvider] (defaults to a
///   [FakeBlePermissions] that grants immediately) so the onboarding
///   permission step never touches the real `permission_handler` plugin,
///   which isn't available under `flutter test`'s host platform.
/// - [appDatabaseProvider] is overridden with an isolated in-memory drift
///   database defensively: nothing `RootGate`/`OnboardingScreen`/the
///   placeholder `HomeScreen` builds in Phase 2b Task 3 reads it yet, but
///   overriding it up front means the real on-device `AppDatabase.connect()`
///   is never at risk of being constructed if that changes later.
List<Override> testOverrides({
  FakeSecureStorage? storage,
  FakeBlePermissions? blePermissions,
}) {
  return [
    secureStorageProvider.overrideWithValue(storage ?? FakeSecureStorage()),
    blePermissionsProvider.overrideWithValue(
      blePermissions ?? FakeBlePermissions(),
    ),
    appDatabaseProvider.overrideWith((ref) {
      final db = AppDatabase(NativeDatabase.memory());
      ref.onDispose(db.close);
      return db;
    }),
  ];
}
