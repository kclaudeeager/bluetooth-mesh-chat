import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/preferences.dart';
import '../../app/providers.dart';
import '../../data/file_storage.dart';
import 'profile_screen.dart';

/// Total bytes currently used by received files, combining
/// [fileStorageDirectoryProvider] with a throwaway [FileStorage] built just
/// to read the size of what's on disk -- mirrors the composition
/// [chatSystemProvider] itself does when building the "real" `FileStorage`,
/// but this one is deliberately its own tiny `autoDispose` provider (rather
/// than a projection of `chatSystemProvider`) so [SettingsScreen] can
/// [Ref.invalidate] just this after "Clear received files" without
/// disturbing the rest of the wired system.
final settingsStorageUsageProvider = FutureProvider.autoDispose<int>((
  ref,
) async {
  final dir = await ref.watch(fileStorageDirectoryProvider.future);
  return FileStorage(dir).receivedBytesUsed();
});

/// `bytes` formatted as a one-decimal megabyte figure, e.g. `1.0`, `12.3`.
String _formatMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

/// The app's settings screen: profile entry point, on-disk storage usage +
/// a clear action, appearance (theme mode), privacy toggles, and a danger
/// zone with destructive actions -- each gated behind a confirm dialog so a
/// stray tap can never delete anything.
///
/// Route-pushed from Home's gear icon.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identityAsync = ref.watch(identityProvider);
    final usageAsync = ref.watch(settingsStorageUsageProvider);
    final themeMode = ref.watch(themeModeProvider);
    final typingEnabled = ref.watch(typingIndicatorsEnabledProvider);
    final viewOnceDefault = ref.watch(viewOnceDefaultProvider);
    final sendMediaOverWifi = ref.watch(sendMediaOverWifiProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      key: const Key('settings-screen'),
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            key: const Key('settings-profile-tile'),
            leading: const Icon(Icons.person_outline),
            title: Text(identityAsync.value?.displayName ?? 'Profile'),
            subtitle: const Text('Name, QR code, fingerprint'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ProfileScreen()),
            ),
          ),
          const Divider(),
          const _SectionHeader('Storage'),
          ListTile(
            key: const Key('settings-storage-usage'),
            leading: const Icon(Icons.storage_outlined),
            title: const Text('Storage usage'),
            subtitle: Text(
              usageAsync.when(
                data: (bytes) =>
                    '${_formatMb(bytes)} MB used by received files',
                loading: () => 'Calculating…',
                error: (error, stackTrace) =>
                    'Unable to calculate storage usage',
              ),
            ),
          ),
          ListTile(
            key: const Key('settings-clear-files'),
            leading: const Icon(Icons.delete_sweep_outlined),
            title: const Text('Clear received files'),
            subtitle: const Text(
              'Deletes locally saved copies; they cannot be re-downloaded',
            ),
            onTap: () => _confirmClearFiles(context, ref),
          ),
          const Divider(),
          const _SectionHeader('Appearance'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: SegmentedButton<ThemeMode>(
              key: const Key('settings-theme-mode'),
              segments: const [
                ButtonSegment(value: ThemeMode.system, label: Text('System')),
                ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
              ],
              selected: {themeMode},
              onSelectionChanged: (selection) {
                ref.read(themeModeProvider.notifier).set(selection.first);
              },
            ),
          ),
          const Divider(),
          const _SectionHeader('Privacy'),
          SwitchListTile(
            key: const Key('settings-typing-toggle'),
            title: const Text('Send typing & recording indicators'),
            value: typingEnabled,
            onChanged: (enabled) => ref
                .read(typingIndicatorsEnabledProvider.notifier)
                .set(enabled),
          ),
          SwitchListTile(
            key: const Key('settings-view-once-toggle'),
            title: const Text('Send media as view-once by default'),
            value: viewOnceDefault,
            onChanged: (enabled) =>
                ref.read(viewOnceDefaultProvider.notifier).set(enabled),
          ),
          const Divider(),
          const _SectionHeader('Transfers'),
          SwitchListTile(
            key: const Key('settings-wifi-transfer-toggle'),
            title: const Text('Send media over Wi-Fi when available'),
            subtitle: const Text(
              'Faster transfers on the same network; falls back to Bluetooth',
            ),
            value: sendMediaOverWifi,
            onChanged: (enabled) =>
                ref.read(sendMediaOverWifiProvider.notifier).set(enabled),
          ),
          const Divider(),
          _SectionHeader('Danger zone', color: colorScheme.error),
          ListTile(
            key: const Key('settings-delete-chats'),
            leading: Icon(
              Icons.delete_forever_outlined,
              color: colorScheme.error,
            ),
            title: Text(
              'Delete all chats',
              style: TextStyle(color: colorScheme.error),
            ),
            onTap: () => _confirmDeleteChats(context, ref),
          ),
          ListTile(
            key: const Key('settings-reset-identity'),
            leading: Icon(
              Icons.warning_amber_outlined,
              color: colorScheme.error,
            ),
            title: Text(
              'Reset identity',
              style: TextStyle(color: colorScheme.error),
            ),
            subtitle: const Text(
              'Deletes your keys — contacts must re-verify you',
            ),
            onTap: () => _confirmResetIdentity(context, ref),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClearFiles(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('confirm-clear-files'),
        title: const Text('Clear received files?'),
        content: const Text(
          'Locally saved copies of received files will be deleted. They '
          'cannot be re-downloaded.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!context.mounted) return;

    final dir = await ref.read(fileStorageDirectoryProvider.future);
    if (!context.mounted) return;
    final fileRepository = await ref.read(fileRepositoryProvider.future);
    if (!context.mounted) return;
    await FileStorage(dir).clearReceived();
    await fileRepository.clearLocalPaths();
    if (!context.mounted) return;
    ref.invalidate(settingsStorageUsageProvider);

    if (!context.mounted) return;
    messenger.showSnackBar(
      const SnackBar(content: Text('Received files cleared')),
    );
  }

  Future<void> _confirmDeleteChats(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('confirm-delete-chats'),
        title: const Text('Delete all chats?'),
        content: const Text(
          'Every conversation and message on this device will be deleted. '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!context.mounted) return;

    final messageRepository = await ref.read(messageRepositoryProvider.future);
    if (!context.mounted) return;
    await messageRepository.deleteAllChats();

    if (!context.mounted) return;
    messenger.showSnackBar(const SnackBar(content: Text('All chats deleted')));
  }

  Future<void> _confirmResetIdentity(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final navigator = Navigator.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('confirm-reset-identity'),
        title: const Text('Reset identity?'),
        content: const Text(
          'This deletes your keys and creates a brand-new identity. Every '
          'existing contact will need to re-verify this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!context.mounted) return;

    await ref.read(identityStoreProvider).reset();
    if (!context.mounted) {
      // reset() has already completed -- the persisted identity blob is
      // gone and this is durable on disk -- but the screen was unmounted
      // while we awaited it, so `ref` is disposed and calling
      // ref.invalidate here would throw a StateError rather than silently
      // no-op. We deliberately return without invalidating. This does not
      // strand the app: the reset is durable on disk, so the next app launch
      // reads the clean (reset) state. Note identityProvider/onboardedProvider
      // are non-autoDispose FutureProviders — without this invalidate they
      // keep serving the CACHED pre-reset identity for the rest of THIS
      // session, so the guaranteed recovery point is the next launch, not a
      // spontaneous mid-session re-resolve. Acceptable: this branch is only
      // reached if Settings is unmounted during the sub-millisecond reset()
      // await.
      return;
    }
    // A reset identity is, by definition, not onboarded yet -- invalidate
    // both so RootGate re-evaluates from a clean slate once the new
    // identity is generated, the same sequence
    // `identity_recovery_screen.dart` uses.
    ref.invalidate(identityProvider);
    ref.invalidate(onboardedProvider);

    if (!context.mounted) return;
    navigator.popUntil((route) => route.isFirst);
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title, {this.color});

  final String title;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: color ?? Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
