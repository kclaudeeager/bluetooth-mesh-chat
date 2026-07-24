import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which in-app viewer (if any) can render a file of a given mime type.
enum ViewerKind { image, video, pdf, unsupported }

/// Pure dispatcher used by [MediaViewerScreen] AND by `FileCard` to decide
/// whether tapping a completed file opens the in-app viewer at all. Kept as
/// a top-level function (not a method) so it is trivially unit-testable and
/// so the plugin-backed branches ([ViewerKind.video]/[ViewerKind.pdf]) can
/// be chosen without constructing any plugin controller.
ViewerKind viewerKindFor(String mime) {
  if (mime.startsWith('image/')) return ViewerKind.image;
  if (mime.startsWith('video/')) return ViewerKind.video;
  if (mime == 'application/pdf') return ViewerKind.pdf;
  return ViewerKind.unsupported;
}

/// Full-screen viewer for a locally-saved chat file.
///
/// The image branch is pure Flutter (`InteractiveViewer` + `Image.file`) and
/// widget-tested. The video/PDF branches construct plugin-backed widgets
/// (`video_player`/`pdfx`, added in a later task) and are verified on
/// device — under `flutter test` those branches are never pumped (see
/// `viewerKindFor`'s unit tests + FileCard's routing tests).
///
/// [allowSave] gates the save/share action; F5 (view-once) passes false.
class MediaViewerScreen extends ConsumerWidget {
  const MediaViewerScreen({
    super.key,
    required this.path,
    required this.mime,
    required this.name,
    this.allowSave = true,
  });

  final String path;
  final String mime;
  final String name;
  final bool allowSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      key: const Key('media-viewer'),
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(name, overflow: TextOverflow.ellipsis),
      ),
      body: switch (viewerKindFor(mime)) {
        ViewerKind.image => Center(
            child: InteractiveViewer(
              maxScale: 8,
              child: Image.file(
                File(path),
                key: const Key('media-viewer-image'),
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) =>
                    _unsupported(),
              ),
            ),
          ),
        // Plugin-backed branches land in Task 3; until then they show the
        // same fallback so this screen is safe for any mime.
        ViewerKind.video || ViewerKind.pdf || ViewerKind.unsupported =>
          _unsupported(),
      },
    );
  }

  Widget _unsupported() {
    return Center(
      key: const Key('media-viewer-unsupported'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.insert_drive_file, color: Colors.white54, size: 48),
          const SizedBox(height: 12),
          Text(name, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 4),
          const Text(
            'No in-app preview for this file type',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
