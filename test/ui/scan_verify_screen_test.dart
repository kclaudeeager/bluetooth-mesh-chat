import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/data/app_database.dart' hide Contact;
import 'package:bluetooth_chat/data/drift_contact_store.dart';
import 'package:bluetooth_chat/services/contact_verification.dart';
import 'package:bluetooth_chat/ui/contacts/fingerprint_format.dart';
import 'package:bluetooth_chat/ui/contacts/scan_verify_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_harness.dart';

/// Widget tests for [ScanVerifyScreen].
///
/// A real scan needs `mobile_scanner`'s `MobileScanner`, which talks to
/// platform channels that don't exist under `flutter test`'s host platform
/// -- so these tests NEVER construct the real camera widget. Instead they
/// supply a fake `scannerBuilder` (a plain button that invokes the same
/// `onCode(String)` callback a real detected barcode would), exercising the
/// screen's entire production code path -- `onCode` -> `verifyScannedCode`
/// -> `setState` -> rendered [VerificationResultBanner] -- with a fake
/// scanned string standing in for the camera.
void main() {
  Future<void> pumpScreen(
    WidgetTester tester, {
    required Widget Function(ValueChanged<String> onCode) scannerBuilder,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: await testOverrides(),
        child: MaterialApp(
          home: ScanVerifyScreen(scannerBuilder: scannerBuilder),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Widget Function(ValueChanged<String> onCode) buttonScanner(String code) {
    return (onCode) => Center(
          child: ElevatedButton(
            key: const Key('fake-scan-button'),
            onPressed: () => onCode(code),
            child: const Text('Simulate scan'),
          ),
        );
  }

  testWidgets('renders without touching the real camera', (tester) async {
    await pumpScreen(tester, scannerBuilder: buttonScanner('irrelevant'));

    expect(find.byKey(const Key('scan-verify-screen')), findsOneWidget);
    expect(find.byKey(const Key('fake-scan-button')), findsOneWidget);
    expect(find.byKey(const Key('verification-result-banner')), findsNothing);
  });

  testWidgets(
    'a fake scanned code for a known, matching contact shows "verified"',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = DriftContactStore(db);
      await store.init();
      final alice = await Identity.generate(displayName: 'Alice');
      final aliceId = await alice.deviceId;
      final payload = AnnouncePayload(
        ed25519PublicKey: await alice.ed25519PublicBytes,
        x25519PublicKey: await alice.x25519PublicBytes,
        displayName: 'Alice',
      );
      store.upsertFromAnnounce(aliceId, payload);
      await store.flush();

      final code = await myCodeFor(alice);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            contactStoreProvider.overrideWith((ref) async => store),
          ],
          child: MaterialApp(
            home: ScanVerifyScreen(
              scannerBuilder: buttonScanner(code.base64Payload),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // chatSystemProvider (the real composition root, since it isn't
      // overridden) needs to finish resolving before ScanVerifyScreen's
      // handler can read it -- pumpAndSettle above already waits for that.
      await tester.tap(find.byKey(const Key('fake-scan-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('verification-result-banner')), findsOneWidget);
      expect(find.textContaining('is verified'), findsOneWidget);
    },
  );

  testWidgets(
    'a fake scanned code that fails to decode shows the malformed message',
    (tester) async {
      await pumpScreen(
        tester,
        scannerBuilder: buttonScanner('not-valid-base64-!!!'),
      );

      await tester.tap(find.byKey(const Key('fake-scan-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('verification-result-banner')), findsOneWidget);
      expect(find.textContaining("couldn't be read"), findsOneWidget);
    },
  );

  testWidgets(
    'a fake scanned code for a brand-new contact asks for confirmation '
    'with its name + fingerprint, and does not touch the store yet',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = DriftContactStore(db);
      await store.init();

      final stranger = await Identity.generate(displayName: 'Stranger');
      final strangerId = await stranger.deviceId;
      final code = await myCodeFor(stranger);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            contactStoreProvider.overrideWith((ref) async => store),
          ],
          child: MaterialApp(
            home: ScanVerifyScreen(
              scannerBuilder: buttonScanner(code.base64Payload),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('fake-scan-button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('unknown-contact-confirmation')),
        findsOneWidget,
      );
      expect(find.textContaining('Stranger'), findsOneWidget);
      expect(
        find.text(groupedFingerprint(strangerId.hex)),
        findsOneWidget,
      );
      // No banner yet, and nothing written to the store -- confirmation is
      // still pending.
      expect(find.byKey(const Key('verification-result-banner')), findsNothing);
      expect(store.byId(strangerId), isNull);
    },
  );

  testWidgets(
    'tapping "Add & verify" on the confirmation commits the add and shows '
    'the added+verified message',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = DriftContactStore(db);
      await store.init();

      final stranger = await Identity.generate(displayName: 'Stranger');
      final strangerId = await stranger.deviceId;
      final code = await myCodeFor(stranger);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            contactStoreProvider.overrideWith((ref) async => store),
          ],
          child: MaterialApp(
            home: ScanVerifyScreen(
              scannerBuilder: buttonScanner(code.base64Payload),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('fake-scan-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unknown-contact-confirm')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('unknown-contact-confirmation')),
        findsNothing,
      );
      expect(find.byKey(const Key('verification-result-banner')), findsOneWidget);
      expect(find.textContaining('Added and verified'), findsOneWidget);

      final added = store.byId(strangerId);
      expect(added, isNotNull);
      expect(added!.displayName, 'Stranger');
      // `watchVerification` is a drift stream backed by a real Timer, which
      // is frozen under `flutter_test` unless pumped -- read it in a real
      // async zone (`runAsync`) so its first emission actually arrives.
      final verification = await tester.runAsync(
        () => store.watchVerification(strangerId).first,
      );
      expect(verification!.verified, isTrue);
    },
  );

  testWidgets(
    'tapping "Cancel" on the confirmation discards it -- nothing is added',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = DriftContactStore(db);
      await store.init();

      final stranger = await Identity.generate(displayName: 'Stranger');
      final strangerId = await stranger.deviceId;
      final code = await myCodeFor(stranger);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            contactStoreProvider.overrideWith((ref) async => store),
          ],
          child: MaterialApp(
            home: ScanVerifyScreen(
              scannerBuilder: buttonScanner(code.base64Payload),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('fake-scan-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unknown-contact-cancel')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('unknown-contact-confirmation')),
        findsNothing,
      );
      expect(find.byKey(const Key('verification-result-banner')), findsNothing);
      expect(store.byId(strangerId), isNull);
    },
  );
}
