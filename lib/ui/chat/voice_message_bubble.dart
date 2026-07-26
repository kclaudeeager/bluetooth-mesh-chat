import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/app_database.dart' hide Contact;
import 'media_caption.dart';

/// Renders one `kind:'file'` chat message whose file is an `audio/*` voice
/// note -- the playback counterpart of `FileCard` (which renders every
/// other file type). Dispatched from `chat_screen.dart`'s `_FileMessage`
/// once the file's mime is known to start with `audio/`.
///
/// Watches `fileTransferProgressProvider(message.fileId)`. Both directions
/// can show a play button now: an incoming voice note's `localPath` is set
/// once received (as before), and -- per the P3 Task 6 foundational fix --
/// an OUTGOING voice note's `localPath` is now ALSO set immediately, by
/// `ChatService.sendFileDm`'s `FileStorage.saveBytes` +
/// `FileRepository.saveOutgoingCopy` call, so the sender can replay their
/// own recording too. While no row exists yet, or `localPath` isn't set yet
/// (in practice only ever transient for an outgoing note -- see
/// `FileCard`'s class doc for why an incoming file's message doesn't even
/// exist until its transfer is already complete), this shows a
/// "receiving..." placeholder instead of a play button.
class VoiceMessageBubble extends ConsumerWidget {
  const VoiceMessageBubble({
    super.key,
    required this.message,
    required this.isMine,
  });

  final Message message;
  final bool isMine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final bubbleColor = isMine
        ? colorScheme.primaryContainer
        : colorScheme.surfaceContainerHighest;
    final textColor = isMine
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurface;

    final fileId = message.fileId;
    final rowAsync = fileId == null
        ? const AsyncValue<FileRow?>.data(null)
        : ref.watch(fileTransferProgressProvider(fileId));
    // The stored `localPath` (if any) is a RELATIVE path (or a legacy
    // absolute one) -- must resolve it through the CURRENT FileStorage
    // before handing it to the player. `null` here just means
    // chatSystemProvider hasn't finished composing yet (transient) -- see
    // fileStorageProvider's doc.
    final fs = ref.watch(fileStorageProvider);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        mainAxisAlignment:
            isMine ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.75,
            ),
            child: Container(
              key: Key('voice-message-${message.id}'),
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: bubbleColor,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  rowAsync.when(
                    loading: () => _receiving(textColor),
                    error: (_, _) => _receiving(textColor),
                    data: (row) {
                      if (row == null || row.localPath == null || fs == null) {
                        return _receiving(textColor);
                      }
                      if (isMine &&
                          (row.state == 'failed' || row.state == 'cancelled')) {
                        return Row(
                          key: Key('voice-failed-${message.id}'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.error_outline,
                                size: 18, color: textColor),
                            const SizedBox(width: 8),
                            Text(
                              row.state == 'cancelled'
                                  ? 'Cancelled'
                                  : 'Failed to send',
                              style: TextStyle(color: textColor),
                            ),
                          ],
                        );
                      }
                      if (isMine && row.state != 'complete') {
                        final progress = row.size > 0
                            ? row.bytesTransferred / row.size
                            : null;
                        return Row(
                          key: Key('voice-progress-${message.id}'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.mic, size: 18, color: textColor),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 96,
                              child: LinearProgressIndicator(value: progress),
                            ),
                          ],
                        );
                      }
                      return _Player(
                        path: fs.resolve(row.localPath!),
                        messageId: message.id,
                        textColor: textColor,
                        fileId: row.id,
                        durationMs: row.durationMs,
                      );
                    },
                  ),
                  // F8: optional caption under the voice note.
                  MediaCaption(
                    message.caption,
                    key: Key('caption-${message.id}'),
                    color: textColor,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _receiving(Color textColor) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: textColor),
        ),
        const SizedBox(width: 10),
        Text('Receiving voice message…', style: TextStyle(color: textColor)),
      ],
    );
  }
}

/// The play/pause + elapsed-time row, once [path] (the voice note's
/// `localPath`) is known -- split out from [VoiceMessageBubble] purely so
/// [voicePlayerProvider] is only watched once a real path exists.
class _Player extends ConsumerWidget {
  const _Player({
    required this.path,
    required this.messageId,
    required this.textColor,
    required this.fileId,
    required this.durationMs,
  });

  final String path;
  final String messageId;
  final Color textColor;
  final String fileId;
  final int? durationMs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(voicePlayerProvider);

    if (durationMs == null) {
      // Back-fill: older rows / incoming transfers have no persisted
      // duration. The probe persists it, the watched FileRow re-emits, and
      // this rebuilds with durationMs set. Watching (not reading) keeps the
      // family's single-flight cache alive across rebuilds.
      ref.watch(voiceDurationProbeProvider((fileId: fileId, path: path)));
    }

    return StreamBuilder<bool>(
      stream: player.playingStream,
      initialData: false,
      builder: (context, playingSnap) {
        final isActive = player.currentPath == path;
        final isPlaying = isActive && (playingSnap.data ?? false);

        return StreamBuilder<Duration>(
          stream: player.positionStream,
          initialData: Duration.zero,
          builder: (context, posSnap) {
            final position = isActive
                ? (posSnap.data ?? Duration.zero)
                : Duration.zero;
            final total = durationMs != null
                ? Duration(milliseconds: durationMs!)
                : (isActive ? player.duration : null);
            final label = isActive && position > Duration.zero
                ? _formatDuration(position)
                : _formatDuration(total ?? Duration.zero);

            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('voice-play-$messageId'),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: Icon(
                    isPlaying
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_fill,
                    color: textColor,
                    size: 32,
                  ),
                  onPressed: () async {
                    try {
                      if (isPlaying) {
                        await player.pause();
                      } else {
                        await player.play(path);
                      }
                    } catch (e, st) {
                      // e.g. the underlying file at `path` is gone -- don't
                      // let an uncaught async exception escape this handler
                      // (just_audio throws if the file can't be opened).
                      developer.log(
                        'VoiceMessageBubble: play/pause failed: $e',
                        name: 'VoiceMessageBubble',
                        error: e,
                        stackTrace: st,
                      );
                    }
                  },
                ),
                const SizedBox(width: 8),
                Text(
                  label,
                  key: Key('voice-duration-$messageId'),
                  style: TextStyle(color: textColor, fontSize: 12),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Formats [d] as a bare `m:ss` label (e.g. `0:07`), same shape as the
/// recording-elapsed label in chat_screen.dart's `_ChatInputRow`.
String _formatDuration(Duration d) {
  final minutes = d.inMinutes;
  final seconds = d.inSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}
