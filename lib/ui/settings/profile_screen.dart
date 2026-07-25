import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/providers.dart';
import '../../core/identity/identity.dart';
import '../../services/contact_verification.dart';
import '../contacts/fingerprint_format.dart';

/// The device profile screen: edit this device's display name, and show its
/// QR code + grouped fingerprint (the same "my code" a contact can scan to
/// verify -- see `MyCodeDialog`).
///
/// Route-pushed from Settings.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _controller = TextEditingController();

  /// Guards the one-time seed of [_controller] from the loaded identity's
  /// `displayName`, so a provider rebuild (e.g. after `_save`'s
  /// `ref.invalidate(identityProvider)`) never clobbers in-progress edits.
  bool _seeded = false;

  bool _canSave = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      setState(() {
        _canSave = _controller.text.trim().isNotEmpty;
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    await ref.read(identityStoreProvider).setDisplayName(trimmed);
    if (!mounted) return;
    // Deliberate, non-obvious cost: chatSystemProvider awaits
    // identityProvider.future, so invalidating it here re-composes the whole
    // chat system — the mesh router/transport/service are disposed (dropping
    // active BLE links and aborting any in-flight transfer) and rebuilt. That
    // rebuild is also what re-announces the new display name. This is the
    // accepted trade-off: the router captures an immutable Identity at
    // construction, so a rename can only propagate by rebuilding it.
    ref.invalidate(identityProvider);
    messenger.showSnackBar(const SnackBar(content: Text('Name updated')));
  }

  @override
  Widget build(BuildContext context) {
    final identityAsync = ref.watch(identityProvider);

    return Scaffold(
      key: const Key('profile-screen'),
      appBar: AppBar(title: const Text('Profile')),
      body: identityAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stackTrace) => const Center(
          key: Key('profile-error-state'),
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text("Couldn't load your profile."),
          ),
        ),
        data: (identity) {
          if (!_seeded) {
            _controller.text = identity.displayName;
            _canSave = _controller.text.trim().isNotEmpty;
            _seeded = true;
          }
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('profile-name-field'),
                  controller: _controller,
                  decoration: const InputDecoration(labelText: 'Display name'),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('profile-save-name'),
                  onPressed: _canSave ? _save : null,
                  child: const Text('Save'),
                ),
                const SizedBox(height: 24),
                _MyCodeSection(identity: identity),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The device QR + grouped fingerprint block -- lifted from `MyCodeDialog`'s
/// `_MyCodeContent`.
class _MyCodeSection extends StatelessWidget {
  const _MyCodeSection({required this.identity});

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
            // QR codes need dark modules on a light background to scan
            // reliably; the app's own theme (light OR dark) must not affect
            // that -- see MyCodeDialog's identical rationale.
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: QrImageView(
                key: const Key('profile-qr'),
                data: code.base64Payload,
                size: 220,
                backgroundColor: Colors.white,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: Colors.black,
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: Colors.black,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              groupedFingerprint(code.fingerprintHex),
              key: const Key('profile-fingerprint'),
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
          ],
        );
      },
    );
  }
}
