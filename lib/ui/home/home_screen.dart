import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/identity/device_id.dart';
import '../../core/mesh/contact_store.dart' show Contact, ContactStore;
import '../../data/app_database.dart' hide Contact;
import '../chat/chat_screen.dart';
import '../contacts/contact_detail_screen.dart';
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
          bottom: const TabBar(
            tabs: [
              Tab(key: Key('home-tab-chats'), text: 'Chats'),
              Tab(key: Key('home-tab-nearby'), text: 'Nearby'),
            ],
          ),
        ),
        body: const TabBarView(children: [_ChatsTab(), _NearbyTab()]),
      ),
    );
  }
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

        return ListTile(
          key: Key('conversation-tile-${conversation.id}'),
          title: Text(title),
          subtitle: Text(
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
