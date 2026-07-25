import 'dart:io';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/services/media_saver.dart';
import 'package:bluetooth_chat/ui/media/media_viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_media_saver.dart';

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
    MediaSaver? saver,
    bool allowSave = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (saver != null) mediaSaverProvider.overrideWithValue(saver),
        ],
        child: MaterialApp(
          home: MediaViewerScreen(
            path: path,
            mime: mime,
            name: 'file',
            allowSave: allowSave,
          ),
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

  testWidgets('save button saves an image via MediaSaver and confirms',
      (tester) async {
    final saver = FakeMediaSaver();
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
    await pump(tester, path: png.path, mime: 'image/png', saver: saver);

    await tester.tap(find.byKey(const Key('media-viewer-save')));
    await tester.pump();

    expect(saver.savedImagePaths, [png.path]);
    await tester.pump();
    expect(find.text('Saved to Photos'), findsOneWidget); // SnackBar
  });

  testWidgets('allowSave: false hides both save and share', (tester) async {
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

    await pump(tester, path: png.path, mime: 'image/png', allowSave: false);

    expect(find.byKey(const Key('media-viewer-save')), findsNothing);
    expect(find.byKey(const Key('media-viewer-share')), findsNothing);
  });

  testWidgets('a failing save shows an error snackbar, not a crash',
      (tester) async {
    final saver = FakeMediaSaver()..saveError = Exception('denied');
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
    await pump(tester, path: png.path, mime: 'image/png', saver: saver);

    await tester.tap(find.byKey(const Key('media-viewer-save')));
    await tester.pump();
    await tester.pump();
    expect(find.text("Couldn't save — check Photos permission"),
        findsOneWidget);
  });
}
