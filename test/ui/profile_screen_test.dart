import 'package:bluetooth_chat/services/identity_store.dart';
import 'package:bluetooth_chat/ui/settings/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_secure_storage.dart';
import 'test_harness.dart';

/// Widget tests for [ProfileScreen]: edit display name, device QR + grouped
/// fingerprint (the same `myCodeFor`/`groupedFingerprint` approach as
/// `MyCodeDialog` -- see `test/ui/contact_detail_screen_test.dart`'s "Show my
/// code" test).
void main() {
  Future<FakeSecureStorage> seededStorage({String name = 'Alice'}) async {
    final storage = FakeSecureStorage();
    final store = IdentityStore(storage);
    await store.loadOrCreate(defaultDisplayName: () => name);
    return storage;
  }

  Future<void> pumpScreen(WidgetTester tester, FakeSecureStorage storage) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: await testOverrides(storage: storage),
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows current name, QR, and grouped fingerprint',
      (tester) async {
    final storage = await seededStorage();
    await pumpScreen(tester, storage);

    expect(find.byKey(const Key('profile-screen')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('profile-name-field')))
          .controller!
          .text,
      'Alice',
    );
    expect(find.byKey(const Key('profile-qr')), findsOneWidget);
    expect(find.byKey(const Key('profile-fingerprint')), findsOneWidget);
  });

  testWidgets(
    'editing and saving the name persists via IdentityStore and confirms',
    (tester) async {
      final storage = await seededStorage();
      await pumpScreen(tester, storage);

      await tester.enterText(
          find.byKey(const Key('profile-name-field')), 'Alicia');
      await tester.tap(find.byKey(const Key('profile-save-name')));
      await tester.pumpAndSettle();

      expect(find.text('Name updated'), findsOneWidget);
      // Persisted: the blob in fake storage now carries the new name.
      expect(storage.contents['identity.v1'], contains('Alicia'));
    },
  );

  testWidgets('whitespace-only name cannot be saved', (tester) async {
    final storage = await seededStorage();
    await pumpScreen(tester, storage);

    await tester.enterText(
        find.byKey(const Key('profile-name-field')), '   ');
    await tester.pump();
    final button = tester.widget<FilledButton>(
        find.byKey(const Key('profile-save-name')));
    expect(button.onPressed, isNull);
  });
}
