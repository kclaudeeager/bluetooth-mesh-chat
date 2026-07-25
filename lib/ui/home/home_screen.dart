import 'package:bluetooth_low_energy/bluetooth_low_energy.dart'
    show BluetoothLowEnergyState;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;

import '../../app/providers.dart';
import '../../core/identity/device_id.dart';
import '../../core/mesh/contact_store.dart' show Contact, ContactStore;
import '../../data/app_database.dart' hide Contact;
import '../../services/chat_service.dart' show PeerActivity;
import '../chat/chat_screen.dart';
import '../contacts/contact_detail_screen.dart';
import '../diagnostics/ble_diagnostics_screen.dart';
import '../settings/settings_screen.dart';
import '../share/share_screen.dart';
import '../widgets/delivery_tick.dart';

/// The app's home screen, shown once identity is loaded and onboarding is
/// complete: a **Chats** tab (every conversation, most-recently-active
/// first) and a **Nearby** tab (known contacts + which of them are
/// currently reachable over a direct mesh link, plus an entry into the
/// public Nearby broadcast channel).
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.displayName});

  /// This device's display name (from the loaded [Identity]), shown as the
  /// app bar title.
  final String displayName;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        key: const Key('home-screen'),
        appBar: AppBar(
          title: Text(displayName),
          actions: [
            IconButton(
              key: const Key('home-settings-button'),
              icon: const Icon(Icons.settings_outlined),
              tooltip: 'Settings',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              ),
            ),
            IconButton(
              key: const Key('home-webshare-button'),
              icon: const Icon(Icons.wifi_tethering),
              tooltip: 'Share to anyone (Wi-Fi + QR)',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ShareScreen(),
                  ),
                );
              },
            ),
            IconButton(
              key: const Key('home-ble-diagnostics-button'),
              icon: const Icon(Icons.bluetooth_searching),
              tooltip: 'Bluetooth diagnostics',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const BleDiagnosticsScreen(),
                  ),
                );
              },
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(key: Key('home-tab-chats'), text: 'Chats'),
              Tab(key: Key('home-tab-nearby'), text: 'Nearby'),
            ],
          ),
        ),
        body: const Column(
          children: [
            _BluetoothStatusBanner(),
            Expanded(
              child: TabBarView(children: [_ChatsTab(), _NearbyTab()]),
            ),
          ],
        ),
      ),
    );
  }
}

/// A small always-visible line reporting the live BLE radio state (see
/// [bleRadioStateProvider]), so a user who reaches Home but never gets
/// prompted for the Bluetooth permission (or has it off) has an obvious,
/// in-app explanation instead of a mesh that silently never finds anyone.
///
/// Tapping the `poweredOff`/`unauthorized`/`unavailable` states opens this
/// app's OS settings page ([openAppSettings]) -- the same escape hatch
/// onboarding's permission step already uses. The `poweredOn` state itself
/// isn't tappable (there's nothing to fix).
class _BluetoothStatusBanner extends ConsumerWidget {
  const _BluetoothStatusBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stateAsync = ref.watch(bleRadioStateProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return stateAsync.when(
      // No state yet (still resolving the first snapshot) or the provider
      // itself failed -- neither is worth showing a banner for; the next
      // emission (or the "unavailable" fallback once resolved) takes over.
      loading: () => const SizedBox.shrink(),
      error: (error, stackTrace) => const SizedBox.shrink(),
      data: (state) {
        final info = _bannerInfoFor(state);
        return Material(
          key: const Key('bluetooth-status-banner'),
          color: colorScheme.surfaceContainerHighest,
          child: InkWell(
            onTap: info.tappable ? openAppSettings : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Icon(info.icon, size: 18, color: colorScheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      info.message,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The banner's message/icon/tappability for a given [BluetoothLowEnergyState]
/// snapshot (`null` covers both "not a BLE platform" and "unsupported
/// hardware" -- both collapse to the same "unavailable" message since
/// neither is something the user can act on).
class _BannerInfo {
  const _BannerInfo({
    required this.message,
    required this.tappable,
    required this.icon,
  });

  final String message;
  final bool tappable;
  final IconData icon;
}

_BannerInfo _bannerInfoFor(BluetoothLowEnergyState? state) {
  return switch (state) {
    BluetoothLowEnergyState.poweredOn => const _BannerInfo(
      message: 'Bluetooth on — searching for devices',
      tappable: false,
      icon: Icons.bluetooth_searching,
    ),
    BluetoothLowEnergyState.poweredOff => const _BannerInfo(
      message: 'Bluetooth off — turn it on in Settings',
      tappable: true,
      icon: Icons.bluetooth_disabled,
    ),
    BluetoothLowEnergyState.unauthorized => const _BannerInfo(
      message: 'Bluetooth permission needed — tap to open Settings',
      tappable: true,
      icon: Icons.bluetooth_disabled,
    ),
    BluetoothLowEnergyState.unsupported ||
    BluetoothLowEnergyState.unknown ||
    null => const _BannerInfo(
      message: 'Bluetooth unavailable',
      tappable: false,
      icon: Icons.bluetooth_disabled,
    ),
  };
}

/// The Chats tab: every conversation from [conversationsProvider], each row
/// showing the other party's name, a last-message preview + timestamp, and
/// (when the last message is one of MY outgoing messages) a
/// [DeliveryTick].
class _ChatsTab extends ConsumerWidget {
  const _ChatsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conversationsAsync = ref.watch(conversationsProvider);
    final contactStoreAsync = ref.watch(contactStoreProvider);

    return conversationsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stackTrace) =>
          const _FriendlyError(message: "Couldn't load your chats."),
      data: (conversations) {
        if (conversations.isEmpty) {
          return const Center(
            key: Key('chats-empty-state'),
            child: Text('No chats yet'),
          );
        }
        return ListView.separated(
          key: const Key('chats-list'),
          itemCount: conversations.length,
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) {
            return _ConversationTile(
              conversation: conversations[index],
              contactStore: contactStoreAsync.value,
            );
          },
        );
      },
    );
  }
}

class _ConversationTile extends ConsumerWidget {
  const _ConversationTile({
    required this.conversation,
    required this.contactStore,
  });

  final Conversation conversation;
  final ContactStore? contactStore;

  String get _title {
    if (conversation.kind == 'nearby') return 'Nearby';
    final contactId = conversation.contactId;
    if (contactId == null) return 'Unknown';
    final displayName = contactStore
        ?.byId(DeviceId.fromHex(contactId))
        ?.displayName;
    return displayName ?? _shortHex(contactId);
  }

  void _open(BuildContext context) {
    final contactId = conversation.contactId;
    final peerId = conversation.kind == 'dm' && contactId != null
        ? DeviceId.fromHex(contactId)
        : null;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(
          conversationId: conversation.id,
          title: _title,
          peerId: peerId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messagesAsync = ref.watch(
      conversationMessagesProvider(conversation.id),
    );
    final myIdAsync = ref.watch(myDeviceIdProvider);
    final title = _title;

    // Presence/activity (F4 Task 5) only makes sense for a DM row -- the
    // Nearby broadcast channel has no single peer to report on. Watched
    // conditionally (this tile's `conversation.kind` is fixed for its
    // whole lifetime, so which providers get watched here never changes
    // build-to-build for a given tile).
    final contactId = conversation.contactId;
    final isDm = conversation.kind == 'dm' && contactId != null;
    final activity = isDm
        ? ref.watch(peerActivityProvider(contactId)).value ??
              PeerActivity.stopped
        : PeerActivity.stopped;
    final isOnline = isDm &&
        (ref.watch(onlineContactsProvider).value?.contains(contactId) ??
            false);

    return messagesAsync.when(
      loading: () => ListTile(title: Text(title)),
      error: (error, stackTrace) => ListTile(
        title: Text(title),
        subtitle: const Text("Couldn't load messages"),
      ),
      data: (messages) {
        final last = messages.isEmpty ? null : messages.last;
        final myId = myIdAsync.value;
        final lastIsMine =
            last != null && myId != null && last.senderId == myId.hex;

        final showActivity = isDm && activity != PeerActivity.stopped;

        return ListTile(
          key: Key('conversation-tile-${conversation.id}'),
          leading: isOnline
              ? Container(
                  key: Key('chats-online-dot-$contactId'),
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.green,
                  ),
                )
              : null,
          title: Text(title),
          subtitle: showActivity
              ? Text(
                  activity == PeerActivity.recording
                      ? 'recording voice…'
                      : 'typing…',
                  key: Key('chats-activity-$contactId'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )
              : Text(
                  last?.body ?? 'No messages yet',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          trailing: last == null
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _formatClockTime(last.createdAt),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    if (lastIsMine) ...[
                      const SizedBox(height: 4),
                      DeliveryTick(status: last.status),
                    ],
                  ],
                ),
          onTap: () => _open(context),
        );
      },
    );
  }
}

/// The Nearby tab: an entry into the shared Nearby broadcast channel, plus
/// every known contact ([NearbyState.contacts]) with a "reachable"
/// indicator derived from [NearbyState.reachableContactIds].
class _NearbyTab extends ConsumerWidget {
  const _NearbyTab();

  Future<void> _openNearbyChannel(BuildContext context, WidgetRef ref) async {
    final messageRepository = await ref.read(messageRepositoryProvider.future);
    final convo = await messageRepository.ensureNearby();
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(conversationId: convo.id, title: 'Nearby'),
      ),
    );
  }

  Future<void> _openDm(
    BuildContext context,
    WidgetRef ref,
    Contact contact,
  ) async {
    final messageRepository = await ref.read(messageRepositoryProvider.future);
    final convo = await messageRepository.ensureDm(contact.id);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(
          conversationId: convo.id,
          title: contact.displayName,
          peerId: contact.id,
        ),
      ),
    );
  }

  /// A minimal entry point into fingerprint verification (Phase 2b Task
  /// 5): long-press a known contact to open [ContactDetailScreen], without
  /// disturbing the tap-to-chat gesture already wired to this tile.
  void _openContactDetail(BuildContext context, Contact contact) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ContactDetailScreen(
          contactId: contact.id,
          displayName: contact.displayName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nearbyAsync = ref.watch(nearbyStateProvider);

    return nearbyAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stackTrace) =>
          const _FriendlyError(message: "Couldn't load nearby devices."),
      data: (state) {
        return ListView(
          key: const Key('nearby-list'),
          children: [
            ListTile(
              key: const Key('nearby-broadcast-tile'),
              leading: const Icon(Icons.campaign_outlined),
              title: const Text('Nearby'),
              subtitle: const Text('Public broadcast channel'),
              onTap: () => _openNearbyChannel(context, ref),
            ),
            const Divider(height: 1),
            if (state.contacts.isEmpty)
              const Padding(
                key: Key('nearby-empty-state'),
                padding: EdgeInsets.all(24),
                child: Text(
                  'No known contacts yet. Devices you discover over '
                  'Bluetooth will appear here.',
                  textAlign: TextAlign.center,
                ),
              )
            else
              ...state.contacts.map(
                (contact) => ListTile(
                  key: Key('nearby-contact-tile-${contact.id.hex}'),
                  leading: CircleAvatar(
                    child: Text(
                      contact.displayName.isNotEmpty
                          ? contact.displayName[0].toUpperCase()
                          : '?',
                    ),
                  ),
                  title: Text(contact.displayName),
                  subtitle: Text(
                    state.reachableContactIds.contains(contact.id.hex)
                        ? 'Reachable now'
                        : 'Not in range',
                  ),
                  trailing: Icon(
                    Icons.circle,
                    size: 12,
                    color: state.reachableContactIds.contains(contact.id.hex)
                        ? Theme.of(context).colorScheme.tertiary
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
                  onTap: () => _openDm(context, ref, contact),
                  onLongPress: () => _openContactDetail(context, contact),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Friendly fallback for a provider `AsyncError` on either tab -- never
/// shows the raw exception text.
class _FriendlyError extends StatelessWidget {
  const _FriendlyError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const Key('home-error-state'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 40,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

String _shortHex(String hex) => hex.length >= 8 ? hex.substring(0, 8) : hex;

/// Formats [epochMillis] as a bare 24h `HH:mm` clock time, matching
/// `message_bubble.dart`'s formatting.
String _formatClockTime(int epochMillis) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMillis);
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}
