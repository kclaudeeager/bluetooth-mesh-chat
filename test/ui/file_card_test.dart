import 'dart:io';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/data/app_database.dart' hide Contact;
import 'package:bluetooth_chat/data/file_storage.dart';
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
    // Backs `fileStorageProvider`. Tests that don't care about resolving to
    // a REAL on-disk file (most of them -- localPath is just a string that
    // gates rendering) get a harmless default over `Directory.systemTemp`
    // (always exists, never written to here); tests that need `resolve()`
    // to actually find bytes on disk (the thumbnail/view-in-app group) pass
    // the `FileStorage` they wrote those bytes through.
    FileStorage? fileStorage,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          fileTransferProgressProvider(
            fileId,
          ).overrideWith((ref) => Stream.value(row)),
          fileStorageProvider.overrideWithValue(fileStorage ?? FileStorage(Directory.systemTemp)),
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
    // NOTE: these tests prove FileCard's responsibility -- that a stored path
    // is RESOLVED at this read site so the row becomes viewable -- WITHOUT
    // tapping into the pushed viewer or rendering an image thumbnail. Both of
    // those build a real `Image.file` whose genuine async decode of an
    // existing-but-nonsense file never settles under the widget-test clock and
    // hangs the test. So we use a PDF mime: still viewable (view affordance
    // present) but NO inline thumbnail (that's `image/*`-only), so no decode.
    // MediaViewerScreen's own rendering is covered by
    // media_viewer_screen_test.dart; resolve()/legacy re-root is covered
    // exhaustively (unit) by file_storage_test.dart.
    testWidgets(
        'a completed viewable file is viewable via its RESOLVED (relative) '
        'stored path', (tester) async {
      final dir = Directory.systemTemp.createTempSync('file_card_view_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final storage = FileStorage(dir);
      // Write the file SYNCHRONOUSLY (mirroring the thumbnail tests): async
      // FileStorage.saveBytes in a test body outside tester.runAsync never
      // completes under flutter_test's fake-async zone and hangs the test.
      final stored = storage.relativePathFor(id: fileId, name: 'doc.pdf');
      File(storage.resolve(stored))
        ..createSync(recursive: true)
        ..writeAsBytesSync(const [1, 2, 3, 4]);

      await pump(
        tester,
        row: FileRow(
          id: fileId,
          name: 'doc.pdf',
          mime: 'application/pdf',
          size: 4,
          sha256: '',
          localPath: stored,
          direction: 'incoming',
          state: 'complete',
          bytesTransferred: 4,
          viewOnce: false,
        ),
        isMine: false,
        fileStorage: storage,
      );

      // resolve() produced a usable on-disk path -> the row is viewable.
      expect(File(storage.resolve(stored)).existsSync(), isTrue);
      expect(find.byKey(const Key('file-card-view-$messageId')), findsOneWidget);
    });

    testWidgets(
        'a LEGACY-ABSOLUTE stored localPath (a bogus old container prefix) '
        'still resolves onto the CURRENT baseDir -- the recovery guarantee, '
        'proven at this read site', (tester) async {
      final dir = Directory.systemTemp.createTempSync(
        'file_card_legacy_view_test_',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final storage = FileStorage(dir);
      // Sync write (see the sibling test's note on why not saveBytes).
      final stored = storage.relativePathFor(id: fileId, name: 'legacy.pdf');
      File(storage.resolve(stored))
        ..createSync(recursive: true)
        ..writeAsBytesSync(const [1, 2, 3, 4]);
      final legacyAbsolute =
          '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/'
          '$stored';

      await pump(
        tester,
        row: FileRow(
          id: fileId,
          name: 'legacy.pdf',
          mime: 'application/pdf',
          size: 4,
          sha256: '',
          localPath: legacyAbsolute,
          direction: 'incoming',
          state: 'complete',
          bytesTransferred: 4,
          viewOnce: false,
        ),
        isMine: false,
        fileStorage: storage,
      );

      // resolve() re-roots the stale legacy-container path onto the CURRENT
      // baseDir and finds the real bytes on disk -- the recovery guarantee --
      // so the row is still viewable.
      expect(File(storage.resolve(legacyAbsolute)).existsSync(), isTrue);
      expect(find.byKey(const Key('file-card-view-$messageId')), findsOneWidget);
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
