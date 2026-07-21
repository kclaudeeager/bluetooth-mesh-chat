import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../services/identity_store.dart';
import 'home/home_screen.dart';
import 'identity_recovery_screen.dart';
import 'onboarding/onboarding_screen.dart';

/// The app's single top-level gate, mounted as `App.home`.
///
/// Watches [identityProvider] and (once identity is loaded)
/// [onboardedProvider] to decide what the user sees:
///
/// - [identityProvider] loading -> a splash screen.
/// - [identityProvider] `AsyncError` with an [IdentityCorruptedException]
///   -> [IdentityRecoveryScreen] (offers a destructive reset-and-regenerate
///   action).
/// - [identityProvider] `AsyncError` with any other error -> a generic
///   error screen.
/// - identity loaded but [onboardedProvider] is `false` -> [OnboardingScreen].
/// - identity loaded and onboarded -> [HomeScreen].
class RootGate extends ConsumerWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identityAsync = ref.watch(identityProvider);

    return identityAsync.when(
      loading: () => const _SplashScreen(),
      error: (error, stackTrace) {
        if (error is IdentityCorruptedException) {
          return const IdentityRecoveryScreen();
        }
        return _GenericErrorScreen(error: error);
      },
      data: (identity) {
        final onboardedAsync = ref.watch(onboardedProvider);
        return onboardedAsync.when(
          loading: () => const _SplashScreen(),
          error: (error, stackTrace) => _GenericErrorScreen(error: error),
          data: (onboarded) {
            if (!onboarded) {
              return OnboardingScreen(
                initialDisplayName: identity.displayName,
              );
            }
            return HomeScreen(displayName: identity.displayName);
          },
        );
      },
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      key: Key('splash-screen'),
      body: Center(child: CircularProgressIndicator()),
    );
  }
}

/// Fallback for any [identityProvider]/[onboardedProvider] failure that
/// isn't [IdentityCorruptedException] (e.g. the secure-storage plugin
/// itself failing to initialize) — not expected in normal operation, but
/// shown rather than leaving the user on an infinite splash.
class _GenericErrorScreen extends StatelessWidget {
  const _GenericErrorScreen({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('generic-error-screen'),
      appBar: AppBar(title: const Text('Something went wrong')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('$error', textAlign: TextAlign.center),
        ),
      ),
    );
  }
}
