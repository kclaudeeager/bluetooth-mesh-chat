import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfx/pdfx.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../app/providers.dart';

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
        actions: [
          if (allowSave) ...[
            if (viewerKindFor(mime) == ViewerKind.image ||
                viewerKindFor(mime) == ViewerKind.video)
              IconButton(
                key: const Key('media-viewer-save'),
                icon: const Icon(Icons.download),
                tooltip: 'Save to Photos',
                onPressed: () => _save(context, ref),
              ),
            Builder(
              builder: (buttonContext) => IconButton(
                key: const Key('media-viewer-share'),
                icon: const Icon(Icons.ios_share),
                tooltip: 'Share',
                onPressed: () {
                  // Same iPad-popover anchoring as FileCard's share button.
                  final box =
                      buttonContext.findRenderObject() as RenderBox?;
                  final origin = (box != null && box.hasSize)
                      ? box.localToGlobal(Offset.zero) & box.size
                      : null;
                  unawaited(
                    SharePlus.instance.share(
                      ShareParams(
                        files: [XFile(path)],
                        sharePositionOrigin: origin,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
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
        ViewerKind.video => _VideoViewer(path: path),
        ViewerKind.pdf => _PdfViewer(path: path),
        ViewerKind.unsupported => _unsupported(),
      },
    );
  }

  Future<void> _save(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final saver = ref.read(mediaSaverProvider);
    try {
      if (viewerKindFor(mime) == ViewerKind.video) {
        await saver.saveVideo(path);
      } else {
        await saver.saveImage(path);
      }
      messenger.showSnackBar(
        const SnackBar(content: Text('Saved to Photos')),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text("Couldn't save — check Photos permission"),
        ),
      );
    }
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

/// Plays a local video file with play/pause + a position slider. Kept
/// deliberately minimal (chat-attachment playback, not a media app).
/// Device-verified: never constructed under `flutter test` (the dispatcher
/// tests + FileCard routing tests only ever pump the image branch).
class _VideoViewer extends StatefulWidget {
  const _VideoViewer({required this.path});

  final String path;

  @override
  State<_VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<_VideoViewer> {
  late final VideoPlayerController _controller;
  bool _ready = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.path));
    _controller.initialize().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      _controller.play();
    }).catchError((Object e) {
      if (!mounted) return;
      setState(() => _error = e);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return const Center(
        child: Text("Couldn't play this video",
            style: TextStyle(color: Colors.white70)),
      );
    }
    if (!_ready) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: [
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: _controller.value.aspectRatio,
              child: VideoPlayer(_controller),
            ),
          ),
        ),
        VideoProgressIndicator(_controller, allowScrubbing: true),
        SafeArea(
          top: false,
          child: IconButton(
            color: Colors.white,
            iconSize: 40,
            icon: Icon(_controller.value.isPlaying
                ? Icons.pause_circle_filled
                : Icons.play_circle_fill),
            onPressed: () {
              setState(() {
                _controller.value.isPlaying
                    ? _controller.pause()
                    : _controller.play();
              });
            },
          ),
        ),
      ],
    );
  }
}

/// Renders a local PDF with pdfx's page view. Device-verified — see
/// [_VideoViewer]'s note.
class _PdfViewer extends StatefulWidget {
  const _PdfViewer({required this.path});

  final String path;

  @override
  State<_PdfViewer> createState() => _PdfViewerState();
}

class _PdfViewerState extends State<_PdfViewer> {
  PdfControllerPinch? _controller;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    // Open from BYTES, not the path: pdfx's `openFile` resolves the path
    // natively and is unreliable for app-sandbox paths on iOS (it can reject
    // a perfectly valid PDF), whereas `openData` hands PDFium the bytes
    // directly. We also open the document ourselves (rather than handing the
    // future to the controller) so a genuine parse failure — pdfx surfaces a
    // corrupt/unsupported file as a native PlatformException(RENDER_ERROR,
    // 'Invalid PDF format') — becomes a friendly on-screen message instead of
    // an uncaught async error. Mirrors _VideoViewer's error handling.
    try {
      final bytes = await File(widget.path).readAsBytes();
      final document = await PdfDocument.openData(bytes);
      if (!mounted) {
        await document.close();
        return;
      }
      setState(() {
        _controller = PdfControllerPinch(document: Future.value(document));
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return const Center(
        child: Text(
          "Couldn't open this PDF",
          style: TextStyle(color: Colors.white70),
        ),
      );
    }
    final controller = _controller;
    if (controller == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return PdfViewPinch(controller: controller);
  }
}
