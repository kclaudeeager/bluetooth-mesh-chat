import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/identity/device_id.dart';
import '../../data/app_database.dart' hide Contact;
import 'message_bubble.dart';

/// One conversation's message list + input row.
///
/// [conversationId] identifies which conversation to show (via
/// `conversationMessagesProvider.family`). [peerId] distinguishes how
/// sending works: non-null for a DM (send calls `ChatService.sendDm`),
/// null for the shared Nearby broadcast channel (send calls
/// `ChatService.sendNearby`). [title] is resolved by the caller (the Chats
/// or Nearby tab already knows the other party's display name, or
/// `'Nearby'`), so this screen doesn't need to re-resolve it.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({
    super.key,
    required this.conversationId,
    required this.title,
    this.peerId,
  });

  final String conversationId;
  final String title;
  final DeviceId? peerId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() => _sending = true);
    _controller.clear();
    try {
      final chatService = await ref.read(chatServiceProvider.future);
      final peerId = widget.peerId;
      if (peerId != null) {
        await chatService.sendDm(peerId, text);
      } else {
        await chatService.sendNearby(text);
      }
    } catch (_) {
      // ChatService/MessageRepository already reflect a send failure as a
      // persisted 'failed' status on the outgoing row (see
      // ChatService.sendDm), which is the primary signal the user sees via
      // MessageBubble's DeliveryTick. TODO(send-errors): surface a
      // transient snackbar for failures that happen before any row is even
      // persisted (e.g. chatServiceProvider itself failing to resolve).
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollToBottomNextFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final messagesAsync = ref.watch(
      conversationMessagesProvider(widget.conversationId),
    );
    final myIdAsync = ref.watch(myDeviceIdProvider);

    // Auto-scroll to newest whenever this conversation's message list
    // changes (including the very first load) -- not on every unrelated
    // rebuild (e.g. the sending spinner toggling).
    ref.listen<AsyncValue<List<Message>>>(
      conversationMessagesProvider(widget.conversationId),
      (previous, next) {
        final messages = next.value;
        if (messages == null || messages.isEmpty) return;
        _scrollToBottomNextFrame();
      },
    );

    return Scaffold(
      key: const Key('chat-screen'),
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Expanded(
            child: messagesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stackTrace) => const _ChatErrorState(),
              data: (messages) {
                if (messages.isEmpty) {
                  return const Center(
                    key: Key('chat-empty-state'),
                    child: Text('No messages yet — say hello'),
                  );
                }
                final myId = myIdAsync.value;
                return ListView.builder(
                  key: const Key('chat-message-list'),
                  controller: _scrollController,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final message = messages[index];
                    final isMine = myId != null && message.senderId == myId.hex;
                    return MessageBubble(message: message, isMine: isMine);
                  },
                );
              },
            ),
          ),
          const Divider(height: 1),
          _ChatInputRow(
            controller: _controller,
            sending: _sending,
            onSend: _send,
          ),
        ],
      ),
    );
  }
}

class _ChatInputRow extends StatelessWidget {
  const _ChatInputRow({
    required this.controller,
    required this.sending,
    required this.onSend,
  });

  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('chat-input-field'),
                controller: controller,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                decoration: const InputDecoration(
                  hintText: 'Message',
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(24)),
                  ),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              key: const Key('chat-send-button'),
              onPressed: sending ? null : onSend,
              icon: sending
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send),
            ),
          ],
        ),
      ),
    );
  }
}

/// Friendly fallback for a `conversationMessagesProvider` `AsyncError` --
/// never shown the raw exception text.
class _ChatErrorState extends StatelessWidget {
  const _ChatErrorState();

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const Key('chat-error-state'),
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
            const Text(
              "Couldn't load this conversation. Please try again.",
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
