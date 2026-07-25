import 'dart:io';

import 'package:bluetooth_chat/app/preferences.dart';
import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/misc.dart' show Override;
import 'package:shared_preferences/shared_preferences.dart';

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
/// - [fileStorageDirectoryProvider] is overridden with a fresh temp
///   directory: `chatSystemProvider` now resolves this (to build a
///   `FileStorage`) as part of composing, and `path_provider`'s real
///   `getApplicationDocumentsDirectory()` isn't available under `flutter
///   test`'s host platform -- without this override, EVERY widget test that
///   reaches `chatSystemProvider` would throw a `MissingPluginException`.
/// - [sharedPreferencesProvider] is overridden with a fresh mock-backed
///   [SharedPreferences] instance (`SharedPreferences.setMockInitialValues`)
///   since `App` now watches `themeModeProvider`, which reads it -- without
///   this override, every widget test that pumps `App`/`RootGate` would hit
///   `sharedPreferencesProvider`'s throw-by-default. This is the one piece
///   that requires an actual async instance rather than a plain value, so
///   `testOverrides()` itself is `Future`-returning; callers `await` it.
/// - [fileStorageDir], when given, backs [fileStorageDirectoryProvider]
///   instead of the default throwaway temp directory -- pass one to
///   pre-seed files under `received/` and inspect them after the widget
///   acts (see `test/ui/settings_screen_test.dart`). Riverpod 3 forbids
///   overriding the same provider twice in one container, so callers must
///   NOT append their own `fileStorageDirectoryProvider` override; this
///   parameter is the one supported way in. The caller owns the
///   directory's lifecycle (creation and deletion).
Future<List<Override>> testOverrides({
  FakeSecureStorage? storage,
  FakeBlePermissions? blePermissions,
  Directory? fileStorageDir,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return [
    sharedPreferencesProvider.overrideWithValue(prefs),
    secureStorageProvider.overrideWithValue(storage ?? FakeSecureStorage()),
    blePermissionsProvider.overrideWithValue(
      blePermissions ?? FakeBlePermissions(),
    ),
    appDatabaseProvider.overrideWith((ref) {
      final db = AppDatabase(NativeDatabase.memory());
      ref.onDispose(db.close);
      return db;
    }),
    fileStorageDirectoryProvider.overrideWith((ref) async {
      if (fileStorageDir != null) return fileStorageDir;
      final dir = Directory.systemTemp.createTempSync('bchat_test_files');
      ref.onDispose(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      return dir;
    }),
  ];
}

/// Call at the end of any widget test that reaches a screen backed by a
/// drift-watched provider (`conversationsProvider`/
/// `conversationMessagesProvider` -- i.e. anything that renders
/// `HomeScreen` or `ChatScreen`).
///
/// Cancelling a drift `.watch()` query schedules a zero-duration `Timer`
/// internally (`StreamQueryStore.markAsClosed`) that normally fires on the
/// very next microtask. But `flutter_test`'s own end-of-test widget-tree
/// teardown (which is what actually disposes the `ProviderScope`/
/// `ProviderContainer`, and therefore triggers that cancellation) happens
/// too late in the test's lifecycle for the timer to have fired before
/// `_verifyInvariants` asserts `!timersPending` -- failing the test with "A
/// Timer is still pending even after the widget tree was disposed", even
/// though nothing is actually leaking.
///
/// Unmounting the tree ourselves (by pumping an unrelated widget) and then
/// pumping once flushes that timer while the test is still in control of
/// its own zone, sidestepping the ordering problem. `addTearDown` does NOT
/// work for this (empirically: it runs too late, after the same invariant
/// check) -- this must be awaited directly in the test body, as the last
/// step.
Future<void> settleDriftWatchTeardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 1));
}
