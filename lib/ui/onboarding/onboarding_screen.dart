import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;

import '../../app/providers.dart';
import '../../services/permissions.dart';

/// First-launch flow: (1) confirm/edit the display name, (2) walk through
/// the BLE runtime permissions. Shown by `RootGate` whenever the loaded
/// identity has not yet completed onboarding (`onboardedProvider == false`).
///
/// Completing the permissions step calls
/// `IdentityStore.setOnboarded()` + `ref.invalidate(onboardedProvider)`,
/// which is what makes `RootGate` switch to `HomeScreen`.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key, required this.initialDisplayName});

  /// The identity's current display name (set by `loadOrCreate`'s default),
  /// used to prefill the name field so a user who already typed a name in a
  /// previous (interrupted) onboarding attempt doesn't lose it.
  final String initialDisplayName;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

enum _OnboardingStep { name, permissions }

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.initialDisplayName,
  );

  _OnboardingStep _step = _OnboardingStep.name;
  BlePermissionStatus? _permissionStatus;
  bool _requestingPermission = false;
  bool _savingName = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _continueFromName() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;

    setState(() => _savingName = true);
    await ref.read(identityStoreProvider).setDisplayName(name);
    if (!mounted) return;
    setState(() {
      _savingName = false;
      _step = _OnboardingStep.permissions;
    });
  }

  Future<void> _requestPermissions() async {
    setState(() => _requestingPermission = true);
    final status = await ref.read(blePermissionsProvider).request();
    if (!mounted) return;
    setState(() {
      _requestingPermission = false;
      _permissionStatus = status;
    });
  }

  /// Sends the user to this app's OS settings page, for the
  /// `permanentlyDenied` case where the OS will no longer show its own
  /// permission prompt (notably iOS, which never re-prompts once a
  /// permission has been denied once).
  Future<void> _openSettings() async {
    await openAppSettings();
  }

  Future<void> _finish() async {
    await ref.read(identityStoreProvider).setOnboarded();
    // Invalidate BOTH: identityProvider's cached Identity still has the
    // display name from when it was first loaded -- setDisplayName (in
    // _continueFromName) only persisted the new name to storage, it never
    // updated that cached object. Without this, HomeScreen would render
    // with the stale (pre-rename) display name even though onboarding
    // correctly completes.
    ref.invalidate(identityProvider);
    ref.invalidate(onboardedProvider);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome')),
      body: switch (_step) {
        _OnboardingStep.name => _buildNameStep(context),
        _OnboardingStep.permissions => _buildPermissionsStep(context),
      },
    );
  }

  Widget _buildNameStep(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'What should we call you?',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('onboarding-name-field'),
            controller: _nameController,
            decoration: const InputDecoration(
              labelText: 'Display name',
              border: OutlineInputBorder(),
            ),
            textInputAction: TextInputAction.done,
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('onboarding-continue-name-button'),
            onPressed: _savingName ? null : _continueFromName,
            child: const Text('Continue'),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionsStep(BuildContext context) {
    final status = _permissionStatus;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'Bluetooth Chat uses Bluetooth to find and talk to nearby devices. '
            "You'll be asked to allow it — on iPhone and iPad the prompt may "
            'appear the first time the app connects. You can continue now and '
            'grant it whenever you are ready.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 24),
          if (status == BlePermissionStatus.granted) ...[
            const Text(
              key: Key('onboarding-permission-status-granted'),
              'Permissions granted.',
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('onboarding-finish-button'),
              onPressed: _finish,
              child: const Text('Get started'),
            ),
          ] else ...[
            if (status == null)
              FilledButton(
                key: const Key('onboarding-request-permission-button'),
                onPressed: _requestingPermission ? null : _requestPermissions,
                child: const Text('Grant Bluetooth access'),
              )
            else ...[
              Text(
                key: const Key('onboarding-permission-status-denied'),
                status == BlePermissionStatus.permanentlyDenied
                    ? 'Bluetooth permission is off. You can enable it in '
                          'Settings, or continue — the app will ask again the '
                          'first time it uses Bluetooth.'
                    : 'Permission not granted yet. You can try again, or '
                          'continue — the app will ask again the first time it '
                          'uses Bluetooth.',
              ),
              const SizedBox(height: 16),
              if (status == BlePermissionStatus.permanentlyDenied)
                FilledButton(
                  key: const Key('onboarding-open-settings-button'),
                  onPressed: _openSettings,
                  child: const Text('Open Settings'),
                )
              else
                FilledButton(
                  key: const Key('onboarding-retry-permission-button'),
                  onPressed:
                      _requestingPermission ? null : _requestPermissions,
                  child: const Text('Try again'),
                ),
            ],
            const SizedBox(height: 8),
            // Always let the user proceed. The app tolerates Bluetooth being
            // off (the mesh simply won't connect until it's granted/on), and
            // on iOS the real system Bluetooth prompt is triggered by the
            // transport when Home starts it — so gating onboarding on a grant
            // would trap iOS users, for whom permission_handler's Bluetooth
            // request does not reliably show the system prompt.
            TextButton(
              key: const Key('onboarding-continue-anyway-button'),
              onPressed: _finish,
              child: const Text('Continue'),
            ),
          ],
        ],
      ),
    );
  }
}
