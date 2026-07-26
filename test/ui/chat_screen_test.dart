import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_chat/app/preferences.dart';
import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/data/app_database.dart' hide Contact;
import 'package:bluetooth_chat/data/file_repository.dart';
import 'package:bluetooth_chat/data/file_storage.dart';
import 'package:bluetooth_chat/data/message_repository.dart';
import 'package:bluetooth_chat/services/chat_service.dart';
import 'package:bluetooth_chat/ui/chat/chat_screen.dart';
import 'package:bluetooth_chat/app/null_transport.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/misc.dart' show Override;

import '../support/fake_voice_player.dart';
import '../support/fake_voice_recorder.dart';
import 'test_harness.dart';

/// A [ChatService] "spy": overrides only the two send methods to record
/// what they were called with, without touching the real
/// router/crypto/persistence path. The base-class dependencies
/// (identity/router/contacts/messages) are real-but-inert objects (an
/// un-started `MeshRouter` over `NullTransport`, an in-memory
/// `MessageRepository`) that this spy's overrides never actually invoke.
class _SpyChatService extends ChatService {
  _SpyChatService({
    required super.identity,
    required super.router,
    required super.contacts,
    required super.messages,
    required super.fileTransfer,
    required super.fileRepository,
    required super.fileStorage,
  });

  DeviceId? lastDmTo;
  String? lastDmText;
  String? lastNearbyText;
  int sendDmCallCount = 0;
  int sendNearbyCallCount = 0;

  DeviceId? lastFileDmTo;
  String? lastFileDmName;
  String? lastFileDmMime;
  Uint8List? lastFileDmBytes;
  int? lastFileDmDurationMs;
  bool? lastFileDmViewOnce;
  int sendFileDmCallCount = 0;

  @override
  Future<void> sendDm(DeviceId to, String text) async {
    sendDmCallCount++;
    lastDmTo = to;
    lastDmText = text;
  }

  @override
  Future<void> sendNearby(String text) async {
    sendNearbyCallCount++;
    lastNearbyText = text;
  }

  String? lastFileDmCaption;

  @override
  Future<void> sendFileDm({
    required DeviceId to,
    required String name,
    required String mime,
    required Uint8List bytes,
    int? durationMs,
    bool viewOnce = false,
    String? caption,
  }) async {
    sendFileDmCallCount++;
    lastFileDmTo = to;
    lastFileDmName = name;
    lastFileDmMime = mime;
    lastFileDmBytes = bytes;
    lastFileDmDurationMs = durationMs;
    lastFileDmViewOnce = viewOnce;
    lastFileDmCaption = caption;
  }
}

/// Test override for [viewOnceDefaultProvider] (F5 Task 5) that's simply
/// pinned `true`, regardless of `SharedPreferences` state -- avoids needing
/// a real `sharedPreferencesProvider` override just to flip this one pref.
class _AlwaysTrueViewOnceDefault extends ViewOnceDefaultNotifier {
  @override
  bool build() => true;
}

Future<_SpyChatService> _buildSpy() async {
  final identity = await Identity.generate(displayName: 'Me');
  final contacts = InMemoryContactStore();
  final router = MeshRouter(
    identity: identity,
    transport: NullTransport(),
    contacts: contacts,
  );
  final messages = MessageRepository(AppDatabase(NativeDatabase.memory()));
  final fileTransfer = FileTransferService(
    identity: identity,
    router: router,
    contacts: contacts,
  );
  return _SpyChatService(
    identity: identity,
    router: router,
    contacts: contacts,
    messages: messages,
    fileTransfer: fileTransfer,
    fileRepository: FileRepository(AppDatabase(NativeDatabase.memory())),
    fileStorage: FileStorage(
      Directory.systemTemp.createTempSync('chat_screen_test_spy_'),
    ),
  );
}

void main() {
  setUpAll(() {
    // This file's spy ChatService and testOverrides() each construct their
    // own independent in-memory AppDatabase (by design -- the spy's is
    // never actually queried), so silence drift's "opened twice" heuristic
    // warning (same rationale as test/app/providers_test.dart).
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  final myId = DeviceId.fromHex('a1' * 16);
  final peerId = DeviceId.fromHex('b2' * 16);
  final conversationId = MessageRepository.dmConversationId(peerId);

  testWidgets(
    'renders MY messages right-aligned with the status-matching delivery '
    "tick, and others' messages left-aligned with no tick",
    (tester) async {
      final messages = [
        Message(
          id: 'm-theirs',
          conversationId: conversationId,
          senderId: peerId.hex,
          kind: 'text',
          body: 'Hi from Bob',
          status: 'received',
          createdAt: 1000,
        ),
        Message(
          id: 'm-sending',
          conversationId: conversationId,
          senderId: myId.hex,
          kind: 'text',
          body: 'sending msg',
          status: 'sending',
          createdAt: 1001,
        ),
        Message(
          id: 'm-sent',
          conversationId: conversationId,
          senderId: myId.hex,
          kind: 'text',
          body: 'sent msg',
          status: 'sent',
          createdAt: 1002,
        ),
        Message(
          id: 'm-delivered',
          conversationId: conversationId,
          senderId: myId.hex,
          kind: 'text',
          body: 'delivered msg',
          status: 'delivered',
          createdAt: 1003,
        ),
        Message(
          id: 'm-failed',
          conversationId: conversationId,
          senderId: myId.hex,
          kind: 'text',
          body: 'failed msg',
          status: 'failed',
          createdAt: 1004,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(messages)),
            myDeviceIdProvider.overrideWith((ref) async => myId),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Every status-specific tick appears exactly once (each fixture
      // message above has a distinct status), proving MY messages carry
      // the correct tick for their status.
      expect(find.byKey(const Key('delivery-tick-sending')), findsOneWidget);
      expect(find.byKey(const Key('delivery-tick-sent')), findsOneWidget);
      expect(find.byKey(const Key('delivery-tick-delivered')), findsOneWidget);
      expect(find.byKey(const Key('delivery-tick-failed')), findsOneWidget);

      // The incoming ('received') message shows no tick at all.
      final screenWidth = tester.getSize(find.byType(MaterialApp)).width;
      final theirsBubble = find.byKey(const Key('message-bubble-m-theirs'));
      final mineBubble = find.byKey(const Key('message-bubble-m-delivered'));
      expect(theirsBubble, findsOneWidget);
      expect(mineBubble, findsOneWidget);

      // Geometric alignment check: MY bubble sits in the right half of the
      // screen, theirs in the left half.
      final theirsLeft = tester.getTopLeft(theirsBubble).dx;
      final mineLeft = tester.getTopLeft(mineBubble).dx;
      expect(theirsLeft, lessThan(screenWidth / 2));
      expect(mineLeft, greaterThan(screenWidth / 2));
    },
  );

  testWidgets(
    'typing and sending in a DM calls chatService.sendDm with the peer and '
    'typed text, then clears the input',
    (tester) async {
      final spy = await _buildSpy();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            chatServiceProvider.overrideWith((ref) async => spy),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('chat-input-field')),
        'hello there',
      );
      await tester.tap(find.byKey(const Key('chat-send-button')));
      await tester.pumpAndSettle();

      expect(spy.sendDmCallCount, 1);
      expect(spy.lastDmTo, peerId);
      expect(spy.lastDmText, 'hello there');
      expect(spy.sendNearbyCallCount, 0);

      final field = tester.widget<TextField>(
        find.byKey(const Key('chat-input-field')),
      );
      expect(field.controller!.text, isEmpty);
    },
  );

  testWidgets('typing and sending in the Nearby channel (no peerId) calls '
      'chatService.sendNearby with the typed text', (tester) async {
    final spy = await _buildSpy();
    const nearbyId = MessageRepository.nearbyConversationId;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await testOverrides(),
          conversationMessagesProvider(
            nearbyId,
          ).overrideWith((ref) => Stream.value(const <Message>[])),
          myDeviceIdProvider.overrideWith((ref) async => myId),
          chatServiceProvider.overrideWith((ref) async => spy),
        ],
        child: const MaterialApp(
          home: ChatScreen(conversationId: nearbyId, title: 'Nearby'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('chat-input-field')),
      'yo everyone',
    );
    await tester.tap(find.byKey(const Key('chat-send-button')));
    await tester.pumpAndSettle();

    expect(spy.sendNearbyCallCount, 1);
    expect(spy.lastNearbyText, 'yo everyone');
    expect(spy.sendDmCallCount, 0);
  });

  testWidgets('shows an empty state when there are no messages yet', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await testOverrides(),
          conversationMessagesProvider(
            conversationId,
          ).overrideWith((ref) => Stream.value(const <Message>[])),
          myDeviceIdProvider.overrideWith((ref) async => myId),
        ],
        child: MaterialApp(
          home: ChatScreen(
            conversationId: conversationId,
            title: 'Bob',
            peerId: peerId,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-empty-state')), findsOneWidget);
  });

  testWidgets('the attach button is shown in a DM (peerId != null)', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await testOverrides(),
          conversationMessagesProvider(
            conversationId,
          ).overrideWith((ref) => Stream.value(const <Message>[])),
          myDeviceIdProvider.overrideWith((ref) async => myId),
        ],
        child: MaterialApp(
          home: ChatScreen(
            conversationId: conversationId,
            title: 'Bob',
            peerId: peerId,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-attach-button')), findsOneWidget);
  });

  testWidgets(
      'the attach button is hidden in the Nearby channel (peerId == null) '
      '-- file send is DM-only', (tester) async {
    const nearbyId = MessageRepository.nearbyConversationId;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await testOverrides(),
          conversationMessagesProvider(
            nearbyId,
          ).overrideWith((ref) => Stream.value(const <Message>[])),
          myDeviceIdProvider.overrideWith((ref) async => myId),
        ],
        child: const MaterialApp(
          home: ChatScreen(conversationId: nearbyId, title: 'Nearby'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-attach-button')), findsNothing);
  });

  testWidgets('the camera button is shown in a DM (peerId != null) '
      '-- P3 Task 6b', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await testOverrides(),
          conversationMessagesProvider(
            conversationId,
          ).overrideWith((ref) => Stream.value(const <Message>[])),
          myDeviceIdProvider.overrideWith((ref) async => myId),
        ],
        child: MaterialApp(
          home: ChatScreen(
            conversationId: conversationId,
            title: 'Bob',
            peerId: peerId,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-camera-button')), findsOneWidget);
  });

  testWidgets(
      'the camera button is hidden in the Nearby channel (peerId == null) '
      '-- camera capture is DM-only, P3 Task 6b', (tester) async {
    const nearbyId = MessageRepository.nearbyConversationId;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await testOverrides(),
          conversationMessagesProvider(
            nearbyId,
          ).overrideWith((ref) => Stream.value(const <Message>[])),
          myDeviceIdProvider.overrideWith((ref) async => myId),
        ],
        child: const MaterialApp(
          home: ChatScreen(conversationId: nearbyId, title: 'Nearby'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat-camera-button')), findsNothing);
  });

  testWidgets(
      "a kind:'file' message renders a FileCard (keyed by message id) "
      'instead of a text MessageBubble', (tester) async {
    final fileMessage = Message(
      id: 'm-file',
      conversationId: conversationId,
      senderId: myId.hex,
      kind: 'file',
      body: 'photo.jpg',
      fileId: 'deadbeef',
      status: 'sent',
      createdAt: 2000,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await testOverrides(),
          conversationMessagesProvider(
            conversationId,
          ).overrideWith((ref) => Stream.value([fileMessage])),
          myDeviceIdProvider.overrideWith((ref) async => myId),
          fileTransferProgressProvider(
            'deadbeef',
          ).overrideWith((ref) => Stream.value(null)),
        ],
        child: MaterialApp(
          home: ChatScreen(
            conversationId: conversationId,
            title: 'Bob',
            peerId: peerId,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('file-card-m-file')), findsOneWidget);
    expect(find.byKey(const Key('message-bubble-m-file')), findsNothing);
  });

  group('voice notes: mic recording UI', () {
    testWidgets('the mic button is shown in a DM (peerId != null)', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat-mic-button')), findsOneWidget);
    });

    testWidgets(
        'the mic button is hidden in the Nearby channel (peerId == null) '
        '-- voice notes are DM-only', (tester) async {
      const nearbyId = MessageRepository.nearbyConversationId;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              nearbyId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
          ],
          child: const MaterialApp(
            home: ChatScreen(conversationId: nearbyId, title: 'Nearby'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat-mic-button')), findsNothing);
    });

    testWidgets(
        'tapping mic enters the recording state (timer + stop/cancel '
        'visible, normal input row hidden)', (tester) async {
      final fakeRecorder = FakeVoiceRecorder();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Not pumpAndSettle: once recording starts, a periodic 1-second Timer
      // keeps scheduling frames forever (to tick the elapsed label), so
      // pumpAndSettle would never converge. A couple of plain pumps are
      // enough to flush the async hasPermission()/start() chain.
      await tester.tap(find.byKey(const Key('chat-mic-button')));
      await tester.pump();
      await tester.pump();

      expect(fakeRecorder.hasPermissionCallCount, 1);
      expect(fakeRecorder.startCallCount, 1);
      expect(find.byKey(const Key('chat-recording-timer')), findsOneWidget);
      expect(
        find.byKey(const Key('chat-recording-stop-button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('chat-recording-cancel-button')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('chat-input-field')), findsNothing);
      expect(find.byKey(const Key('chat-mic-button')), findsNothing);

      // Cancel the recording before teardown so the periodic 1-second elapsed
      // Timer is stopped explicitly here, not left to widget disposal — keeps
      // this test from leaving any live timer around teardown.
      await tester.tap(find.byKey(const Key('chat-recording-cancel-button')));
      await tester.pump();
      await tester.pump();

      await settleDriftWatchTeardown(tester);
    });

    testWidgets(
        'stop shows a preview (no auto-send); tapping send dispatches '
        'sendFileDm with the recorded bytes, an audio/* mime, and the '
        'elapsed duration in ms', (tester) async {
      final recordedBytes = Uint8List.fromList([9, 8, 7, 6, 5, 4, 3, 2, 1]);
      final fakeRecorder = FakeVoiceRecorder(stopBytes: recordedBytes);
      final spy = await _buildSpy();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
            voicePlayerProvider.overrideWithValue(FakeVoicePlayer()),
            chatServiceProvider.overrideWith((ref) async => spy),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat-mic-button')));
      await tester.pump();
      // Let 3 timer seconds elapse so a real duration is captured.
      await tester.pump(const Duration(seconds: 3));

      await tester.tap(find.byKey(const Key('chat-recording-stop-button')));
      await tester.pump();

      // Preview state: nothing sent yet, preview row with duration shown.
      expect(spy.sendFileDmCallCount, 0);
      expect(find.byKey(const Key('chat-voice-preview')), findsOneWidget);
      expect(find.byKey(const Key('chat-voice-preview-duration')),
          findsOneWidget);
      expect(find.text('0:03'), findsOneWidget);

      // F8: tapping the preview's send opens the pre-send sheet (view-once +
      // caption) rather than sending immediately.
      await tester.tap(find.byKey(const Key('chat-voice-preview-send')));
      await tester.pumpAndSettle();
      expect(spy.sendFileDmCallCount, 0);
      expect(find.byKey(const Key('pre-send-send')), findsOneWidget);

      // Confirm from the sheet — now it dispatches.
      await tester.tap(find.byKey(const Key('pre-send-send')));
      await tester.pumpAndSettle();

      expect(spy.sendFileDmCallCount, 1);
      expect(spy.lastFileDmBytes, recordedBytes);
      expect(spy.lastFileDmMime, 'audio/mp4');
      expect(spy.lastFileDmName, endsWith('.m4a'));
      expect(spy.lastFileDmDurationMs, 3000);
      // viewOnceDefaultProvider defaults to false (no override here), so the
      // sheet's toggle starts off and the voice note sends non-view-once.
      expect(spy.lastFileDmViewOnce, isFalse);
      // Preview row gone, temp file cleaned up, normal input row back.
      expect(find.byKey(const Key('chat-voice-preview')), findsNothing);
      expect(fakeRecorder.deleteFileCallCount, 1);
      expect(fakeRecorder.lastDeletedPath, fakeRecorder.stopPath);
      expect(find.byKey(const Key('chat-mic-button')), findsOneWidget);

      await settleDriftWatchTeardown(tester);
    });

    testWidgets(
        'F5 Task 5: with viewOnceDefaultProvider overridden true, sending a '
        'voice note dispatches sendFileDm with viewOnce: true', (tester) async {
      final recordedBytes = Uint8List.fromList([9, 8, 7, 6, 5, 4, 3, 2, 1]);
      final fakeRecorder = FakeVoiceRecorder(stopBytes: recordedBytes);
      final spy = await _buildSpy();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
            voicePlayerProvider.overrideWithValue(FakeVoicePlayer()),
            chatServiceProvider.overrideWith((ref) async => spy),
            viewOnceDefaultProvider.overrideWith(
              _AlwaysTrueViewOnceDefault.new,
            ),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat-mic-button')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.byKey(const Key('chat-recording-stop-button')));
      await tester.pump();
      // F8: the pre-send sheet's view-once toggle is pre-filled from the
      // (overridden-true) Settings default, so confirming sends view-once.
      await tester.tap(find.byKey(const Key('chat-voice-preview-send')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pre-send-send')));
      await tester.pumpAndSettle();

      expect(spy.sendFileDmCallCount, 1);
      expect(spy.lastFileDmViewOnce, isTrue);

      await settleDriftWatchTeardown(tester);
    });

    testWidgets(
        'discarding the preview deletes the temp file and sends nothing',
        (tester) async {
      final recordedBytes = Uint8List.fromList([9, 8, 7, 6, 5, 4, 3, 2, 1]);
      final fakeRecorder = FakeVoiceRecorder(stopBytes: recordedBytes);
      final spy = await _buildSpy();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
            voicePlayerProvider.overrideWithValue(FakeVoicePlayer()),
            chatServiceProvider.overrideWith((ref) async => spy),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat-mic-button')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('chat-recording-stop-button')));
      await tester.pump();

      await tester.tap(find.byKey(const Key('chat-voice-preview-discard')));
      await tester.pump();

      expect(spy.sendFileDmCallCount, 0);
      expect(fakeRecorder.deleteFileCallCount, 1);
      expect(find.byKey(const Key('chat-voice-preview')), findsNothing);
      expect(find.byKey(const Key('chat-mic-button')), findsOneWidget);

      await settleDriftWatchTeardown(tester);
    });

    testWidgets(
        'tapping play in the preview plays the kept temp file through the '
        'voice player', (tester) async {
      final recordedBytes = Uint8List.fromList([9, 8, 7, 6, 5, 4, 3, 2, 1]);
      final fakeRecorder = FakeVoiceRecorder(stopBytes: recordedBytes);
      final fakePlayer = FakeVoicePlayer();
      final spy = await _buildSpy();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
            voicePlayerProvider.overrideWithValue(fakePlayer),
            chatServiceProvider.overrideWith((ref) async => spy),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat-mic-button')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('chat-recording-stop-button')));
      await tester.pump();

      await tester.tap(find.byKey(const Key('chat-voice-preview-play')));
      await tester.pump();

      expect(fakePlayer.playCallCount, 1);
      expect(fakePlayer.lastPlayedPath, fakeRecorder.stopPath);

      await settleDriftWatchTeardown(tester);
    });

    testWidgets(
        'cancel discards the recording and returns to the normal input row '
        'without sending', (tester) async {
      final fakeRecorder = FakeVoiceRecorder();
      final spy = await _buildSpy();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
            chatServiceProvider.overrideWith((ref) async => spy),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat-mic-button')));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(const Key('chat-recording-cancel-button')));
      await tester.pump();
      await tester.pump();

      expect(fakeRecorder.cancelCallCount, 1);
      expect(fakeRecorder.stopCallCount, 0);
      expect(spy.sendFileDmCallCount, 0);
      expect(find.byKey(const Key('chat-input-field')), findsOneWidget);
      expect(find.byKey(const Key('chat-recording-timer')), findsNothing);

      await settleDriftWatchTeardown(tester);
    });

    testWidgets(
        'disposing the screen while actively recording (no explicit stop/'
        'cancel) still cancels the recorder -- Finding 1: the mic must not '
        'keep recording after the user navigates away', (tester) async {
      final fakeRecorder = FakeVoiceRecorder();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat-mic-button')));
      await tester.pump();
      await tester.pump();
      expect(fakeRecorder.startCallCount, 1);

      // Navigate away without tapping stop/cancel: replace the whole tree,
      // which disposes _ChatInputRowState while `_recording` is still true.
      await tester.pumpWidget(const SizedBox());

      expect(fakeRecorder.cancelCallCount, 1);
      expect(fakeRecorder.stopCallCount, 0);
    });

    testWidgets(
        'disposing the screen while VoiceRecorder.start() is still in '
        'flight cancels the recorder once start() resolves -- Finding 2: '
        'the async-start race must not leave a started recorder running',
        (tester) async {
      final startGate = Completer<void>();
      final fakeRecorder = FakeVoiceRecorder()..startDelay = startGate.future;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat-mic-button')));
      // One pump flushes hasPermission()'s microtask and reaches start(),
      // which then suspends on startGate -- start() has been called, but
      // `_recording` is never set true (dispose's own `if (_recording)`
      // catch-all can't help here; the fix inside _startRecording must).
      await tester.pump();
      expect(fakeRecorder.startCallCount, 1);
      expect(fakeRecorder.cancelCallCount, 0);

      // Dispose the screen while start() is still pending.
      await tester.pumpWidget(const SizedBox());

      // Now let start() resolve -- the widget is already disposed at this
      // point, so the resumed _startRecording must tear the recorder down.
      startGate.complete();
      await tester.pump();
      await tester.pump();

      expect(fakeRecorder.cancelCallCount, 1);
    });
  });

  group('F4 Task 5: chat app bar status, composer/recorder typing signals', () {
    Future<void> pumpChat(
      WidgetTester tester, {
      required List<Override> extraOverrides,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...await testOverrides(),
            conversationMessagesProvider(
              conversationId,
            ).overrideWith((ref) => Stream.value(const <Message>[])),
            myDeviceIdProvider.overrideWith((ref) async => myId),
            ...extraOverrides,
          ],
          child: MaterialApp(
            home: ChatScreen(
              conversationId: conversationId,
              title: 'Bob',
              peerId: peerId,
            ),
          ),
        ),
      );
    }

    group('app bar subtitle (chat-peer-status)', () {
      testWidgets('recording beats typing/online', (tester) async {
        await pumpChat(
          tester,
          extraOverrides: [
            onlineContactsProvider.overrideWith(
              (ref) => Stream.value({peerId.hex}),
            ),
            peerActivityProvider(
              peerId.hex,
            ).overrideWith((ref) => Stream.value(PeerActivity.recording)),
          ],
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('chat-peer-status')), findsOneWidget);
        expect(find.text('recording voice…'), findsOneWidget);
      });

      testWidgets('typing beats online', (tester) async {
        await pumpChat(
          tester,
          extraOverrides: [
            onlineContactsProvider.overrideWith(
              (ref) => Stream.value({peerId.hex}),
            ),
            peerActivityProvider(
              peerId.hex,
            ).overrideWith((ref) => Stream.value(PeerActivity.typing)),
          ],
        );
        await tester.pumpAndSettle();

        expect(find.text('typing…'), findsOneWidget);
        expect(find.text('online'), findsNothing);
      });

      testWidgets('online shown when stopped and peer hex is in the online '
          'set', (tester) async {
        await pumpChat(
          tester,
          extraOverrides: [
            onlineContactsProvider.overrideWith(
              (ref) => Stream.value({peerId.hex}),
            ),
            peerActivityProvider(
              peerId.hex,
            ).overrideWith((ref) => Stream.value(PeerActivity.stopped)),
          ],
        );
        await tester.pumpAndSettle();

        expect(find.text('online'), findsOneWidget);
      });

      testWidgets('nothing shown (no chat-peer-status text) when stopped '
          'and offline', (tester) async {
        await pumpChat(
          tester,
          extraOverrides: [
            onlineContactsProvider.overrideWith(
              (ref) => Stream.value(const <String>{}),
            ),
            peerActivityProvider(
              peerId.hex,
            ).overrideWith((ref) => Stream.value(PeerActivity.stopped)),
          ],
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('chat-peer-status')), findsNothing);
      });

      testWidgets('Nearby channel (no peerId) never shows a status subtitle',
          (tester) async {
        const nearbyId = MessageRepository.nearbyConversationId;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ...await testOverrides(),
              conversationMessagesProvider(
                nearbyId,
              ).overrideWith((ref) => Stream.value(const <Message>[])),
              myDeviceIdProvider.overrideWith((ref) async => myId),
            ],
            child: const MaterialApp(
              home: ChatScreen(conversationId: nearbyId, title: 'Nearby'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('chat-peer-status')), findsNothing);
      });
    });

    group('composer typing signal', () {
      testWidgets('typing non-empty text sends exactly one typing signal',
          (tester) async {
        final calls = <(DeviceId, PeerActivity)>[];
        await pumpChat(
          tester,
          extraOverrides: [
            sendTypingSignalProvider.overrideWithValue((to, activity) async {
              calls.add((to, activity));
            }),
          ],
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('chat-input-field')),
          'hello',
        );
        await tester.pump();

        expect(calls, [(peerId, PeerActivity.typing)]);

        await settleDriftWatchTeardown(tester);
      });

      testWidgets('clearing the field sends stopped', (tester) async {
        final calls = <(DeviceId, PeerActivity)>[];
        await pumpChat(
          tester,
          extraOverrides: [
            sendTypingSignalProvider.overrideWithValue((to, activity) async {
              calls.add((to, activity));
            }),
          ],
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('chat-input-field')),
          'hi',
        );
        await tester.pump();
        await tester.enterText(find.byKey(const Key('chat-input-field')), '');
        await tester.pump();

        expect(calls, [
          (peerId, PeerActivity.typing),
          (peerId, PeerActivity.stopped),
        ]);

        await settleDriftWatchTeardown(tester);
      });

      testWidgets('4s of no further typing auto-sends stopped', (
        tester,
      ) async {
        final calls = <(DeviceId, PeerActivity)>[];
        await pumpChat(
          tester,
          extraOverrides: [
            sendTypingSignalProvider.overrideWithValue((to, activity) async {
              calls.add((to, activity));
            }),
          ],
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('chat-input-field')),
          'hi',
        );
        await tester.pump();
        expect(calls, [(peerId, PeerActivity.typing)]);

        await tester.pump(const Duration(seconds: 4));

        expect(calls, [
          (peerId, PeerActivity.typing),
          (peerId, PeerActivity.stopped),
        ]);

        await settleDriftWatchTeardown(tester);
      });

      testWidgets('sending a message sends stopped', (tester) async {
        final calls = <(DeviceId, PeerActivity)>[];
        final spy = await _buildSpy();
        await pumpChat(
          tester,
          extraOverrides: [
            sendTypingSignalProvider.overrideWithValue((to, activity) async {
              calls.add((to, activity));
            }),
            chatServiceProvider.overrideWith((ref) async => spy),
          ],
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('chat-input-field')),
          'hello there',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('chat-send-button')));
        await tester.pumpAndSettle();

        expect(calls, [
          (peerId, PeerActivity.typing),
          (peerId, PeerActivity.stopped),
        ]);

        await settleDriftWatchTeardown(tester);
      });

      testWidgets(
          'disposing mid-typing cancels the idle timer without sending '
          'anything from dispose itself (expiry covers abandonment)',
          (tester) async {
        final calls = <(DeviceId, PeerActivity)>[];
        await pumpChat(
          tester,
          extraOverrides: [
            sendTypingSignalProvider.overrideWithValue((to, activity) async {
              calls.add((to, activity));
            }),
          ],
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('chat-input-field')),
          'hi',
        );
        await tester.pump();
        expect(calls, [(peerId, PeerActivity.typing)]);

        // Unmount before the 4s idle timer would have fired.
        await tester.pumpWidget(const SizedBox());

        // No extra send from dispose -- only the original typing call.
        expect(calls, [(peerId, PeerActivity.typing)]);
      });
    });

    group('recorder activity signal', () {
      testWidgets('starting a recording sends recording', (tester) async {
        final calls = <(DeviceId, PeerActivity)>[];
        final fakeRecorder = FakeVoiceRecorder();
        await pumpChat(
          tester,
          extraOverrides: [
            sendTypingSignalProvider.overrideWithValue((to, activity) async {
              calls.add((to, activity));
            }),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
          ],
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('chat-mic-button')));
        await tester.pump();
        await tester.pump();

        expect(calls, [(peerId, PeerActivity.recording)]);

        await tester.tap(find.byKey(const Key('chat-recording-cancel-button')));
        await tester.pump();
        await tester.pump();

        await settleDriftWatchTeardown(tester);
      });

      testWidgets(
        'a recording keeps re-sending recording on each tick, so the '
        'receiver indicator does not expire mid-recording',
        (tester) async {
          final calls = <(DeviceId, PeerActivity)>[];
          final fakeRecorder = FakeVoiceRecorder();
          await pumpChat(
            tester,
            extraOverrides: [
              sendTypingSignalProvider.overrideWithValue((to, activity) async {
                calls.add((to, activity));
              }),
              voiceRecorderProvider.overrideWithValue(fakeRecorder),
            ],
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('chat-mic-button')));
          await tester.pump(); // start -> initial recording signal
          // Advance three one-second ticks of the periodic recorder timer.
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));

          // Start + 3 ticks: recording is re-sent, not sent once. All signals
          // so far are `recording` (no stopped until the user stops).
          final recordingCount =
              calls.where((c) => c.$2 == PeerActivity.recording).length;
          expect(recordingCount, greaterThanOrEqualTo(4));
          expect(
            calls.every((c) => c.$2 == PeerActivity.recording),
            isTrue,
          );

          await tester.tap(
            find.byKey(const Key('chat-recording-cancel-button')),
          );
          await tester.pump();
          await tester.pump();
          await settleDriftWatchTeardown(tester);
        },
      );

      testWidgets('stopping to preview sends stopped', (tester) async {
        final calls = <(DeviceId, PeerActivity)>[];
        final fakeRecorder = FakeVoiceRecorder();
        await pumpChat(
          tester,
          extraOverrides: [
            sendTypingSignalProvider.overrideWithValue((to, activity) async {
              calls.add((to, activity));
            }),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
            voicePlayerProvider.overrideWithValue(FakeVoicePlayer()),
          ],
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('chat-mic-button')));
        await tester.pump();
        await tester.pump();
        await tester.tap(find.byKey(const Key('chat-recording-stop-button')));
        await tester.pump();

        expect(calls, [
          (peerId, PeerActivity.recording),
          (peerId, PeerActivity.stopped),
        ]);

        await settleDriftWatchTeardown(tester);
      });

      testWidgets('canceling a recording sends stopped', (tester) async {
        final calls = <(DeviceId, PeerActivity)>[];
        final fakeRecorder = FakeVoiceRecorder();
        await pumpChat(
          tester,
          extraOverrides: [
            sendTypingSignalProvider.overrideWithValue((to, activity) async {
              calls.add((to, activity));
            }),
            voiceRecorderProvider.overrideWithValue(fakeRecorder),
          ],
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('chat-mic-button')));
        await tester.pump();
        await tester.pump();
        await tester.tap(find.byKey(const Key('chat-recording-cancel-button')));
        await tester.pump();
        await tester.pump();

        expect(calls, [
          (peerId, PeerActivity.recording),
          (peerId, PeerActivity.stopped),
        ]);

        await settleDriftWatchTeardown(tester);
      });
    });
  });

  group('viewOnceForAttachMime (F5 Task 5: _attach view-once gating)', () {
    test('preferViewOnce: false is always false, regardless of mime', () {
      expect(
        viewOnceForAttachMime('image/jpeg', preferViewOnce: false),
        isFalse,
      );
      expect(
        viewOnceForAttachMime('application/zip', preferViewOnce: false),
        isFalse,
      );
    });

    test(
      'preferViewOnce: true is true for previewable media mimes '
      '(image/video/pdf, per viewerKindFor) and any audio/* mime',
      () {
        for (final mime in [
          'image/jpeg',
          'image/png',
          'video/mp4',
          'application/pdf',
          'audio/mp4',
          'audio/mpeg',
        ]) {
          expect(
            viewOnceForAttachMime(mime, preferViewOnce: true),
            isTrue,
            reason: '$mime should default to view-once',
          );
        }
      },
    );

    test(
      'preferViewOnce: true is still false for a plain document '
      "(e.g. a .zip) -- there's no view-once bubble surface for it",
      () {
        expect(
          viewOnceForAttachMime(
            'application/zip',
            preferViewOnce: true,
          ),
          isFalse,
        );
        expect(
          viewOnceForAttachMime(
            'application/octet-stream',
            preferViewOnce: true,
          ),
          isFalse,
        );
      },
    );
  });
}
