import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';

/// Shown by `RootGate` when [identityProvider] resolves to an
/// `AsyncError` whose error `is IdentityCorruptedException` — the
/// persisted identity blob exists but could not be decoded.
///
/// Offers a single "Reset identity" action. This is destructive: it
/// deletes the unreadable blob and lets the next `loadOrCreate` mint a
/// brand-new identity (new `deviceId`, new keys), which is why the copy
/// on this screen states plainly that every existing contact will need to
/// re-verify this device afterwards. There is no way to recover the old
/// identity once the blob is genuinely corrupted (see
/// `IdentityCorruptedException`'s doc) — this is the only escape hatch.
class IdentityRecoveryScreen extends ConsumerStatefulWidget {
  const IdentityRecoveryScreen({super.key});

  @override
  ConsumerState<IdentityRecoveryScreen> createState() =>
      _IdentityRecoveryScreenState();
}

class _IdentityRecoveryScreenState
    extends ConsumerState<IdentityRecoveryScreen> {
  bool _resetting = false;

  Future<void> _resetIdentity() async {
    setState(() => _resetting = true);
    await ref.read(identityStoreProvider).reset();
    // A reset identity is, by definition, not onboarded yet — invalidate
    // both so RootGate re-evaluates from a clean slate once the new
    // identity is generated.
    ref.invalidate(identityProvider);
    ref.invalidate(onboardedProvider);
    // Deliberately no further setState: once identityProvider resolves,
    // RootGate replaces this whole screen, so there is nothing left to
    // reflect a "done resetting" state on.
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('identity-recovery-screen'),
      appBar: AppBar(title: const Text('Identity problem')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.error_outline,
              size: 48,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 16),
            const Text(
              'Your device identity could not be read. This usually means '
              'the secure storage on this device was corrupted or reset '
              'outside of the app.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Text(
              'Resetting will create a brand-new identity. Every existing '
              'contact will see this device as a stranger and must '
              're-verify it before you can chat again.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('identity-recovery-reset-button'),
              onPressed: _resetting ? null : _resetIdentity,
              child: _resetting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Reset identity'),
            ),
          ],
        ),
      ),
    );
  }
}
