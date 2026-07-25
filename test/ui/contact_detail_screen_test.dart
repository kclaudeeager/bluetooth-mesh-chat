import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/data/drift_contact_store.dart';
import 'package:bluetooth_chat/ui/contacts/contact_detail_screen.dart';
import 'package:bluetooth_chat/ui/contacts/fingerprint_format.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'test_harness.dart';

/// Widget tests for [ContactDetailScreen].
///
/// The screen's live verification data is read via
/// `contactVerificationProvider(contactId)` -- overridden directly here
/// (the same pattern `home_screen_test.dart` uses for `nearbyStateProvider`)
/// so these tests don't need a real `chatSystemProvider`/database round
/// trip; that path is already covered by `test/data/drift_contact_store_test.dart`
/// and `test/services/contact_verification_test.dart`.
///
/// NOTE: none of these tests tap "Scan to verify". That button pushes
/// `ScanVerifyScreen`, which (with its default `scannerBuilder`) renders a
/// real `MobileScanner` -- a platform-channel-backed camera widget that
/// isn't available under `flutter test`'s host platform. `ScanVerifyScreen`
/// is instead tested on its own, directly, with an injected fake
/// `scannerBuilder` (see `scan_verify_screen_test.dart`) -- exactly the seam
/// the task asked for so no widget test here ever needs a real camera.
void main() {
  final contactId = DeviceId.fromHex('a1' * 16);

  Future<void> pumpScreen(
    WidgetTester tester, {
    required ContactVerification? verification,
    Identity? identity,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await testOverrides(),
          contactVerificationProvider(
            contactId,
          ).overrideWith((ref) => Stream.value(verification)),
          if (identity != null)
            identityProvider.overrideWith((ref) async => identity),
        ],
        child: MaterialApp(
          home: ContactDetailScreen(contactId: contactId, displayName: 'Bob'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'renders the name, grouped fingerprint, and a "Verified" badge when '
    'the contact is verified',
    (tester) async {
      await pumpScreen(
        tester,
        verification: const ContactVerification(verified: true),
      );

      expect(find.byKey(const Key('contact-detail-screen')), findsOneWidget);
      expect(find.text('Bob'), findsWidgets); // app bar + body title
      expect(find.byKey(const Key('contact-fingerprint')), findsOneWidget);
      expect(find.text(groupedFingerprint(contactId.hex)), findsOneWidget);

      expect(find.byKey(const Key('verified-badge')), findsOneWidget);
      expect(find.text('Verified'), findsOneWidget);
      expect(find.byKey(const Key('key-change-banner')), findsNothing);
    },
  );

  testWidgets(
    'shows a "Not verified" badge when the contact is not verified',
    (tester) async {
      await pumpScreen(
        tester,
        verification: const ContactVerification(verified: false),
      );

      expect(find.byKey(const Key('verified-badge')), findsOneWidget);
      expect(find.text('Not verified'), findsOneWidget);
    },
  );

  testWidgets(
    'treats "no verification row yet" (null) the same as not verified',
    (tester) async {
      await pumpScreen(tester, verification: null);

      expect(find.text('Not verified'), findsOneWidget);
      expect(find.byKey(const Key('key-change-banner')), findsNothing);
    },
  );

  testWidgets(
    'shows a key-change warning banner when keyChangedAt is set',
    (tester) async {
      await pumpScreen(
        tester,
        verification: ContactVerification(
          verified: false,
          keyChangedAt: DateTime.utc(2026, 1, 1),
        ),
      );

      expect(find.byKey(const Key('key-change-banner')), findsOneWidget);
      expect(
        find.textContaining("key changed"),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    '"Show my code" opens a dialog with a QrImageView and my fingerprint '
    'text',
    (tester) async {
      final me = await Identity.generate(displayName: 'Me');
      final myId = await me.deviceId;
      await pumpScreen(
        tester,
        verification: const ContactVerification(verified: false),
        identity: me,
      );

      await tester.tap(find.byKey(const Key('show-my-code-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('my-code-dialog')), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.byKey(const Key('my-code-fingerprint')), findsOneWidget);
      expect(find.text(groupedFingerprint(myId.hex)), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('my-code-dialog')), findsNothing);
    },
  );

  testWidgets(
    'exposes a "Scan to verify" entry point (the camera itself is '
    'device-only and is not exercised by this test)',
    (tester) async {
      await pumpScreen(
        tester,
        verification: const ContactVerification(verified: false),
      );

      expect(find.byKey(const Key('scan-to-verify-button')), findsOneWidget);
      expect(find.text('Scan to verify'), findsOneWidget);
    },
  );
}
