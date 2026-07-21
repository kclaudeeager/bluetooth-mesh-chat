import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/providers.dart';
import '../../core/identity/identity.dart';
import '../../services/contact_verification.dart';
import 'fingerprint_format.dart';

/// "Show my code": a QR of this device's [AnnouncePayload] (spec §5's
/// "each user shows a QR of their full public keys + fingerprint") plus the
/// same fingerprint as grouped hex text, for someone to compare by eye if
/// they can't scan.
///
/// Shown via `showDialog(context: context, builder: (_) => const
/// MyCodeDialog())` from the Contact Detail screen.
class MyCodeDialog extends ConsumerWidget {
  const MyCodeDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identityAsync = ref.watch(identityProvider);

    return AlertDialog(
      key: const Key('my-code-dialog'),
      title: const Text('My code'),
      content: SizedBox(
        width: 260,
        child: identityAsync.when(
          loading: () => const SizedBox(
            height: 260,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, stackTrace) => const SizedBox(
            height: 100,
            child: Center(child: Text("Couldn't load your identity.")),
          ),
          data: (identity) => _MyCodeContent(identity: identity),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _MyCodeContent extends StatelessWidget {
  const _MyCodeContent({required this.identity});

  final Identity identity;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<MyCode>(
      future: myCodeFor(identity),
      builder: (context, snapshot) {
        final code = snapshot.data;
        if (code == null) {
          return const SizedBox(
            height: 260,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(
              key: const Key('my-code-qr'),
              data: code.base64Payload,
              size: 220,
              backgroundColor: Colors.transparent,
            ),
            const SizedBox(height: 16),
            Text(
              groupedFingerprint(code.fingerprintHex),
              key: const Key('my-code-fingerprint'),
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
          ],
        );
      },
    );
  }
}
