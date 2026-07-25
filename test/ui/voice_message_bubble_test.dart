import 'dart:io';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/data/app_database.dart' hide Contact;
import 'package:bluetooth_chat/data/file_repository.dart';
import 'package:bluetooth_chat/data/file_storage.dart';
import 'package:bluetooth_chat/ui/chat/voice_message_bubble.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/misc.dart' show Override;

import '../support/fake_voice_player.dart';

/// Widget tests for [VoiceMessageBubble], driven purely by overriding
/// `fileTransferProgressProvider(fileId)` and `voicePlayerProvider` -- never
/// the real `just_audio` plugin, per the P3 Task 6 brief. Each test crafts
/// an audio [FileRow] fixture for one transfer state and asserts the
/// matching play/receiving sub-widgets.
void main() {
  const messageId = 'vmsg-1';
  const fileId = 'voicefeed';

  // Backs `fileStorageProvider`: VoiceMessageBubble now resolves the stored
  // `localPath` through the current FileStorage before handing it to the
  // player (see fileStorageProvider's doc). A fixed temp baseDir makes
  // `storage.resolve(...)` deterministic so assertions can reference it.
  late Directory tempDir;
  late FileStorage storage;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('voice_bubble_test_');
    storage = FileStorage(tempDir);
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Message message() => Message(
        id: messageId,
        conversationId: 'dm:peer',
        senderId: 'sender-hex',
        kind: 'file',
        body: 'voice-123.m4a',
        fileId: fileId,
        status: 'sent',
        createdAt: 1000,
      );

  Future<void> pump(
    WidgetTester tester, {
    required FileRow? row,
    required FakeVoicePlayer player,
    bool isMine = true,
    List<Override> extraOverrides = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          fileTransferProgressProvider(
            fileId,
          ).overrideWith((ref) => Stream.value(row)),
          voicePlayerProvider.overrideWithValue(player),
          fileStorageProvider.overrideWithValue(storage),
          ...extraOverrides,
        ],
        child: MaterialApp(
          home: Scaffold(
            body: VoiceMessageBubble(message: message(), isMine: isMine),
          ),
        ),
      ),
    );
    // Not pumpAndSettle: the receiving state renders an indeterminate
    // CircularProgressIndicator that animates forever. A couple of plain
    // pumps flush the StreamProvider's first (synchronous) emission.
    await tester.pump();
    await tester.pump();
  }

  FileRow audioRow({
    String? localPath,
    String state = 'complete',
    String direction = 'incoming',
    int bytesTransferred = 0,
    int size = 100,
    int? durationMs,
  }) {
    return FileRow(
      id: fileId,
      name: 'voice-123.m4a',
      mime: 'audio/mp4',
      size: size,
      sha256: '',
      localPath: localPath,
      direction: direction,
      state: state,
      bytesTransferred: bytesTransferred,
      durationMs: durationMs,
      viewOnce: false,
    );
  }

  testWidgets(
      'a complete audio row with a localPath shows a play button; tapping it '
      'calls the player.play with that path', (tester) async {
    final player = FakeVoicePlayer();
    await pump(
      tester,
      player: player,
      row: audioRow(localPath: '/tmp/received/voice-123.m4a'),
      isMine: false,
    );

    final playButton = find.byKey(const Key('voice-play-$messageId'));
    expect(playButton, findsOneWidget);

    await tester.tap(playButton);
    await tester.pump();

    expect(player.playCallCount, 1);
    // The bubble resolves the stored localPath through the current
    // FileStorage before playing -- so the player receives the RESOLVED
    // absolute path, not the raw stored form.
    expect(
      player.lastPlayedPath,
      storage.resolve('/tmp/received/voice-123.m4a'),
    );
  });

  testWidgets(
      'an outgoing complete audio row with a localPath ALSO shows a play '
      'button (sender can replay their own voice note)', (tester) async {
    final player = FakeVoicePlayer();
    await pump(
      tester,
      player: player,
      row: audioRow(
        localPath: '/tmp/received/voice-out.m4a',
        direction: 'outgoing',
      ),
      isMine: true,
    );

    expect(find.byKey(const Key('voice-play-$messageId')), findsOneWidget);
  });

  testWidgets(
      'a transferring row with no localPath shows the receiving placeholder, '
      'not a play button', (tester) async {
    final player = FakeVoicePlayer();
    await pump(
      tester,
      player: player,
      row: audioRow(
        localPath: null,
        state: 'transferring',
        direction: 'incoming',
        bytesTransferred: 500,
      ),
    );

    expect(find.byKey(const Key('voice-play-$messageId')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.textContaining('Receiving'), findsOneWidget);
  });

  testWidgets('a null row (no transfer yet) shows the receiving placeholder',
      (tester) async {
    final player = FakeVoicePlayer();
    await pump(tester, player: player, row: null);

    expect(find.byKey(const Key('voice-play-$messageId')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets(
      'tapping play then pause toggles the icon and calls player.pause',
      (tester) async {
    final player = FakeVoicePlayer();
    await pump(
      tester,
      player: player,
      row: audioRow(localPath: '/tmp/received/voice-123.m4a'),
      isMine: false,
    );

    final playButton = find.byKey(const Key('voice-play-$messageId'));
    await tester.tap(playButton);
    await tester.pump();
    expect(player.playCallCount, 1);

    // Now playing (currentPath == this path, playingStream emitted true) --
    // tapping again pauses.
    await tester.tap(playButton);
    await tester.pump();
    expect(player.pauseCallCount, 1);
  });

  testWidgets(
      'a play() failure (e.g. the underlying file is gone) is caught, not '
      'thrown -- Finding 5', (tester) async {
    final player = FakeVoicePlayer()..playError = Exception('file gone');
    await pump(
      tester,
      player: player,
      row: audioRow(localPath: '/tmp/received/gone.m4a'),
      isMine: false,
    );

    final playButton = find.byKey(const Key('voice-play-$messageId'));
    await tester.tap(playButton);
    await tester.pump();

    // The tap was attempted and failed inside the player, but nothing
    // escaped the onPressed handler -- flutter_test would otherwise fail
    // this test on an uncaught async exception.
    expect(player.playCallCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'shows the stored total duration without the note ever being played '
      '(the 0:00-until-played bug)', (tester) async {
    final player = FakeVoicePlayer();
    await pump(
      tester,
      row: audioRow(localPath: '/tmp/v.m4a', durationMs: 63000),
      player: player,
    );

    expect(find.text('1:03'), findsOneWidget);
    expect(player.playCallCount, 0);
  });

  testWidgets(
      'null durationMs with a localPath triggers a probe that persists the '
      'probed value', (tester) async {
    final player = FakeVoicePlayer()
      ..probeDurationResult = const Duration(seconds: 8);

    var persistedFileId = '';
    var persistedMs = 0;
    await pump(
      tester,
      row: audioRow(localPath: '/tmp/v.m4a', durationMs: null),
      player: player,
      extraOverrides: [
        // The bubble probes with the RESOLVED path (see _Player: it resolves
        // localPath through FileStorage first), so the family key here must
        // be the resolved form, not the raw stored '/tmp/v.m4a'.
        voiceDurationProbeProvider(
          (fileId: fileId, path: storage.resolve('/tmp/v.m4a')),
        ).overrideWith((ref) async {
          // Mirror the real provider body against the fake player, minus
          // the DB: record what would be persisted.
          final d = await player.probeDuration(storage.resolve('/tmp/v.m4a'));
          persistedFileId = fileId;
          persistedMs = d!.inMilliseconds;
          return persistedMs;
        }),
      ],
    );
    await tester.pump();

    expect(player.probeDurationCallCount, 1);
    expect(persistedFileId, fileId);
    expect(persistedMs, 8000);
  });

  testWidgets(
      'an outgoing note mid-transfer shows a progress bar, not the player',
      (tester) async {
    await pump(
      tester,
      row: audioRow(
        localPath: '/tmp/v.m4a',
        state: 'transferring',
        bytesTransferred: 40,
        size: 100,
        durationMs: 5000,
      ),
      player: FakeVoicePlayer(),
      isMine: true,
    );

    expect(find.byKey(const Key('voice-progress-$messageId')), findsOneWidget);
    expect(find.byKey(const Key('voice-play-$messageId')), findsNothing);
    final bar = tester.widget<LinearProgressIndicator>(
      find.descendant(
        of: find.byKey(const Key('voice-progress-$messageId')),
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(bar.value, closeTo(0.4, 0.001));
  });

  testWidgets('a failed outgoing note shows the failed state', (tester) async {
    await pump(
      tester,
      row: audioRow(
        localPath: '/tmp/v.m4a',
        state: 'failed',
        durationMs: 5000,
      ),
      player: FakeVoicePlayer(),
      isMine: true,
    );

    expect(find.byKey(const Key('voice-failed-$messageId')), findsOneWidget);
    expect(find.byKey(const Key('voice-play-$messageId')), findsNothing);
  });

  testWidgets(
      'an INCOMING complete note still shows the player (progress states '
      'only apply to outgoing)', (tester) async {
    await pump(
      tester,
      row: audioRow(localPath: '/tmp/v.m4a', state: 'complete',
          durationMs: 5000),
      player: FakeVoicePlayer(),
      isMine: false,
    );

    expect(find.byKey(const Key('voice-play-$messageId')), findsOneWidget);
  });

  test('voiceDurationProbeProvider probes and persists durationMs', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = FileRepository(db);
    await repo.saveOutgoingCopy(
      id: 'abc',
      name: 'v.m4a',
      mime: 'audio/mp4',
      size: 1,
      localPath: '/tmp/v.m4a',
    );
    final player = FakeVoicePlayer()
      ..probeDurationResult = const Duration(milliseconds: 4500);

    final container = ProviderContainer(overrides: [
      voicePlayerProvider.overrideWithValue(player),
      fileRepositoryProvider.overrideWith((ref) async => repo),
    ]);
    addTearDown(container.dispose);

    final ms = await container.read(
      voiceDurationProbeProvider((fileId: 'abc', path: '/tmp/v.m4a')).future,
    );

    expect(ms, 4500);
    expect((await repo.byId('abc'))!.durationMs, 4500);
  });
}
