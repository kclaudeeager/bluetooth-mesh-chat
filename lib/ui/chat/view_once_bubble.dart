import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/app_database.dart' hide Contact;
import '../media/media_viewer_screen.dart';
import 'media_caption.dart';

/// Renders one `kind:'file'` chat message whose `FileRow.viewOnce` is
/// `true` (F5) -- never a thumbnail/preview, only one of four inert or
/// tappable "stub" states. Dispatched from `chat_screen.dart`'s
/// `_FileMessage`, which only routes here once `row.state == 'complete'`
/// OR `row.viewedAt != null` -- an in-flight transfer still falls through
/// to the ordinary `FileCard`/`VoiceMessageBubble` progress rendering,
/// which never shows a thumbnail for an incomplete file anyway, so this
/// widget never has to render a "still transferring" state itself.
///
/// Four mutually-exclusive states, checked in this order (see this file's
/// widget tests for one per state):
/// 1. [FileRow.viewedAt] already set -> inert "Viewed" stub
///    (`view-once-viewed-<messageId>`). Checked FIRST, ahead of [isMine]:
///    in practice only a receiver's row is ever burned (a sender keeps no
///    plaintext bytes for a view-once file at all -- see
///    `ChatService.sendFileDm`'s `viewOnce` doc -- so this device's own
///    outgoing row's `viewedAt` never gets set locally), but checking it
///    first makes that the definitive signal regardless.
/// 2. [isMine] (outgoing) -> a stub reflecting `row.state`
///    (`view-once-outgoing-<messageId>`), never a preview -- the sender
///    never has bytes on disk for a view-once file to begin with.
/// 3. incoming, `localPath != null`, not yet viewed -> the tappable
///    "View once" stub (`view-once-stub-<messageId>`). Tapping it:
///    - burns the file via [FileRepository.markViewed], whose atomic
///      `viewed_at IS NULL` check-and-set is the double-tap/second-viewer
///      gate (attack fix) -- a `false` result means someone else (another
///      tap, a concurrent viewer) already won the race, so this silently
///      no-ops instead of opening the viewer a second time;
///    - captures `localPath` into a local before navigating (the row's
///      `localPath` is about to be cleared once the viewer closes);
///    - pushes [MediaViewerScreen] with `allowSave: false` (F5: a
///      view-once file can never be saved or shared out of the app);
///    - once the viewer is popped, calls [ViewOnceJanitor.consume] to
///      delete the bytes and clear `localPath` -- the F2-review-approved
///      "no viewer API change" option: the viewer itself doesn't know
///      it's showing a view-once file, this bubble does the cleanup after
///      it returns control.
/// 4. incoming, `localPath == null`, not yet viewed -> "No longer
///    available" (`view-once-unavailable-<messageId>`) -- the
///    crash-window state: the transfer completed but the app died before
///    `localPath`/`viewedAt` were ever persisted, so
///    [ViewOnceJanitor.sweep]'s orphan-cleanup already deleted the
///    (unrecorded) bytes on next launch; this device genuinely has
///    nothing left to show.
///
/// `context.mounted` is checked after every `await` in the tap handler
/// before touching `ref`/`Navigator` again -- the handler spans three
/// separate awaits (`markViewed`, the pushed viewer's `Future`, and
/// `consume`), any of which can outlive this bubble if the chat screen is
/// popped mid-flight (same idiom as `settings_screen.dart`'s
/// `_confirmClearReceivedFiles`).
class ViewOnceBubble extends ConsumerWidget {
  const ViewOnceBubble({
    super.key,
    required this.message,
    required this.isMine,
    required this.row,
  });

  final Message message;
  final bool isMine;
  final FileRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final bubbleColor = isMine
        ? colorScheme.primaryContainer
        : colorScheme.surfaceContainerHighest;
    final textColor = isMine
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurface;

    // The stored `localPath` (if any) is a RELATIVE path (or a legacy
    // absolute one) -- must resolve it through the CURRENT FileStorage
    // before handing it to the viewer. `null` here just means
    // chatSystemProvider hasn't finished composing yet (transient) -- see
    // fileStorageProvider's doc; the stub still renders as tappable (the
    // row itself already implies a local file exists), it just doesn't
    // wire up `onTap` until fs is ready.
    final fs = ref.watch(fileStorageProvider);

    final Key stubKey;
    final String label;
    final IconData icon;
    Future<void> Function()? onTap;

    if (row.viewedAt != null) {
      stubKey = Key('view-once-viewed-${message.id}');
      label = 'Viewed';
      icon = Icons.timer_off_outlined;
    } else if (isMine) {
      stubKey = Key('view-once-outgoing-${message.id}');
      label = 'View once · ${_outgoingLabel(row.state)}';
      icon = Icons.timer_outlined;
    } else if (row.localPath != null) {
      stubKey = Key('view-once-stub-${message.id}');
      label = 'View once';
      icon = Icons.timer_outlined;
      if (fs != null) {
        // Captured before navigating away, since the row's `localPath` is
        // about to be cleared -- the STORED (unresolved) form, so the
        // viewer gets the RESOLVED absolute path but the janitor (which
        // resolves internally against its own FileStorage, see
        // ViewOnceJanitor.consume's doc) gets the original stored value.
        final stored = row.localPath!;
        final resolved = fs.resolve(stored);
        onTap = () async {
          final repo = await ref.read(fileRepositoryProvider.future);
          if (!context.mounted) return;
          final burned = await repo.markViewed(
            row.id,
            DateTime.now().millisecondsSinceEpoch,
          );
          if (!burned) return;
          if (!context.mounted) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => MediaViewerScreen(
                path: resolved,
                mime: row.mime,
                name: row.name,
                allowSave: false,
              ),
            ),
          );
          if (!context.mounted) return;
          final janitor = await ref.read(viewOnceJanitorProvider.future);
          if (!context.mounted) return;
          await janitor.consume(row.id, localPath: stored);
        };
      }
    } else {
      stubKey = Key('view-once-unavailable-${message.id}');
      label = 'No longer available';
      icon = Icons.timer_off_outlined;
    }

    final bubble = Container(
      key: stubKey,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bubbleColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: textColor),
              const SizedBox(width: 8),
              Text(label, style: TextStyle(color: textColor)),
            ],
          ),
          // F8: the caption is plain text, so it survives the view-once burn.
          MediaCaption(
            message.caption,
            key: Key('caption-${message.id}'),
            color: textColor,
          ),
        ],
      ),
    );

    final tap = onTap;
    final content = tap == null
        ? bubble
        : InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              unawaited(tap());
            },
            child: bubble,
          );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        mainAxisAlignment:
            isMine ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [content],
      ),
    );
  }

  String _outgoingLabel(String state) {
    switch (state) {
      case 'complete':
        return 'Sent';
      case 'failed':
        return 'Failed to send';
      case 'cancelled':
        return 'Cancelled';
      default:
        return 'Sending…';
    }
  }
}
