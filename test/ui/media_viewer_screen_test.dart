import 'dart:io';

import 'package:bluetooth_chat/ui/media/media_viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('viewerKindFor', () {
    test('maps mimes to viewer kinds', () {
      expect(viewerKindFor('image/jpeg'), ViewerKind.image);
      expect(viewerKindFor('image/png'), ViewerKind.image);
      expect(viewerKindFor('video/mp4'), ViewerKind.video);
      expect(viewerKindFor('video/quicktime'), ViewerKind.video);
      expect(viewerKindFor('application/pdf'), ViewerKind.pdf);
      expect(viewerKindFor('audio/mp4'), ViewerKind.unsupported);
      expect(viewerKindFor('application/zip'), ViewerKind.unsupported);
    });
  });

  test(
      'GUARD: video/pdf are dispatched to plugin-backed branches (never '
      'pumped in widget tests -- device-verified)', () {
    expect(viewerKindFor('video/mp4'), ViewerKind.video);
    expect(viewerKindFor('application/pdf'), ViewerKind.pdf);
  });

  Future<void> pump(
    WidgetTester tester, {
    required String path,
    required String mime,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaViewerScreen(path: path, mime: mime, name: 'file'),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('image mime renders a zoomable image', (tester) async {
    // A real 1x1 PNG on disk so Image.file decodes in the test.
    final dir = Directory.systemTemp.createTempSync('viewer_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final png = File('${dir.path}/t.png')
      ..writeAsBytesSync(const [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00,
        0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00,
        0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x62,
        0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4,
        0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60,
        0x82,
      ]);

    await pump(tester, path: png.path, mime: 'image/png');

    expect(find.byKey(const Key('media-viewer')), findsOneWidget);
    expect(find.byKey(const Key('media-viewer-image')), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('unsupported mime shows the fallback, not a crash',
      (tester) async {
    await pump(tester, path: '/nonexistent', mime: 'application/zip');

    expect(find.byKey(const Key('media-viewer-unsupported')), findsOneWidget);
  });
}
