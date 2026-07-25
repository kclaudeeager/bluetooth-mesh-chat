import 'package:bluetooth_chat/services/permissions.dart';
import 'package:bluetooth_chat/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_ble_permissions.dart';
import 'test_harness.dart';

void main() {
  testWidgets(
    'entering a display name and granting permission completes onboarding '
    'and lands on HomeScreen showing the new name',
    (tester) async {
      final blePermissions = FakeBlePermissions(
        requestResult: BlePermissionStatus.granted,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: await testOverrides(blePermissions: blePermissions),
          child: const App(),
        ),
      );
      await tester.pumpAndSettle();

      // Fresh identity, never onboarded -> lands on the onboarding name
      // step, prefilled with the default display name.
      expect(find.byKey(const Key('onboarding-name-field')), findsOneWidget);
      expect(find.text('New Device'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('onboarding-name-field')),
        'Bob',
      );
      await tester.tap(
        find.byKey(const Key('onboarding-continue-name-button')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('onboarding-request-permission-button')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('onboarding-request-permission-button')),
      );
      await tester.pumpAndSettle();

      expect(blePermissions.requestCallCount, 1);
      expect(
        find.byKey(const Key('onboarding-permission-status-granted')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('onboarding-finish-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home-screen')), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.byKey(const Key('onboarding-name-field')), findsNothing);

      await settleDriftWatchTeardown(tester);
    },
  );

  testWidgets(
    'a denied permission shows the denied state with a retry and does not '
    'advance to HomeScreen',
    (tester) async {
      final blePermissions = FakeBlePermissions(
        requestResult: BlePermissionStatus.denied,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: await testOverrides(blePermissions: blePermissions),
          child: const App(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('onboarding-name-field')),
        'Carol',
      );
      await tester.tap(
        find.byKey(const Key('onboarding-continue-name-button')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('onboarding-request-permission-button')),
      );
      await tester.pumpAndSettle();

      expect(blePermissions.requestCallCount, 1);
      expect(
        find.byKey(const Key('onboarding-permission-status-denied')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('onboarding-retry-permission-button')),
        findsOneWidget,
      );
      // Did NOT advance: no finish button, no HomeScreen.
      expect(find.byKey(const Key('onboarding-finish-button')), findsNothing);
      expect(find.byKey(const Key('home-screen')), findsNothing);

      // Retry re-requests (still scripted denied) and stays put.
      await tester.tap(
        find.byKey(const Key('onboarding-retry-permission-button')),
      );
      await tester.pumpAndSettle();
      expect(blePermissions.requestCallCount, 2);
      expect(
        find.byKey(const Key('onboarding-permission-status-denied')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('home-screen')), findsNothing);

      // Scripting a grant for the next attempt and retrying now succeeds
      // and can complete onboarding, proving retry isn't a dead end.
      blePermissions.requestResult = BlePermissionStatus.granted;
      await tester.tap(
        find.byKey(const Key('onboarding-retry-permission-button')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('onboarding-permission-status-granted')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('onboarding-finish-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home-screen')), findsOneWidget);
      expect(find.text('Carol'), findsOneWidget);

      await settleDriftWatchTeardown(tester);
    },
  );

  testWidgets(
    'a permanently-denied permission shows settings-directed copy and an '
    'Open Settings action, and does not advance to HomeScreen',
    (tester) async {
      final blePermissions = FakeBlePermissions(
        requestResult: BlePermissionStatus.permanentlyDenied,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: await testOverrides(blePermissions: blePermissions),
          child: const App(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('onboarding-continue-name-button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('onboarding-request-permission-button')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('onboarding-permission-status-denied')),
        findsOneWidget,
      );
      expect(find.textContaining('Settings'), findsWidgets);

      // The permanentlyDenied state must offer an "Open Settings" action
      // (iOS never re-shows its own permission prompt once denied, so
      // Retry alone would be a dead end) and must not silently advance
      // past the permission gate.
      expect(
        find.byKey(const Key('onboarding-open-settings-button')),
        findsOneWidget,
      );
      expect(find.text('Open Settings'), findsOneWidget);
      expect(find.byKey(const Key('onboarding-finish-button')), findsNothing);
      expect(find.byKey(const Key('home-screen')), findsNothing);

      // A Continue action is offered so the user is never trapped even when
      // permanently denied (the app tolerates Bluetooth-off; iOS re-prompts
      // via the transport when Home starts it).
      expect(
        find.byKey(const Key('onboarding-continue-anyway-button')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Continue proceeds to HomeScreen even when Bluetooth permission is not '
    'granted — the app tolerates Bluetooth being off, and on iOS the real '
    'system prompt is triggered later when the transport starts',
    (tester) async {
      final blePermissions = FakeBlePermissions(
        requestResult: BlePermissionStatus.denied,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: await testOverrides(blePermissions: blePermissions),
          child: const App(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('onboarding-name-field')),
        'Dave',
      );
      await tester.tap(
        find.byKey(const Key('onboarding-continue-name-button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('onboarding-request-permission-button')),
      );
      await tester.pumpAndSettle();

      // Denied — but a Continue action is offered and reaches Home so the
      // user is never trapped at the gate (the iOS-hang fix).
      expect(
        find.byKey(const Key('onboarding-continue-anyway-button')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('onboarding-continue-anyway-button')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home-screen')), findsOneWidget);
      expect(find.text('Dave'), findsOneWidget);

      await settleDriftWatchTeardown(tester);
    },
  );
}
