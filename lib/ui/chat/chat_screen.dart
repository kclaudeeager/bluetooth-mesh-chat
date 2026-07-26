import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/preferences.dart';
import '../../app/providers.dart';
import '../../core/identity/device_id.dart';
import '../../data/app_database.dart' hide Contact;
import '../../services/chat_service.dart' show PeerActivity;
import '../../services/voice_recorder.dart';
import '../media/media_viewer_screen.dart' show ViewerKind, viewerKindFor;
import 'file_card.dart';
import 'message_bubble.dart';
import 'pre_send_media_sheet.dart';
import 'view_once_bubble.dart';
import 'voice_message_bubble.dart';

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

  /// Thin, device-tested glue: picks a file (via the `file_picker` plugin,
  /// so this is NOT widget-tested -- see `ChatService.sendFileDm`, which
  /// carries the actual, unit-tested send orchestration this just calls
  /// into) and sends it as a file attachment in this DM. DM-only (mirrors
  /// [_send]'s peerId branch); [widget.peerId] is guaranteed non-null by
  /// the attach button only being shown/enabled for a DM (see
  /// `_ChatInputRow`).
  Future<void> _attach() async {
    final peerId = widget.peerId;
    if (peerId == null || _sending) return;

    setState(() => _sending = true);
    try {
      final result = await FilePicker.pickFiles();
      final files = result?.files ?? const [];
      if (files.isEmpty) return;
      final picked = files.first;
      final bytes = await picked.readAsBytes();
      final mime = mimeTypeForFileName(picked.name);

      // F8: pre-send sheet — per-send view-once toggle + optional caption.
      if (!mounted) return;
      final options = await PreSendMediaSheet.show(
        context,
        bytes: bytes,
        name: picked.name,
        mime: mime,
        canViewOnce: attachmentCanViewOnce(mime),
        defaultViewOnce: ref.read(viewOnceDefaultProvider),
      );
      if (options == null) return; // discarded

      final chatService = await ref.read(chatServiceProvider.future);
      await chatService.sendFileDm(
        to: peerId,
        name: picked.name,
        mime: mime,
        bytes: bytes,
        viewOnce: options.viewOnce,
        caption: options.caption,
      );
    } catch (_) {
      // Mirrors _send's posture: a failure this early (before any message
      // row exists) has no persisted row to show a status on; a failure
      // inside sendFileDm itself still leaves a message row the file
      // card's failed state will reflect.
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Thin, device-tested glue mirroring [_attach]: snaps a photo (via the
  /// `image_picker` plugin's camera source, so this is NOT widget-tested)
  /// and sends it as a file attachment in this DM, same as any other
  /// attachment -- `ChatService.sendFileDm` carries the actual, unit-tested
  /// send orchestration this just calls into. DM-only (mirrors [_attach]);
  /// [widget.peerId] is guaranteed non-null by the camera button only being
  /// shown for a DM (see `_ChatInputRow`).
  ///
  /// SCOPE (P3 Task 6b): photo capture only (`image/jpeg`). Video capture is
  /// deliberately out of scope -- large video files are slow to move over
  /// BLE's low throughput.
  Future<void> _capturePhoto() async {
    final peerId = widget.peerId;
    if (peerId == null || _sending) return;

    setState(() => _sending = true);
    try {
      // Downscale + compress at capture time. Full-resolution phone photos
      // are several MB, which over the chunked BLE mesh would take minutes;
      // capping the long edge at 1600px + JPEG q85 brings a photo down to a
      // few hundred KB while staying perfectly legible on a phone screen.
      final shot = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (shot == null) return;
      final bytes = await shot.readAsBytes();
      final photoName = 'photo-${DateTime.now().millisecondsSinceEpoch}.jpg';

      // F8: pre-send sheet — per-send view-once toggle + optional caption.
      if (!mounted) return;
      final options = await PreSendMediaSheet.show(
        context,
        bytes: bytes,
        name: photoName,
        mime: 'image/jpeg',
        canViewOnce: attachmentCanViewOnce('image/jpeg'),
        defaultViewOnce: ref.read(viewOnceDefaultProvider),
      );
      if (options == null) return; // discarded

      final chatService = await ref.read(chatServiceProvider.future);
      await chatService.sendFileDm(
        to: peerId,
        name: photoName,
        mime: 'image/jpeg',
        bytes: bytes,
        viewOnce: options.viewOnce,
        caption: options.caption,
      );
    } catch (_) {
      // Mirrors _attach's posture: a failure this early (before any message
      // row exists) has no persisted row to show a status on; a failure
      // inside sendFileDm itself still leaves a message row the file
      // card's failed state will reflect.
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

    final peerId = widget.peerId;

    return Scaffold(
      key: const Key('chat-screen'),
      appBar: AppBar(
        title: peerId == null
            ? Text(widget.title)
            : _ChatAppBarTitle(title: widget.title, peerHex: peerId.hex),
      ),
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
                    if (message.kind == 'file') {
                      return _FileMessage(
                        message: message,
                        isMine: isMine,
                        onRetry: () async {
                          final chatService =
                              await ref.read(chatServiceProvider.future);
                          await chatService.resendMessage(message.id);
                        },
                      );
                    }
                    return MessageBubble(
                      message: message,
                      isMine: isMine,
                      onRetry: () async {
                        final chatService =
                            await ref.read(chatServiceProvider.future);
                        await chatService.resendMessage(message.id);
                      },
                    );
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
            onAttach: widget.peerId == null ? null : _attach,
            onCamera: widget.peerId == null ? null : _capturePhoto,
            peerId: widget.peerId,
          ),
        ],
      ),
    );
  }
}

/// DM app bar title (F4 Task 5): the conversation [title] plus a live
/// presence/activity subtitle keyed `chat-peer-status` -- `'recording
/// voice…'` beats `'typing…'` beats `'online'` (in that priority order,
/// matching how urgent/specific the signal is), and nothing at all
/// ([SizedBox.shrink]) once the peer is neither active nor known online.
/// Only ever constructed for a DM ([ChatScreen] passes `peerId!.hex`) --
/// the Nearby broadcast channel has no single peer to show a status for.
class _ChatAppBarTitle extends ConsumerWidget {
  const _ChatAppBarTitle({required this.title, required this.peerHex});

  final String title;
  final String peerHex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity =
        ref.watch(peerActivityProvider(peerHex)).value ?? PeerActivity.stopped;
    final online =
        ref.watch(onlineContactsProvider).value?.contains(peerHex) ?? false;

    String? status;
    if (activity == PeerActivity.recording) {
      status = 'recording voice…';
    } else if (activity == PeerActivity.typing) {
      status = 'typing…';
    } else if (online) {
      status = 'online';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title),
        status == null
            ? const SizedBox.shrink()
            : Text(
                status,
                key: const Key('chat-peer-status'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
      ],
    );
  }
}

/// Renders one `kind:'file'` chat message: a view-once file (F5 -- see
/// [ViewOnceBubble]) as a [ViewOnceBubble], an `audio/*` file (a voice note
/// -- see the P3 Task 6 brief) as a [VoiceMessageBubble], anything else as
/// the existing [FileCard].
///
/// The mime/`viewOnce`/`state`/`viewedAt` all live on the `files` row, not
/// the `Message` itself, so this watches `fileTransferProgressProvider(
/// fileId)` just to read them and pick the right child -- [FileCard]/
/// [VoiceMessageBubble]/[ViewOnceBubble] each watch (or, for
/// [ViewOnceBubble], are simply handed) the same (family-cached, so this
/// isn't a second subscription) row again for their own rendering. Before
/// any row exists yet (e.g. the brief instant between `sendFileDm` creating
/// the message and the transfer's first progress event landing), this
/// falls back to [FileCard] -- the same "no row yet" placeholder it already
/// shows for a non-audio file.
///
/// ## View-once dispatch (F5 Task 6)
///
/// `row.viewOnce == true` wins over the audio/FileCard split for ANY
/// mime -- a view-once voice note still renders as [ViewOnceBubble], never
/// [VoiceMessageBubble] (view-once files never get a preview of any kind).
/// But it only takes over once `row.state == 'complete'` OR
/// `row.viewedAt != null`: while a view-once file is still
/// offering/accepted/transferring, this falls through to the ordinary
/// [FileCard]/[VoiceMessageBubble] progress rendering (which never shows a
/// thumbnail for an incomplete file anyway), so in-flight progress keeps
/// working without [ViewOnceBubble] having to duplicate it.
class _FileMessage extends ConsumerWidget {
  const _FileMessage({
    required this.message,
    required this.isMine,
    this.onRetry,
  });

  final Message message;
  final bool isMine;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fileId = message.fileId;
    final rowAsync = fileId == null
        ? const AsyncValue<FileRow?>.data(null)
        : ref.watch(fileTransferProgressProvider(fileId));

    final row = rowAsync.value;
    if (row != null &&
        row.viewOnce &&
        (row.state == 'complete' || row.viewedAt != null)) {
      return ViewOnceBubble(message: message, isMine: isMine, row: row);
    }

    final mime = row?.mime;
    if (mime != null && mime.startsWith('audio/')) {
      return VoiceMessageBubble(message: message, isMine: isMine);
    }
    return FileCard(message: message, isMine: isMine, onRetry: onRetry);
  }
}

class _ChatInputRow extends ConsumerStatefulWidget {
  const _ChatInputRow({
    required this.controller,
    required this.sending,
    required this.onSend,
    this.onAttach,
    this.onCamera,
    this.peerId,
  });

  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;

  /// Attaches a file to this DM (see `_ChatScreenState._attach`). `null`
  /// for the Nearby broadcast channel (file send is DM-only -- see the P3
  /// Task 5 brief), in which case no attach button is shown at all.
  final VoidCallback? onAttach;

  /// Snaps a photo and sends it to this DM (see
  /// `_ChatScreenState._capturePhoto`). `null` for the Nearby broadcast
  /// channel (camera capture is DM-only, same posture as [onAttach] -- see
  /// the P3 Task 6b brief), in which case no camera button is shown at all.
  final VoidCallback? onCamera;

  /// Non-null for a DM -- gates the mic button (voice notes are DM-only,
  /// same posture as [onAttach]/file send) and is who `sendFileDm` targets.
  final DeviceId? peerId;

  @override
  ConsumerState<_ChatInputRow> createState() => _ChatInputRowState();
}

class _ChatInputRowState extends ConsumerState<_ChatInputRow> {
  bool _recording = false;
  Duration _elapsed = Duration.zero;
  Timer? _timer;

  /// Idle-stop timer for the composer's typing signal (F4 Task 5): armed/
  /// reset on every non-empty [_onComposerChanged], and fires `stopped`
  /// after 4s of no further keystrokes. Cancelled (never fired) in
  /// [dispose] -- deliberately NOT sent from dispose itself, an attack
  /// finding: a widget torn down mid-typing must rely on
  /// `peerActivityProvider`'s own server-side auto-expiry to clear a stale
  /// "typing…" for the peer, rather than this widget racing a `ref` use
  /// against its own unmount.
  Timer? _typingIdleTimer;

  /// `true` once [dispose] has run. Checked (instead of relying solely on
  /// `mounted`) across the awaits in [_startRecording] so a widget disposed
  /// while `hasPermission()`/`start()` are in flight reliably tears down
  /// whatever the recorder ends up doing -- see [dispose]'s doc.
  bool _disposed = false;

  /// The [VoiceRecorder] a recording in progress was started on, captured
  /// here (rather than re-read from `ref` in [dispose], which may not be
  /// safe once this state is disposed) so [dispose] can cancel it if the
  /// user navigates away mid-recording instead of stopping/canceling first
  /// -- otherwise the underlying `record` plugin session stays live and the
  /// mic keeps recording indefinitely with nothing left able to stop it.
  VoiceRecorder? _activeRecorder;

  /// A finished recording awaiting the user's send/discard decision (the
  /// preview state). Non-null exactly while the preview row is shown.
  RecordedVoice? _pendingVoice;

  /// The recorded length of [_pendingVoice], captured from the elapsed
  /// timer at stop time (rounded to whole seconds, matching the recording
  /// UI; the receiver probes the real file and may show a slightly
  /// different total).
  Duration _pendingDuration = Duration.zero;

  /// Recorder that produced [_pendingVoice], kept for temp-file cleanup if
  /// the widget is disposed while the preview is showing (same "don't read
  /// ref during dispose" reasoning as [_activeRecorder]).
  VoiceRecorder? _activeRecorderForCleanup;

  @override
  void dispose() {
    _timer?.cancel();
    _typingIdleTimer?.cancel();
    _disposed = true;
    final recorder = _activeRecorder;
    if (_recording && recorder != null) {
      unawaited(recorder.cancel());
    }
    final pending = _pendingVoice;
    if (pending != null && _activeRecorderForCleanup != null) {
      unawaited(_activeRecorderForCleanup!.deleteFile(pending.path));
    }
    super.dispose();
  }

  /// Drives the composer's live typing signal (F4 Task 5): DM-only (there
  /// is no single peer to signal on the Nearby broadcast channel), sends
  /// `typing` on every keystroke that leaves the field non-empty and
  /// (re)arms a 4s idle timer that sends `stopped` if nothing further is
  /// typed; sends `stopped` immediately when the user clears the field by
  /// hand. [TextField.onChanged] only fires for user-initiated edits, not
  /// for the controller being cleared programmatically after a send -- see
  /// [_handleSend] for that case.
  void _onComposerChanged(String text) {
    final peerId = widget.peerId;
    if (peerId == null) return;

    final send = ref.read(sendTypingSignalProvider);
    _typingIdleTimer?.cancel();
    _typingIdleTimer = null;

    if (text.isEmpty) {
      unawaited(send(peerId, PeerActivity.stopped));
      return;
    }

    unawaited(send(peerId, PeerActivity.typing));
    _typingIdleTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      unawaited(ref.read(sendTypingSignalProvider)(peerId, PeerActivity.stopped));
    });
  }

  /// Wraps [widget.onSend] (see [_ChatScreenState._send]) with the
  /// composer's own `stopped` signal (F4 Task 5): a send always ends
  /// whatever typing was in flight, and `_ChatScreenState._send` clearing
  /// the controller programmatically does NOT itself trigger
  /// [_onComposerChanged] ([TextField.onChanged] only fires for
  /// user-initiated edits), so this is the one place that case is covered.
  /// Cancels any pending idle timer first so it can't fire a redundant
  /// `stopped` afterwards.
  void _handleSend() {
    final peerId = widget.peerId;
    if (peerId != null) {
      _typingIdleTimer?.cancel();
      _typingIdleTimer = null;
      unawaited(ref.read(sendTypingSignalProvider)(peerId, PeerActivity.stopped));
    }
    widget.onSend();
  }

  Future<void> _startRecording() async {
    final peerId = widget.peerId;
    if (peerId == null || widget.sending || _recording) return;

    final recorder = ref.read(voiceRecorderProvider);
    final hasPermission = await recorder.hasPermission();
    if (_disposed) return;
    if (!hasPermission) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Microphone permission is required to record a voice message.',
            ),
          ),
        );
      }
      return;
    }

    await recorder.start();
    if (_disposed) {
      // The widget was disposed while start() was in flight: nothing will
      // ever call stop()/cancel() on this recorder otherwise, so tear it
      // down here rather than leaving it recording forever.
      unawaited(recorder.cancel());
      return;
    }
    _activeRecorder = recorder;
    unawaited(ref.read(sendTypingSignalProvider)(peerId, PeerActivity.recording));
    setState(() {
      _recording = true;
      _elapsed = Duration.zero;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsed += const Duration(seconds: 1));
      // Refresh the peer's "recording voice…" indicator. Unlike the composer
      // (whose keystrokes re-send `typing` and keep refreshing the receiver's
      // expiry), the recorder has no other refresh driver, so a voice note
      // longer than peerActivityProvider's expiry window would otherwise make
      // the indicator wink out mid-recording. The service-side debounce
      // rate-limits this tick to ~one packet per window.
      unawaited(
        ref.read(sendTypingSignalProvider)(peerId, PeerActivity.recording),
      );
    });
  }

  Future<void> _stopToPreview() async {
    final peerId = widget.peerId;
    if (peerId != null) {
      unawaited(ref.read(sendTypingSignalProvider)(peerId, PeerActivity.stopped));
    }
    _timer?.cancel();
    _timer = null;

    final recorder = ref.read(voiceRecorderProvider);
    final recorded = await recorder.stop();
    _activeRecorder = null;
    if (!mounted) {
      // Disposed while stop() was in flight: nothing will ever show the
      // preview, so don't leak the kept temp file.
      if (recorded != null) unawaited(recorder.deleteFile(recorded.path));
      return;
    }
    if (recorded == null) {
      setState(() => _recording = false);
      return;
    }
    _activeRecorderForCleanup = recorder;
    setState(() {
      _recording = false;
      _pendingVoice = recorded;
      _pendingDuration = _elapsed;
    });
  }

  Future<void> _sendPendingVoice() async {
    final peerId = widget.peerId;
    final pending = _pendingVoice;
    if (peerId == null || pending == null) return;

    const voiceMime = 'audio/mp4';
    // F8: reuse the pre-send sheet for the per-send view-once toggle + caption,
    // consistent with the file/photo flow. Discarding the sheet keeps the voice
    // preview so the user can re-decide or discard it explicitly.
    final options = await PreSendMediaSheet.show(
      context,
      bytes: pending.bytes,
      name: 'Voice message',
      mime: voiceMime,
      canViewOnce: attachmentCanViewOnce(voiceMime),
      defaultViewOnce: ref.read(viewOnceDefaultProvider),
    );
    if (options == null || !mounted) return;

    final recorder = ref.read(voiceRecorderProvider);
    setState(() => _pendingVoice = null);
    try {
      final chatService = await ref.read(chatServiceProvider.future);
      await chatService.sendFileDm(
        to: peerId,
        name: 'voice-${DateTime.now().millisecondsSinceEpoch}.m4a',
        mime: voiceMime,
        bytes: pending.bytes,
        durationMs: _pendingDuration.inMilliseconds,
        viewOnce: options.viewOnce,
        caption: options.caption,
      );
    } catch (_) {
      // Mirrors _ChatScreenState._attach's posture: a failure dispatching
      // the send has no persisted row to show a status on if it happens
      // before sendFileDm's own message row is created; a failure inside
      // sendFileDm itself still leaves a message row the voice bubble's
      // failed state will reflect.
    } finally {
      unawaited(recorder.deleteFile(pending.path));
      _activeRecorderForCleanup = null;
    }
  }

  Future<void> _discardPendingVoice() async {
    final pending = _pendingVoice;
    if (pending == null) return;
    final recorder = ref.read(voiceRecorderProvider);
    final player = ref.read(voicePlayerProvider);
    setState(() => _pendingVoice = null);
    // Stop preview playback if this very file is what's playing.
    if (player.currentPath == pending.path) {
      unawaited(player.stop());
    }
    unawaited(recorder.deleteFile(pending.path));
    _activeRecorderForCleanup = null;
  }

  Future<void> _cancelRecording() async {
    final peerId = widget.peerId;
    if (peerId != null) {
      unawaited(ref.read(sendTypingSignalProvider)(peerId, PeerActivity.stopped));
    }
    _timer?.cancel();
    _timer = null;
    final recorder = ref.read(voiceRecorderProvider);
    await recorder.cancel();
    _activeRecorder = null;
    if (mounted) setState(() => _recording = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_recording) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              IconButton(
                key: const Key('chat-recording-cancel-button'),
                onPressed: _cancelRecording,
                icon: const Icon(Icons.delete_outline),
              ),
              Expanded(
                child: Center(
                  child: Text(
                    _formatElapsed(_elapsed),
                    key: const Key('chat-recording-timer'),
                  ),
                ),
              ),
              IconButton(
                key: const Key('chat-recording-stop-button'),
                onPressed: _stopToPreview,
                icon: const Icon(Icons.stop_circle),
              ),
            ],
          ),
        ),
      );
    }

    final pending = _pendingVoice;
    if (pending != null) {
      final player = ref.watch(voicePlayerProvider);
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            key: const Key('chat-voice-preview'),
            children: [
              IconButton(
                key: const Key('chat-voice-preview-discard'),
                onPressed: _discardPendingVoice,
                icon: const Icon(Icons.delete_outline),
              ),
              StreamBuilder<bool>(
                stream: player.playingStream,
                initialData: false,
                builder: (context, snap) {
                  final isPlaying = player.currentPath == pending.path &&
                      (snap.data ?? false);
                  return IconButton(
                    key: const Key('chat-voice-preview-play'),
                    onPressed: () async {
                      try {
                        if (isPlaying) {
                          await player.pause();
                        } else {
                          await player.play(pending.path);
                        }
                      } catch (_) {
                        // e.g. temp file vanished -- the discard/send
                        // buttons remain usable either way.
                      }
                    },
                    icon: Icon(
                      isPlaying
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_fill,
                    ),
                  );
                },
              ),
              Expanded(
                child: Center(
                  child: Text(
                    _formatElapsed(_pendingDuration),
                    key: const Key('chat-voice-preview-duration'),
                  ),
                ),
              ),
              IconButton(
                key: const Key('chat-voice-preview-send'),
                onPressed: _sendPendingVoice,
                icon: const Icon(Icons.send),
              ),
            ],
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          children: [
            if (widget.onAttach != null)
              IconButton(
                key: const Key('chat-attach-button'),
                onPressed: widget.sending ? null : widget.onAttach,
                icon: const Icon(Icons.attach_file),
              ),
            if (widget.onCamera != null)
              IconButton(
                key: const Key('chat-camera-button'),
                onPressed: widget.sending ? null : widget.onCamera,
                icon: const Icon(Icons.photo_camera),
              ),
            if (widget.peerId != null)
              IconButton(
                key: const Key('chat-mic-button'),
                onPressed: widget.sending ? null : _startRecording,
                icon: const Icon(Icons.mic),
              ),
            Expanded(
              child: TextField(
                key: const Key('chat-input-field'),
                controller: widget.controller,
                textInputAction: TextInputAction.send,
                onChanged: _onComposerChanged,
                onSubmitted: (_) => _handleSend(),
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
              onPressed: widget.sending ? null : _handleSend,
              icon: widget.sending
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

/// Formats [d] as a bare `m:ss` elapsed-recording label (e.g. `0:07`).
String _formatElapsed(Duration d) {
  final minutes = d.inMinutes;
  final seconds = d.inSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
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

/// Whether a document/media attachment picked via [_ChatScreenState._attach]
/// should default to view-once, given the F3 preference [preferViewOnce]
/// (`viewOnceDefaultProvider`, read by the caller).
///
/// Camera photos and recorded voice notes ([_ChatScreenState._capturePhoto],
/// [_ChatScreenState._sendPendingVoice]) are unconditionally media, so they
/// apply [preferViewOnce] directly with no gating. An arbitrary file picked
/// via [_ChatScreenState._attach], however, may be a plain document (a
/// `.zip`, a spreadsheet, ...) that the app has no "burn-on-view" surface
/// for -- [ViewOnceBubble] only ever renders in place of a viewable/playable
/// media card. So [mime] only qualifies when it's something the composer can
/// already preview in place (`viewerKindFor(mime) != .unsupported` --
/// image/video/pdf) or is audio (`audio/*`, covering an audio file picked as
/// an attachment rather than recorded); anything else -- plain documents --
/// is never auto-view-once even when [preferViewOnce] is on.
bool viewOnceForAttachMime(String mime, {required bool preferViewOnce}) {
  if (!preferViewOnce) return false;
  return attachmentCanViewOnce(mime);
}

/// Whether [mime] can be sent view-once at all — i.e. the app has a
/// burn-on-view surface for it ([ViewOnceBubble] only renders in place of a
/// viewable/playable media card). Images/video/pdf (`viewerKindFor != .
/// unsupported`) and audio qualify; plain documents never do. Used by the F8
/// pre-send sheet to decide whether to even offer the toggle.
bool attachmentCanViewOnce(String mime) =>
    viewerKindFor(mime) != ViewerKind.unsupported || mime.startsWith('audio/');

/// Best-effort MIME type from [fileName]'s extension (case-insensitive),
/// covering the common types a user is likely to attach; falls back to
/// `application/octet-stream` (the generic "unknown binary" type) for
/// anything else. `file_picker` doesn't resolve MIME types itself, and
/// pulling in a full MIME-sniffing package for this one lookup isn't
/// warranted -- this is deliberately a small, explicit table.
String mimeTypeForFileName(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0 || dot == fileName.length - 1) {
    return 'application/octet-stream';
  }
  final ext = fileName.substring(dot + 1).toLowerCase();
  switch (ext) {
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
    case 'gif':
      return 'image/gif';
    case 'webp':
      return 'image/webp';
    case 'heic':
      return 'image/heic';
    case 'mp4':
      return 'video/mp4';
    case 'mov':
      return 'video/quicktime';
    case 'mp3':
      return 'audio/mpeg';
    case 'm4a':
      return 'audio/mp4';
    case 'wav':
      return 'audio/wav';
    case 'pdf':
      return 'application/pdf';
    case 'txt':
      return 'text/plain';
    case 'doc':
      return 'application/msword';
    case 'docx':
      return 'application/vnd.openxmlformats-officedocument'
          '.wordprocessingml.document';
    case 'zip':
      return 'application/zip';
    default:
      return 'application/octet-stream';
  }
}
