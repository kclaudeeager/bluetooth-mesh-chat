import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/identity/device_id.dart';
import 'fingerprint_format.dart';
import 'my_code_dialog.dart';
import 'scan_verify_screen.dart';

/// Contact detail (spec §10.5): name, fingerprint, a verified badge, a
/// key-change warning banner when applicable, and the two QR trust actions
/// -- "Show my code" (a dialog with my own QR + fingerprint) and "Scan to
/// verify" (the camera flow, see [ScanVerifyScreen]).
///
/// [displayName] is passed in by the caller (whoever already has a
/// `Contact` -- the Nearby tab, in this app) rather than re-resolved here,
/// matching `ChatScreen`'s `title` convention; live verification state
/// (verified/key-changed) is read reactively via [contactVerificationProvider].
class ContactDetailScreen extends ConsumerWidget {
  const ContactDetailScreen({
    super.key,
    required this.contactId,
    required this.displayName,
  });

  final DeviceId contactId;
  final String displayName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final verificationAsync = ref.watch(contactVerificationProvider(contactId));
    final theme = Theme.of(context);

    return Scaffold(
      key: const Key('contact-detail-screen'),
      appBar: AppBar(title: Text(displayName)),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Center(
            child: CircleAvatar(
              radius: 36,
              child: Text(
                displayName.isNotEmpty ? displayName[0].toUpperCase() : '?',
                style: theme.textTheme.headlineMedium,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(displayName, style: theme.textTheme.titleLarge),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(
              groupedFingerprint(contactId.hex),
              key: const Key('contact-fingerprint'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Center(
            child: verificationAsync.when(
              data: (verification) => _VerifiedBadge(
                verified: verification?.verified ?? false,
              ),
              loading: () => const SizedBox.shrink(),
              error: (error, stackTrace) =>
                  const _VerifiedBadge(verified: false),
            ),
          ),
          verificationAsync.maybeWhen(
            data: (verification) => verification?.keyChangedAt == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: _KeyChangeBanner(
                      changedAt: verification!.keyChangedAt!,
                    ),
                  ),
            orElse: () => const SizedBox.shrink(),
          ),
          const SizedBox(height: 32),
          FilledButton.icon(
            key: const Key('show-my-code-button'),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const MyCodeDialog(),
            ),
            icon: const Icon(Icons.qr_code),
            label: const Text('Show my code'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('scan-to-verify-button'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ScanVerifyScreen()),
            ),
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan to verify'),
          ),
        ],
      ),
    );
  }
}

/// Green check when verified; a neutral "not verified" pill otherwise.
class _VerifiedBadge extends StatelessWidget {
  const _VerifiedBadge({required this.verified});

  final bool verified;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Chip(
      key: const Key('verified-badge'),
      avatar: Icon(
        verified ? Icons.verified : Icons.help_outline,
        color: verified ? colorScheme.tertiary : colorScheme.onSurfaceVariant,
        size: 18,
      ),
      label: Text(verified ? 'Verified' : 'Not verified'),
    );
  }
}

/// Shown when a contact's key has changed since it was last seen (spec §5:
/// "a contact's key changing triggers a prominent warning and clears
/// verified").
class _KeyChangeBanner extends StatelessWidget {
  const _KeyChangeBanner({required this.changedAt});

  final DateTime changedAt;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      key: const Key('key-change-banner'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: colorScheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              "This contact's key changed — re-verify to keep trusting them.",
              style: TextStyle(color: colorScheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}
