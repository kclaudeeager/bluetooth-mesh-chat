import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/providers.dart';
import '../../data/app_database.dart' hide Contact;
import '../../data/file_storage.dart';
import '../media/media_viewer_screen.dart';
import 'media_caption.dart';

/// Renders one `kind:'file'` chat message -- the file-attachment
/// counterpart of `MessageBubble` (which renders `kind:'text'`). Watches
/// `fileTransferProgressProvider(message.fileId)` (a `StreamProvider.family`
/// over `FileRepository.watchById`, wired in `lib/app/providers.dart`) and
/// renders the transfer's live state:
/// - offering/accepted/transferring: a progress bar + "sent/total KB",
///   with a cancel affordance for an outgoing in-flight transfer.
/// - complete: filename + size + a mime-based icon; an Open/Share button if
///   `localPath` is set (an incoming, on-disk file), otherwise a plain
///   "Sent" indicator (my own outgoing file -- nothing local to open).
/// - failed/cancelled: an error line.
/// - no row yet / still loading: a lightweight placeholder using the
///   message's own `body` (the filename, always known immediately -- see
///   `ChatService.sendFileDm`) plus a spinner.
///
/// ## Incoming files are complete-only (no live incoming progress) -- by
/// design, not a bug
///
/// `TransferProgress` (`lib/core/file/file_transfer_service.dart`, frozen)
/// carries no sender id, so the composition root can only place an
/// incoming file's chat message in the right conversation once the
/// transfer is fully done and decrypted (`onFileReceived`, which DOES carry
/// `from`) -- see `chatSystemProvider`'s `onFileReceived` wiring. That means
/// an incoming file's message row doesn't exist until the transfer is
/// already complete, so in practice this widget never renders a live
/// "transferring" state for an INCOMING file -- only for an outgoing one,
/// whose message is created immediately by `sendFileDm`, well before the
/// transfer finishes. See the P3 Task 5 report for the deferred
/// live-incoming-progress follow-up.
class FileCard extends ConsumerWidget {
  const FileCard({
    super.key,
    required this.message,
    required this.isMine,
    this.onRetry,
  });

  final Message message;
  final bool isMine;
  final VoidCallback? onRetry;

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
    // absolute one) -- every disk-touching use below must resolve it
    // through the CURRENT FileStorage first (see FileStorage.resolve's
    // doc). `null` here just means chatSystemProvider hasn't finished
    // composing yet (transient) -- see fileStorageProvider's doc.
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
              key: Key('file-card-${message.id}'),
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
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
                    loading: () => _placeholder(textColor),
                    error: (_, _) => _placeholder(textColor),
                    data: (row) {
                      if (row == null) return _placeholder(textColor);
                      switch (row.state) {
                        case 'offering':
                        case 'accepted':
                        case 'transferring':
                          return _transferring(context, ref, row, textColor);
                        case 'complete':
                          return _complete(
                              context, row, textColor, colorScheme, fs);
                        case 'failed':
                        case 'cancelled':
                          return _failed(row, textColor, colorScheme);
                        default:
                          return _placeholder(textColor);
                      }
                    },
                  ),
                  // F8: optional caption under the file/media content.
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

  Widget _placeholder(Color textColor) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: textColor),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            message.body ?? 'File',
            style: TextStyle(color: textColor),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _transferring(
    BuildContext context,
    WidgetRef ref,
    FileRow row,
    Color textColor,
  ) {
    final value = row.size > 0 ? row.bytesTransferred / row.size : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                row.name,
                style: TextStyle(color: textColor),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (row.direction == 'outgoing')
              IconButton(
                key: Key('file-card-cancel-${message.id}'),
                icon: Icon(Icons.close, color: textColor, size: 18),
                tooltip: 'Cancel',
                onPressed: () async {
                  final svc = await ref.read(
                    fileTransferServiceProvider.future,
                  );
                  await svc.cancelTransfer(_hexToBytes(row.id));
                },
              ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: value),
        ),
        const SizedBox(height: 4),
        Text(
          '${_formatKB(row.bytesTransferred)} / ${_formatKB(row.size)} KB',
          style: TextStyle(color: textColor, fontSize: 12),
        ),
      ],
    );
  }

  Widget _complete(
    BuildContext context,
    FileRow row,
    Color textColor,
    ColorScheme colorScheme,
    FileStorage? fs,
  ) {
    final localPath = row.localPath;
    // Resolved (absolute, currently-valid) path -- null whenever there is
    // no stored path OR fs isn't ready yet (see fileStorageProvider's doc).
    final resolvedPath = (localPath != null && fs != null)
        ? fs.resolve(localPath)
        : null;
    final showThumbnail = row.mime.startsWith('image/') && resolvedPath != null;
    final viewable = resolvedPath != null &&
        viewerKindFor(row.mime) != ViewerKind.unsupported;

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showThumbnail)
          ClipRRect(
            key: Key('file-card-thumb-${message.id}'),
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              File(resolvedPath),
              width: 160,
              height: 160,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) =>
                  Icon(_iconFor(row.mime), color: textColor),
            ),
          )
        else
          Icon(_iconFor(row.mime), color: textColor),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                row.name,
                style: TextStyle(color: textColor),
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                '${_formatKB(row.size)} KB',
                style: TextStyle(color: textColor, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (resolvedPath != null)
          // Builder so the onPressed closure can read the SHARE BUTTON's own
          // render box for the popover anchor below.
          Builder(
            builder: (buttonContext) => IconButton(
              key: Key('file-card-open-${message.id}'),
              icon: Icon(Icons.ios_share, color: colorScheme.primary),
              tooltip: 'Open / Share',
              onPressed: () {
                // On iPad the share sheet is presented as a POPOVER that must
                // be anchored to a source rectangle — without one it silently
                // fails to appear (exactly the "share button does nothing on
                // iPad" symptom). Anchor it to the button's global rect.
                // Ignored on iPhone (which uses a bottom sheet), so this is
                // safe on both.
                final box = buttonContext.findRenderObject() as RenderBox?;
                final origin = (box != null && box.hasSize)
                    ? box.localToGlobal(Offset.zero) & box.size
                    : null;
                unawaited(
                  SharePlus.instance.share(
                    ShareParams(
                      files: [XFile(resolvedPath)],
                      sharePositionOrigin: origin,
                    ),
                  ),
                );
              },
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Sent',
              style: TextStyle(color: textColor, fontSize: 12),
            ),
          ),
      ],
    );

    if (!viewable) return content;
    return InkWell(
      key: Key('file-card-view-${message.id}'),
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MediaViewerScreen(
              path: resolvedPath,
              mime: row.mime,
              name: row.name,
            ),
          ),
        );
      },
      child: content,
    );
  }

  Widget _failed(FileRow row, Color textColor, ColorScheme colorScheme) {
    final label = row.state == 'cancelled' ? 'Cancelled' : 'Transfer failed';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.error_outline, color: colorScheme.error),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            '${row.name} — $label',
            style: TextStyle(color: textColor),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (onRetry != null && row.state != 'cancelled') ...[
          const SizedBox(width: 8),
          InkWell(
            key: Key('file-card-retry-${message.id}'),
            onTap: onRetry,
            customBorder: const CircleBorder(),
            child: Icon(Icons.refresh, color: colorScheme.error, size: 20),
          ),
        ],
      ],
    );
  }

  IconData _iconFor(String mime) {
    if (mime.startsWith('image/')) return Icons.image;
    if (mime.startsWith('audio/')) return Icons.audiotrack;
    if (mime.startsWith('video/')) return Icons.videocam;
    return Icons.insert_drive_file;
  }
}

String _formatKB(int bytes) => (bytes / 1024).toStringAsFixed(1);

/// Inverse of `FileRepository.hexOf` -- turns a `files.id` hex string back
/// into the raw `fileId` bytes `FileTransferService.cancelTransfer` expects.
Uint8List _hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}
