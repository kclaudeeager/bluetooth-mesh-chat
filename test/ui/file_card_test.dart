import 'dart:io';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/data/app_database.dart' hide Contact;
import 'package:bluetooth_chat/ui/chat/file_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Widget tests for [FileCard], driven purely by overriding
/// `fileTransferProgressProvider(fileId)` -- never the real plugins
/// (`file_picker`/`share_plus`) or the BLE transport, per the P3 Task 5
/// brief. Each test crafts a [FileRow] fixture for one transfer state and
/// asserts the matching sub-widgets/keys.
void main() {
  const messageId = 'msg-1';
  const fileId = 'abcd1234';

  Message message() => Message(
        id: messageId,
        conversationId: 'dm:peer',
        senderId: 'sender-hex',
        kind: 'file',
        body: 'photo.jpg',
        fileId: fileId,
        status: 'sent',
        createdAt: 1000,
      );

  Future<void> pump(
    WidgetTester tester, {
    required FileRow? row,
    bool isMine = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          fileTransferProgressProvider(
            fileId,
          ).overrideWith((ref) => Stream.value(row)),
        ],
        child: MaterialApp(
          home: Scaffold(body: FileCard(message: message(), isMine: isMine)),
        ),
      ),
    );
    // Not pumpAndSettle: the loading/offering states render an
    // indeterminate CircularProgressIndicator/LinearProgressIndicator,
    // which animates forever and would make pumpAndSettle time out. A
    // couple of plain pumps are enough to flush the StreamProvider's first
    // (synchronous) emission and one frame.
    await tester.pump();
    await tester.pump();
  }

  testWidgets('null FileRow (no row yet) renders a placeholder with the '
      "message's filename and a spinner", (tester) async {
    await pump(tester, row: null);

    expect(find.byKey(const Key('file-card-msg-1')), findsOneWidget);
    expect(find.text('photo.jpg'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets(
      'transferring (outgoing) shows a progress bar, KB text, and a cancel '
      'button', (tester) async {
    await pump(
      tester,
      row: const FileRow(
        id: fileId,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        size: 2000,
        sha256: '',
        direction: 'outgoing',
        state: 'transferring',
        bytesTransferred: 500,
        viewOnce: false,
      ),
    );

    expect(find.byKey(const Key('file-card-msg-1')), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('0.5 / 2.0 KB'), findsOneWidget);
    expect(find.byKey(const Key('file-card-cancel-msg-1')), findsOneWidget);
  });

  testWidgets('offering (incoming, in practice never live -- see class doc) '
      'shows a progress bar with no cancel button', (tester) async {
    await pump(
      tester,
      row: const FileRow(
        id: fileId,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        size: 2000,
        sha256: '',
        direction: 'incoming',
        state: 'offering',
        bytesTransferred: 0,
        viewOnce: false,
      ),
    );

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('file-card-cancel-msg-1')), findsNothing);
  });

  testWidgets(
      'complete with a localPath (incoming, on disk) shows the file icon, '
      'size, and an Open/Share button -- non-image mime, since an image '
      'mime + localPath now renders the P3 Task 6b thumbnail instead (see '
      "that group below)", (tester) async {
    await pump(
      tester,
      row: const FileRow(
        id: fileId,
        name: 'doc.pdf',
        mime: 'application/pdf',
        size: 2048,
        sha256: '',
        localPath: '/tmp/doc.pdf',
        direction: 'incoming',
        state: 'complete',
        bytesTransferred: 2048,
        viewOnce: false,
      ),
      isMine: false,
    );

    expect(find.text('doc.pdf'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.byIcon(Icons.insert_drive_file), findsOneWidget);
    expect(find.byKey(const Key('file-card-open-msg-1')), findsOneWidget);
    expect(find.text('Sent'), findsNothing);
  });

  testWidgets(
      'complete with no localPath (my own outgoing file) shows a "Sent" '
      'affordance and no Open/Share button', (tester) async {
    await pump(
      tester,
      row: const FileRow(
        id: fileId,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        size: 1024,
        sha256: '',
        direction: 'outgoing',
        state: 'complete',
        bytesTransferred: 1024,
        viewOnce: false,
      ),
    );

    expect(find.text('Sent'), findsOneWidget);
    expect(find.byKey(const Key('file-card-open-msg-1')), findsNothing);
  });

  testWidgets('failed renders an error icon and a failed label',
      (tester) async {
    await pump(
      tester,
      row: const FileRow(
        id: fileId,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        size: 1024,
        sha256: '',
        direction: 'outgoing',
        state: 'failed',
        bytesTransferred: 200,
        viewOnce: false,
      ),
    );

    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.textContaining('Transfer failed'), findsOneWidget);
  });

  testWidgets('cancelled renders an error icon and a cancelled label',
      (tester) async {
    await pump(
      tester,
      row: const FileRow(
        id: fileId,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        size: 1024,
        sha256: '',
        direction: 'outgoing',
        state: 'cancelled',
        bytesTransferred: 200,
        viewOnce: false,
      ),
    );

    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.textContaining('Cancelled'), findsOneWidget);
  });

  group('inline image thumbnail (P3 Task 6b)', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('file_card_thumb_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    testWidgets(
        'complete image/* row with a localPath renders the thumbnail (via '
        "errorBuilder, since the temp file's bytes aren't a real image)",
        (tester) async {
      final file = File('${tempDir.path}/photo.jpg')
        ..writeAsBytesSync([1, 2, 3, 4]);

      await pump(
        tester,
        row: FileRow(
          id: fileId,
          name: 'photo.jpg',
          mime: 'image/jpeg',
          size: 4,
          sha256: '',
          localPath: file.path,
          direction: 'incoming',
          state: 'complete',
          bytesTransferred: 4,
          viewOnce: false,
        ),
        isMine: false,
      );

      expect(
        find.byKey(const Key('file-card-thumb-msg-1')),
        findsOneWidget,
      );
      expect(find.text('photo.jpg'), findsOneWidget);
      expect(find.byKey(const Key('file-card-open-msg-1')), findsOneWidget);
    });

    testWidgets(
        'complete non-image row with a localPath does NOT render the '
        'thumbnail -- unchanged icon path', (tester) async {
      final file = File('${tempDir.path}/doc.pdf')
        ..writeAsBytesSync([1, 2, 3, 4]);

      await pump(
        tester,
        row: FileRow(
          id: fileId,
          name: 'doc.pdf',
          mime: 'application/pdf',
          size: 4,
          sha256: '',
          localPath: file.path,
          direction: 'incoming',
          state: 'complete',
          bytesTransferred: 4,
          viewOnce: false,
        ),
        isMine: false,
      );

      expect(find.byKey(const Key('file-card-thumb-msg-1')), findsNothing);
      expect(find.byIcon(Icons.insert_drive_file), findsOneWidget);
    });

    testWidgets(
        'complete image/* row with no localPath (still transferring copy, '
        'my own outgoing before persistence) does NOT render the thumbnail',
        (tester) async {
      await pump(
        tester,
        row: const FileRow(
          id: fileId,
          name: 'photo.jpg',
          mime: 'image/jpeg',
          size: 4,
          sha256: '',
          direction: 'outgoing',
          state: 'complete',
          bytesTransferred: 4,
          viewOnce: false,
        ),
      );

      expect(find.byKey(const Key('file-card-thumb-msg-1')), findsNothing);
      expect(find.byIcon(Icons.image), findsOneWidget);
    });
  });

  group('opening the in-app viewer (F2 Task 2)', () {
    testWidgets(
        'tapping a completed image file opens MediaViewerScreen with the '
        'file path and mime', (tester) async {
      final dir = Directory.systemTemp.createTempSync('file_card_view_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      // A real 1x1 PNG on disk so Image.file decodes in the test (same
      // bytes as media_viewer_screen_test.dart's fixture).
      final png = File('${dir.path}/photo.png')
        ..writeAsBytesSync(const [
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00,
          0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00,
          0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
          0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x62,
          0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4,
          0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60,
          0x82,
        ]);

      await pump(
        tester,
        row: FileRow(
          id: fileId,
          name: 'photo.png',
          mime: 'image/png',
          size: 68,
          sha256: '',
          localPath: png.path,
          direction: 'incoming',
          state: 'complete',
          bytesTransferred: 68,
          viewOnce: false,
        ),
        isMine: false,
      );

      await tester.tap(find.byKey(const Key('file-card-view-$messageId')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('media-viewer')), findsOneWidget);
      expect(find.byKey(const Key('media-viewer-image')), findsOneWidget);
    });

    testWidgets(
        'a completed file with an unsupported-viewer mime has no view '
        'affordance (share only)', (tester) async {
      await pump(
        tester,
        row: const FileRow(
          id: fileId,
          name: 'archive.zip',
          mime: 'application/zip',
          size: 2048,
          sha256: '',
          localPath: '/tmp/archive.zip',
          direction: 'incoming',
          state: 'complete',
          bytesTransferred: 2048,
          viewOnce: false,
        ),
        isMine: false,
      );

      expect(
        find.byKey(const Key('file-card-view-$messageId')),
        findsNothing,
      );
      expect(find.byKey(const Key('file-card-open-$messageId')), findsOneWidget);
    });
  });
}
