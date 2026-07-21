import 'dart:async';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/services/identity_store.dart';
import 'package:bluetooth_chat/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_secure_storage.dart';
import 'test_harness.dart';

/// `IdentityStore`'s private secure-storage key, duplicated here the same
/// way `test/services/identity_store_test.dart` and
/// `test/app/providers_test.dart` do, to plant a corrupted blob directly.
const _identityKey = 'identity.v1';

void main() {
  testWidgets(
    'identity loading shows a splash screen',
    (tester) async {
      // A FutureProvider override that never completes keeps
      // identityProvider in its initial AsyncLoading state indefinitely.
      final neverCompletes = Completer<Identity>();
      addTearDown(() {
        // Avoid an "unhandled exception"/leak lint if anything ever awaits
        // this; nothing does, but complete it defensively at teardown.
        if (!neverCompletes.isCompleted) {
          neverCompletes.complete(
            Identity.generate(displayName: 'unused'),
          );
        }
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...testOverrides(),
            identityProvider.overrideWith((ref) => neverCompletes.future),
          ],
          child: const App(),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('splash-screen')), findsOneWidget);
      expect(find.byKey(const Key('onboarding-name-field')), findsNothing);
      expect(find.byKey(const Key('home-screen')), findsNothing);
    },
  );

  testWidgets(
    'a corrupted identity blob shows the recovery screen, and tapping '
    'Reset identity clears storage and regenerates a fresh identity',
    (tester) async {
      final storage = FakeSecureStorage();
      await storage.write(
        key: _identityKey,
        value: 'not valid json at all',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: testOverrides(storage: storage),
          child: const App(),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('identity-recovery-screen')),
        findsOneWidget,
      );
      expect(find.textContaining('re-verify'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('identity-recovery-reset-button')),
      );
      await tester.pumpAndSettle();

      // The recovery screen is gone; since a freshly-regenerated identity
      // is never onboarded, RootGate now shows onboarding.
      expect(
        find.byKey(const Key('identity-recovery-screen')),
        findsNothing,
      );
      expect(find.byKey(const Key('onboarding-name-field')), findsOneWidget);

      // Confirm the reset path really did clear + regenerate storage
      // (not just navigate away for some unrelated reason): the blob is
      // valid JSON now, distinct from the corrupted value.
      final newBlob = storage.contents[_identityKey];
      expect(newBlob, isNotNull);
      expect(newBlob, isNot('not valid json at all'));
    },
  );

  testWidgets(
    'an identityProvider error that is NOT IdentityCorruptedException '
    'shows a generic error screen, not the recovery screen',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...testOverrides(),
            identityProvider.overrideWith(
              (ref) => Future<Identity>.error(StateError('boom')),
            ),
          ],
          child: const App(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('generic-error-screen')), findsOneWidget);
      expect(
        find.byKey(const Key('identity-recovery-screen')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'an already-onboarded identity goes straight to HomeScreen',
    (tester) async {
      final storage = FakeSecureStorage();
      final store = IdentityStore(storage);
      await store.loadOrCreate(defaultDisplayName: () => 'Alice');
      await store.setOnboarded();

      await tester.pumpWidget(
        ProviderScope(
          overrides: testOverrides(storage: storage),
          child: const App(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home-screen')), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('No chats yet'), findsOneWidget);
      expect(find.byKey(const Key('onboarding-name-field')), findsNothing);
    },
  );
}
