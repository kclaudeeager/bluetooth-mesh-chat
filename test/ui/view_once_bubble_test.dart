import 'dart:io';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/data/app_database.dart' hide Contact;
import 'package:bluetooth_chat/data/file_repository.dart';
import 'package:bluetooth_chat/data/file_storage.dart';
import 'package:bluetooth_chat/data/view_once_janitor.dart';
import 'package:bluetooth_chat/ui/chat/view_once_bubble.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/misc.dart' show Override;

/// Test double for [FileRepository.markViewed]: counts calls and returns
/// each entry of [results] in turn (repeating the last entry once
/// exhausted), so a test can script "first tap burns, second tap no-ops"
/// deterministically -- without needing a real drift database to exercise
/// [FileRepository]'s atomic `viewed_at IS NULL` gate.
class _FakeFileRepository extends FileRepository {
  _FakeFileRepository(super.db);

  int markViewedCalls = 0;
  List<bool> results = [true];

  @override
  Future<bool> markViewed(String id, int nowMs) async {
    final index = markViewedCalls < results.length
        ? markViewedCalls
        : results.length - 1;
    markViewedCalls++;
    return results[index];
  }
}

/// Test double for [ViewOnceJanitor.consume]: just records every call
/// instead of touching disk/the database, so tests can assert
/// [ViewOnceBubble] calls it exactly once, with the right id/path, after
/// the pushed viewer is popped.
class _FakeJanitor extends ViewOnceJanitor {
  _FakeJanitor(super.repo, super.storage);

  final List<String> consumedIds = [];
  final List<String?> consumedPaths = [];

  @override
  Future<void> consume(String id, {String? localPath}) async {
    consumedIds.add(id);
    consumedPaths.add(localPath);
  }
}

const _pngBytes = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, //
  0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00,
  0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x62,
  0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4,
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60,
  0x82,
];

/// Widget tests for [ViewOnceBubble] -- the F5 self-destructing-attachment
/// bubble. Each of the four states (see the class doc) is driven purely by
/// constructing a [FileRow] fixture, mirroring `file_card_test.dart`/
/// `voice_message_bubble_test.dart`'s style. The tap-to-burn group also
/// overrides `fileRepositoryProvider`/`viewOnceJanitorProvider` with fakes
/// so the double-tap gate and post-viewer cleanup can be asserted without a
/// real drift database or filesystem cleanup.
void main() {
  const messageId = 'msg-vo-1';
  const fileId = 'feedface';

  Message message({String? caption}) => Message(
        id: messageId,
        conversationId: 'dm:peer',
        senderId: 'sender-hex',
        kind: 'file',
        body: 'photo.png',
        fileId: fileId,
        status: 'sent',
        createdAt: 1000,
        caption: caption,
      );

  FileRow row({
    String? localPath,
    int? viewedAt,
    String direction = 'incoming',
    String state = 'complete',
  }) {
    return FileRow(
      id: fileId,
      name: 'photo.png',
      mime: 'image/png',
      size: 68,
      sha256: '',
      localPath: localPath,
      direction: direction,
      state: state,
      bytesTransferred: 68,
      viewOnce: true,
      viewedAt: viewedAt,
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    required FileRow row,
    bool isMine = false,
    List<Override> overrides = const [],
    String? caption,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: Scaffold(
            body: ViewOnceBubble(
              message: message(caption: caption),
              isMine: isMine,
              row: row,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('renders the message caption under the view-once stub (F8)',
      (tester) async {
    await pump(
      tester,
      row: row(localPath: '/tmp/photo.png'),
      isMine: false,
      caption: 'guess where this is',
    );
    expect(find.text('guess where this is'), findsOneWidget);
  });

  testWidgets('viewedAt set renders the inert "Viewed" stub', (tester) async {
    await pump(tester, row: row(viewedAt: 5000));

    expect(find.byKey(const Key('view-once-viewed-$messageId')),
        findsOneWidget);
    expect(find.text('Viewed'), findsOneWidget);
    expect(
        find.byKey(const Key('view-once-stub-$messageId')), findsNothing);
  });

  testWidgets(
      'incoming, a localPath, not yet viewed renders the tappable '
      '"View once" stub', (tester) async {
    await pump(tester, row: row(localPath: '/tmp/photo.png'), isMine: false);

    expect(
        find.byKey(const Key('view-once-stub-$messageId')), findsOneWidget);
    expect(find.text('View once'), findsOneWidget);
  });

  testWidgets(
      'incoming, no localPath, not yet viewed renders "No longer '
      'available"', (tester) async {
    await pump(tester, row: row(localPath: null), isMine: false);

    expect(find.byKey(const Key('view-once-unavailable-$messageId')),
        findsOneWidget);
    expect(find.text('No longer available'), findsOneWidget);
  });

  testWidgets(
      'outgoing (isMine) never shows a preview -- a sent-state stub keyed '
      'by row.state, even when localPath happens to be set', (tester) async {
    await pump(
      tester,
      row: row(direction: 'outgoing', state: 'complete'),
      isMine: true,
    );

    expect(find.byKey(const Key('view-once-outgoing-$messageId')),
        findsOneWidget);
    expect(find.textContaining('Sent'), findsOneWidget);
    expect(
        find.byKey(const Key('view-once-stub-$messageId')), findsNothing);
  });

  testWidgets('outgoing failed reflects row.state, not a generic label',
      (tester) async {
    await pump(
      tester,
      row: row(direction: 'outgoing', state: 'failed'),
      isMine: true,
    );

    expect(find.byKey(const Key('view-once-outgoing-$messageId')),
        findsOneWidget);
    expect(find.textContaining('Failed'), findsOneWidget);
  });

  group('tapping the stub burns, opens the viewer, and consumes on pop', () {
    late Directory tempDir;
    late FileStorage storage;
    late AppDatabase db;
    late _FakeFileRepository repo;
    late _FakeJanitor janitor;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('view_once_bubble_test_');
      storage = FileStorage(tempDir);
      db = AppDatabase(NativeDatabase.memory());
      repo = _FakeFileRepository(db);
      janitor = _FakeJanitor(repo, storage);
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    testWidgets(
        'first tap burns exactly once, pushes MediaViewerScreen (allowSave: '
        'false) showing the RESOLVED image, and consumes the file once '
        'popped; a second tap on the still-unburned-in-this-fixture stub is '
        'a no-op (double-tap gate)', (tester) async {
      // Written via FileStorage so `localPath` is the STORED (relative)
      // form, exactly as a real received view-once row persists it -- the
      // bubble must resolve() it back onto the current baseDir to open.
      // Write SYNC (not async storage.saveBytes): async File I/O in a test
      // body outside tester.runAsync never completes under flutter_test's
      // fake-async zone and hangs the test. `stored` is still the STORED
      // (relative) form a real received view-once row persists, so the
      // bubble must resolve() it back onto the current baseDir to open.
      final stored = storage.relativePathFor(id: fileId, name: 'photo.png');
      File(storage.resolve(stored))
        ..createSync(recursive: true)
        ..writeAsBytesSync(_pngBytes);
      repo.results = [true, false];

      await pump(
        tester,
        row: row(localPath: stored),
        isMine: false,
        overrides: [
          fileRepositoryProvider.overrideWith((ref) async => repo),
          viewOnceJanitorProvider.overrideWith((ref) async => janitor),
          fileStorageProvider.overrideWithValue(storage),
        ],
      );
      // A second pump so the async fileStorageProvider resolves and the
      // stub's onTap is wired up (see ViewOnceBubble: onTap is null until
      // fs is ready).
      await tester.pump();

      await tester.tap(find.byKey(const Key('view-once-stub-$messageId')));
      // Plain pumps, not pumpAndSettle: the pushed viewer renders a real
      // Image.file whose async decode never completes under the test clock,
      // so pumpAndSettle would spin forever (see file_card_test's note).
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(repo.markViewedCalls, 1);
      expect(find.byKey(const Key('media-viewer')), findsOneWidget);
      // The viewer opened on the RESOLVED path -- the image widget renders.
      expect(find.byKey(const Key('media-viewer-image')), findsOneWidget);
      // allowSave:false -- neither save nor share affordance rendered.
      expect(find.byKey(const Key('media-viewer-save')), findsNothing);
      expect(find.byKey(const Key('media-viewer-share')), findsNothing);
      // Not consumed yet -- only once the viewer is popped.
      expect(janitor.consumedIds, isEmpty);

      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(janitor.consumedIds, [fileId]);
      // The janitor is handed the STORED (unresolved) value -- it resolves
      // internally (see ViewOnceJanitor.consume) -- so this stays relative.
      expect(janitor.consumedPaths, [stored]);

      // Second tap: markViewed's atomic gate says no this time (scripted
      // via repo.results) -- no second viewer push, no second consume.
      await tester.tap(find.byKey(const Key('view-once-stub-$messageId')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(repo.markViewedCalls, 2);
      expect(find.byKey(const Key('media-viewer')), findsNothing);
      expect(janitor.consumedIds, [fileId]);
    });
  });
}
