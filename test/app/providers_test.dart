import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_chat/app/null_transport.dart';
import 'package:bluetooth_chat/app/preferences.dart'
    show sharedPreferencesProvider;
import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/file_repository.dart';
import 'package:bluetooth_chat/data/file_storage.dart';
import 'package:bluetooth_chat/data/message_repository.dart';
import 'package:bluetooth_chat/services/chat_service.dart'
    show ChatService, PeerActivity, PeerActivityEvent;
import 'package:bluetooth_chat/services/identity_store.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_secure_storage.dart';
import '../support/in_memory_network.dart';
import '../support/test_nodes.dart' show settle;

/// A [Transport] whose [start] always throws, standing in for
/// `BleTransport.start()` failing because Bluetooth is off or the runtime
/// permission was denied (Phase 2b Task 6). Used to prove
/// [chatSystemProvider] tolerates that failure rather than surfacing an
/// `AsyncError` and leaving the app on a hard error screen.
class _FailingStartTransport implements Transport {
  final _peerEvents = StreamController<PeerEvent>.broadcast();
  final _inbound = StreamController<InboundFrame>.broadcast();

  @override
  Stream<PeerEvent> get peerEvents => _peerEvents.stream;

  @override
  Stream<InboundFrame> get inbound => _inbound.stream;

  @override
  Set<PeerId> get connectedPeers => const <PeerId>{};

  @override
  Future<void> send(PeerId peer, Uint8List frame) async {
    throw StateError(
      '_FailingStartTransport has no peers; cannot send to $peer',
    );
  }

  @override
  int mtuFor(PeerId peer) => 512;

  @override
  Future<void> start() async {
    throw StateError('simulated: Bluetooth is off / permission denied');
  }

  @override
  Future<void> stop() async {
    await _peerEvents.close();
    await _inbound.close();
  }
}

/// A [Transport] whose [start] returns a [Future] that never completes,
/// standing in for `BleTransport.start()` *hanging forever* on iOS: the
/// `bluetooth_low_energy` plugin's `start()` only resolves once a
/// CoreBluetooth delegate callback fires, and nothing fires that callback
/// when Bluetooth is off / the runtime permission is denied — so unlike
/// [_FailingStartTransport] (which throws), this never throws and never
/// completes at all. Used to prove [_ResilientTransport]'s start *timeout*
/// (not just its try/catch) is what keeps [chatSystemProvider] from
/// hanging too — see `startTimeoutProvider`.
class _HangingStartTransport implements Transport {
  final _peerEvents = StreamController<PeerEvent>.broadcast();
  final _inbound = StreamController<InboundFrame>.broadcast();

  @override
  Stream<PeerEvent> get peerEvents => _peerEvents.stream;

  @override
  Stream<InboundFrame> get inbound => _inbound.stream;

  @override
  Set<PeerId> get connectedPeers => const <PeerId>{};

  @override
  Future<void> send(PeerId peer, Uint8List frame) async {
    throw StateError(
      '_HangingStartTransport has no peers; cannot send to $peer',
    );
  }

  @override
  int mtuFor(PeerId peer) => 512;

  @override
  Future<void> start() => Completer<void>().future;

  @override
  Future<void> stop() async {
    await _peerEvents.close();
    await _inbound.close();
  }
}

/// `IdentityStore`'s private secure-storage key, duplicated here the same
/// way `test/services/identity_store_test.dart` does, to plant a corrupted
/// blob directly (there is no public API to do so).
const _identityKey = 'identity.v1';

/// Builds a [ProviderContainer] wired for tests: an isolated in-memory
/// drift database, a fresh [FakeSecureStorage] (so each container gets its
/// own generated identity), and [transport] as the mesh transport. Registers
/// the container's disposal with `addTearDown` (this also exercises
/// [chatSystemProvider]'s dispose hook, which stops the chat service and
/// router, and [appDatabaseProvider]'s, which closes the database).
///
/// [startTimeout], when given, overrides `startTimeoutProvider` — used by
/// the hanging-start test below to shrink the 8s production timeout down
/// to milliseconds so the test doesn't actually have to wait.
///
/// [activityExpiry], when given, overrides `peerActivityExpiryProvider` —
/// used by `peerActivityProvider`'s auto-expiry test to shrink the 6s
/// production default down to milliseconds, same rationale as
/// [startTimeout].
///
/// Also overrides [sharedPreferencesProvider] with a fresh mock-backed
/// [SharedPreferences] instance (`SharedPreferences.setMockInitialValues`),
/// same as `test/ui/test_harness.dart`'s `testOverrides()` -- `ChatService`
/// (via `chatSystemProvider`'s `shareActivity` wiring, F4 Task 4) now reads
/// [typingIndicatorsEnabledProvider], which reads [sharedPreferencesProvider],
/// the first time `sendActivityStatus` is actually called. Without this,
/// every test that calls `sendActivityStatus`/`sendTypingSignalProvider`
/// would hit `sharedPreferencesProvider`'s throw-by-default. This is the one
/// piece requiring an actual async instance rather than a plain value, so
/// `_buildContainer` itself is `Future`-returning; callers `await` it.
Future<ProviderContainer> _buildContainer(
  Transport transport, {
  Duration? startTimeout,
  Duration? activityExpiry,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      appDatabaseProvider.overrideWith((ref) {
        final db = AppDatabase(NativeDatabase.memory());
        ref.onDispose(db.close);
        return db;
      }),
      secureStorageProvider.overrideWithValue(FakeSecureStorage()),
      transportProvider.overrideWithValue(transport),
      fileStorageDirectoryProvider.overrideWith((ref) async {
        final dir = Directory.systemTemp.createTempSync('providers_test_files');
        ref.onDispose(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });
        return dir;
      }),
      if (startTimeout != null)
        startTimeoutProvider.overrideWithValue(startTimeout),
      if (activityExpiry != null)
        peerActivityExpiryProvider.overrideWithValue(activityExpiry),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// Reads a [StreamProvider]'s first emitted value.
///
/// Riverpod only keeps a (non-autoDispose) `StreamProvider`'s underlying
/// `Stream` subscription alive for as long as something is actively
/// listening. In the real app that's always true (some widget's
/// `ref.watch` is listening), but a bare, one-shot `container.read(x.future)`
/// with *no* listener at all races the container's own
/// no-active-listener teardown against the stream's first
/// (microtask-scheduled) event — and loses: the subscription is torn down
/// before that first event is ever delivered, so `.future` never
/// completes. This helper keeps a throwaway listener alive for the
/// container's lifetime before awaiting `.future`, matching how the real
/// app is always watched by some widget.
Future<T> _readStream<T>(
  ProviderContainer container,
  StreamProvider<T> provider,
) {
  container.listen(provider, (_, _) {});
  return container.read(provider.future);
}

/// Polls [condition] (with a short real-time sleep between checks) until it
/// returns `true` or [timeout] elapses, in which case the test fails.
///
/// Used instead of a single fixed `Future.delayed` for asserting on
/// [peerActivityExpiryProvider]'s real `Timer`-driven auto-expiry: waiting a
/// hard-coded multiple of the configured expiry duration is inherently
/// racy against system/CI scheduling jitter (too short: flaky failure; too
/// long: a slow, wasteful test) -- polling converges as soon as the
/// condition is actually true, and only fails for a genuine regression.
/// A [ChatService] whose [peerActivity] stream is driven directly by the
/// test via [emit], rather than by real inbound packets over a mesh --
/// exactly what the F4 Task 5 review's identity-invalidation regression
/// needs: two independent instances (standing in for the "before" and
/// "after" [ChatService] an identity reset's `chatSystemProvider` rebuild
/// would produce) whose activity streams the test can push into on
/// demand and independently. Every other dependency (identity/router/
/// contacts/messages/file plumbing) is a real-but-inert object this fake
/// never actually exercises -- same posture as
/// `test/ui/chat_screen_test.dart`'s `_SpyChatService`.
class _FakeActivityChatService extends ChatService {
  _FakeActivityChatService({
    required super.identity,
    required super.router,
    required super.contacts,
    required super.messages,
    required super.fileTransfer,
    required super.fileRepository,
    required super.fileStorage,
  });

  final _controller = StreamController<PeerActivityEvent>.broadcast();

  @override
  Stream<PeerActivityEvent> get peerActivity => _controller.stream;

  void emit(String peerHex, PeerActivity activity) {
    _controller.add(PeerActivityEvent(DeviceId.fromHex(peerHex), activity));
  }
}

Future<_FakeActivityChatService> _buildFakeActivityChatService() async {
  final identity = await Identity.generate(displayName: 'Fake');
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
  return _FakeActivityChatService(
    identity: identity,
    router: router,
    contacts: contacts,
    messages: messages,
    fileTransfer: fileTransfer,
    fileRepository: FileRepository(AppDatabase(NativeDatabase.memory())),
    fileStorage: FileStorage(
      Directory.systemTemp.createTempSync('providers_test_activity_fake_'),
    ),
  );
}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  setUpAll(() {
    // Every test in this file opens several independent in-memory
    // AppDatabases (one per simulated node/container) — expected and safe
    // here, so silence drift's "opened twice" heuristic warning (same
    // rationale as test/services/chat_service_test.dart).
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('two-container integration: the provider graph yields a working '
      'two-node system', () {
    test('A and B, each composed from its own ProviderContainer sharing an '
        'InMemoryNetwork, exchange ANNOUNCE then an encrypted DM end-to-end '
        'through the graph — B receives+persists it via its '
        'messageRepository, and A sees delivered', () async {
      final net = InMemoryNetwork();
      final containerA = await _buildContainer(net.node('A'));
      final containerB = await _buildContainer(net.node('B'));

      // Resolving chatSystemProvider drives the whole composition root:
      // identity load-or-create, drift-store hydration, MeshRouter.start,
      // ChatService.start — all in the required order, for both nodes.
      final systemA = await containerA.read(chatSystemProvider.future);
      final systemB = await containerB.read(chatSystemProvider.future);

      // Sanity: distinct, real identities came out of the graph.
      final aId = await systemA.identity.deviceId;
      final bId = await systemB.identity.deviceId;
      expect(aId, isNot(bId));
      expect(aId.hex, hasLength(32));

      // Link the two simulated transports *after* both routers have
      // started: MeshRouter reacts to the resulting PeerEvent by announcing
      // to the new peer, exactly like test/support/test_nodes.dart's `Node`.
      net.link('A', 'B');
      await settle();

      await systemA.chatService.sendDm(bId, 'hi from A');
      await settle(30);

      // B decrypted and durably persisted the DM, reachable through the
      // exact MessageRepository the provider graph constructed for B.
      final bConvo = await systemB.messageRepository.ensureDm(aId);
      final bRows = await systemB.messageRepository
          .watchConversation(bConvo.id)
          .first;
      expect(bRows, hasLength(1));
      expect(bRows.single.body, 'hi from A');
      expect(bRows.single.status, 'received');

      // A's outgoing copy reached 'delivered': the DELIVERED receipt
      // round-tripped back through both containers' MeshRouters/ChatServices.
      final aConvo = await systemA.messageRepository.ensureDm(bId);
      final aRows = await systemA.messageRepository
          .watchConversation(aConvo.id)
          .first;
      expect(aRows.single.status, 'delivered');
      expect(aRows.single.id, bRows.single.id);

      // The reactive UI providers reflect the same state, resolved through
      // each container independently.
      final bConversations = await _readStream(
        containerB,
        conversationsProvider,
      );
      expect(bConversations.map((c) => c.id), contains(bConvo.id));

      final bConvoMessages = await _readStream(
        containerB,
        conversationMessagesProvider(bConvo.id),
      );
      expect(bConvoMessages.single.body, 'hi from A');
    });
  });

  group('single-container: the bootstrap holder + reactive providers', () {
    test('identity loads, chatService/messageRepository are wired end-to-end, '
        'sendNearby persists locally, and conversationsProvider/'
        'conversationMessagesProvider reflect it', () async {
      final container = await _buildContainer(NullTransport());

      final system = await container.read(chatSystemProvider.future);

      // Identity really loaded (a non-null, well-formed deviceId).
      final deviceId = await system.identity.deviceId;
      expect(deviceId.hex, hasLength(32));

      // The convenience per-field providers resolve to the SAME instances
      // chatSystemProvider constructed — proving they're projections, not
      // separate constructions.
      final chatService = await container.read(chatServiceProvider.future);
      final messageRepository = await container.read(
        messageRepositoryProvider.future,
      );
      expect(identical(chatService, system.chatService), isTrue);
      expect(identical(messageRepository, system.messageRepository), isTrue);

      await system.chatService.sendNearby('hello nearby');

      // Persisted locally into the Nearby conversation.
      final nearbyRows = await system.messageRepository
          .watchConversation(MessageRepository.nearbyConversationId)
          .first;
      expect(nearbyRows, hasLength(1));
      expect(nearbyRows.single.body, 'hello nearby');
      expect(nearbyRows.single.status, 'sent');

      // The reactive UI providers pick it up too.
      final conversations = await _readStream(container, conversationsProvider);
      expect(
        conversations.map((c) => c.id),
        contains(MessageRepository.nearbyConversationId),
      );

      final nearbyMessages = await _readStream(
        container,
        conversationMessagesProvider(MessageRepository.nearbyConversationId),
      );
      expect(nearbyMessages.single.body, 'hello nearby');
    });
  });

  group('file transfer providers', () {
    test(
      'fileTransferServiceProvider/fileRepositoryProvider project the same '
      'instances chatSystemProvider constructed, and '
      'fileTransferProgressProvider reflects a completed receive end-to-end',
      () async {
        final net = InMemoryNetwork();
        final containerA = await _buildContainer(net.node('A'));
        final containerB = await _buildContainer(net.node('B'));

        final systemA = await containerA.read(chatSystemProvider.future);
        final systemB = await containerB.read(chatSystemProvider.future);

        final fileTransferB = await containerB.read(
          fileTransferServiceProvider.future,
        );
        final fileRepositoryB = await containerB.read(
          fileRepositoryProvider.future,
        );
        expect(identical(fileTransferB, systemB.fileTransfer), isTrue);
        expect(identical(fileRepositoryB, systemB.fileRepository), isTrue);

        final aId = await systemA.identity.deviceId;
        final bId = await systemB.identity.deviceId;
        net.link('A', 'B');
        await settle();

        final bytes = Uint8List.fromList(List.generate(50, (i) => i));
        final handle = await systemA.fileTransfer.sendFile(
          to: bId,
          name: 'note.txt',
          mime: 'text/plain',
          bytes: bytes,
        );
        await settle(30);

        final hexId = FileRepository.hexOf(handle.fileId);
        final progress = await _readStream(
          containerB,
          fileTransferProgressProvider(hexId),
        );
        expect(progress, isNotNull);
        expect(progress!.state, 'complete');
        expect(progress.localPath, isNotNull);
        expect(progress.direction, 'incoming');

        // A's own persisted row also reached complete.
        final aRow = await systemA.fileRepository.byId(hexId);
        expect(aRow, isNotNull);
        expect(aRow!.state, 'complete');
        // aId is unused otherwise; keep the sanity check that identities
        // differ (mirrors the DM test above).
        expect(aId, isNot(bId));
      },
    );
  });

  group('identityProvider error surface', () {
    test('a corrupted persisted identity blob surfaces as an AsyncError on '
        'identityProvider, not a silently-regenerated identity', () async {
      final storage = FakeSecureStorage();
      await storage.write(key: _identityKey, value: 'not valid json at all');

      final container = ProviderContainer(
        overrides: [secureStorageProvider.overrideWithValue(storage)],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(identityProvider.future),
        throwsA(isA<IdentityCorruptedException>()),
      );

      final asyncValue = container.read(identityProvider);
      expect(asyncValue.hasError, isTrue);
      expect(asyncValue.error, isA<IdentityCorruptedException>());
    });
  });

  group('transport start() failure tolerance (Phase 2b Task 6)', () {
    test('chatSystemProvider still resolves — and transportAvailable/'
        'bluetoothAvailableProvider reflect false — when the transport\'s '
        'start() throws (e.g. Bluetooth off / permission denied)', () async {
      final container = await _buildContainer(_FailingStartTransport());

      // Composition root itself must not surface an AsyncError.
      final system = await container.read(chatSystemProvider.future);
      expect(system.transportAvailable, isFalse);

      // The chat service/message repository still work end-to-end even
      // though the mesh has no peers (send-to-self via Nearby).
      await system.chatService.sendNearby('hi, offline');
      final nearbyRows = await system.messageRepository
          .watchConversation(MessageRepository.nearbyConversationId)
          .first;
      expect(nearbyRows, hasLength(1));

      final available = await container.read(bluetoothAvailableProvider.future);
      expect(available, isFalse);
    });

    test('bluetoothAvailableProvider reflects true when the transport starts '
        'successfully', () async {
      final container = await _buildContainer(NullTransport());

      final available = await container.read(bluetoothAvailableProvider.future);
      expect(available, isTrue);
    });

    test('chatSystemProvider still resolves — and transportAvailable/'
        'bluetoothAvailableProvider reflect false — when the transport\'s '
        'start() HANGS forever instead of throwing (the real iOS failure '
        'mode: a CoreBluetooth delegate callback that never fires because '
        'Bluetooth is off / permission denied), thanks to '
        '_ResilientTransport\'s start timeout', () async {
      final container = await _buildContainer(
        _HangingStartTransport(),
        // Shrinks the 8s production default down to 100ms so this test
        // doesn't actually wait — proves the timeout duration is
        // injectable, not just that it eventually exists.
        startTimeout: const Duration(milliseconds: 100),
      );

      // The key regression check: this must NOT hang forever. If
      // _ResilientTransport only guarded against a throw (not a hang),
      // this await would never complete and the test would time out.
      final system = await container.read(chatSystemProvider.future);
      expect(system.transportAvailable, isFalse);

      final available = await container.read(bluetoothAvailableProvider.future);
      expect(available, isFalse);
    });
  });

  group('secureStorageProvider hardening (P6 Task 2)', () {
    test('the REAL (non-overridden) secureStorageProvider constructs '
        'FlutterSecureStorage with the hardened iOS keychain accessibility '
        '— first_unlock_this_device: available after first unlock, never '
        'synced to iCloud, never restorable to another device', () {
      // Deliberately does NOT use _buildContainer (which overrides
      // secureStorageProvider with FakeSecureStorage) — this is the one
      // test in the suite that reads the provider's real production value.
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final storage = container.read(secureStorageProvider);

      expect(
        storage.iOptions.accessibility,
        KeychainAccessibility.first_unlock_this_device,
      );
      expect(storage.iOptions.synchronizable, isFalse);
    });
  });

  group('onlineContactsProvider (F4 Task 4)', () {
    test('seeds empty before any peer is linked, then reflects the hex '
        'DeviceId of a peer once router.directPeers actually binds it '
        '(re-emitting on transport.peerEvents/router.peerConnected) — and '
        'drops it again once the link is severed', () async {
      final net = InMemoryNetwork();
      final containerA = await _buildContainer(net.node('A'));
      final containerB = await _buildContainer(net.node('B'));

      final systemB = await containerB.read(chatSystemProvider.future);
      final bId = await systemB.identity.deviceId;

      // Keeps a listener alive for the container's lifetime (same
      // rationale as `_readStream`'s doc) so onlineContactsProvider's
      // subscription survives across the whole test, picking up every
      // re-emission below rather than only its first value.
      final initial = await _readStream(containerA, onlineContactsProvider);
      expect(initial, isEmpty);

      // Links the two simulated transports, letting MeshRouter's ANNOUNCE
      // round-trip actually bind B's PeerId to its DeviceId in A's
      // directPeers (mirrors the two-container DM test above).
      net.link('A', 'B');
      await settle();

      final afterLink = containerA.read(onlineContactsProvider).value;
      expect(afterLink, contains(bId.hex));

      // Severing the link fires transport.peerEvents(connected: false),
      // which MeshRouter's own peerEvents listener uses to remove the
      // binding from directPeers — proving onlineContactsProvider's
      // transport.peerEvents subscription (not just peerConnected) is
      // load-bearing for catching a disconnect.
      net.unlink('A', 'B');
      await settle();

      final afterUnlink = containerA.read(onlineContactsProvider).value;
      expect(afterUnlink, isNot(contains(bId.hex)));
    });
  });

  group('peerActivityProvider (F4 Task 4)', () {
    test(
      'emits a peer\'s activity from chatService.peerActivity filtered to '
      'that peer\'s hex DeviceId, and auto-expires a non-stopped activity '
      'to PeerActivity.stopped after the configured silence window',
      () async {
        final net = InMemoryNetwork();
        // Generous relative to settle()'s own real-time overhead (a handful
        // of pumpEventQueue rounds) so the pre-expiry assertion below isn't
        // racy -- the actual wait for expiry uses _waitUntil's polling, not
        // a fixed multiple of this, so this value need only be "comfortably
        // longer than setup work", not tightly tuned.
        final activityExpiry = const Duration(milliseconds: 500);
        final containerA = await _buildContainer(
          net.node('A'),
          activityExpiry: activityExpiry,
        );
        final containerB = await _buildContainer(
          net.node('B'),
          activityExpiry: activityExpiry,
        );

        final systemA = await containerA.read(chatSystemProvider.future);
        final systemB = await containerB.read(chatSystemProvider.future);
        final aId = await systemA.identity.deviceId;
        final bId = await systemB.identity.deviceId;

        net.link('A', 'B');
        await settle();

        final events = <PeerActivity>[];
        containerB.listen(
          peerActivityProvider(aId.hex),
          (_, next) => next.whenData(events.add),
        );
        await settle();
        // The provider's initial value -- no activity known yet.
        expect(events, [PeerActivity.stopped]);

        await systemA.chatService.sendActivityStatus(bId, PeerActivity.typing);
        await settle();

        expect(events, [PeerActivity.stopped, PeerActivity.typing]);

        // No further activity arrives from A -- the armed expiry Timer
        // should synthesize `stopped` locally, without any further packet
        // from the peer. Polls rather than a fixed delay so the test is
        // neither flaky nor slower than it needs to be.
        await _waitUntil(() => events.length > 2);

        expect(events.last, PeerActivity.stopped);
        expect(events, [
          PeerActivity.stopped,
          PeerActivity.typing,
          PeerActivity.stopped,
        ]);
      },
    );

    test('a fresh non-stopped event from the SAME peer resets the expiry '
        'window rather than expiring on the original schedule', () async {
      final net = InMemoryNetwork();
      final activityExpiry = const Duration(milliseconds: 700);
      final containerA = await _buildContainer(
        net.node('A'),
        activityExpiry: activityExpiry,
      );
      final containerB = await _buildContainer(
        net.node('B'),
        activityExpiry: activityExpiry,
      );

      final systemA = await containerA.read(chatSystemProvider.future);
      final systemB = await containerB.read(chatSystemProvider.future);
      final aId = await systemA.identity.deviceId;
      final bId = await systemB.identity.deviceId;

      net.link('A', 'B');
      await settle();

      final events = <PeerActivity>[];
      containerB.listen(
        peerActivityProvider(aId.hex),
        (_, next) => next.whenData(events.add),
      );
      await settle();
      expect(events, [PeerActivity.stopped]);

      await systemA.chatService.sendActivityStatus(bId, PeerActivity.typing);
      await settle();
      expect(events, [PeerActivity.stopped, PeerActivity.typing]);

      // Resend a DIFFERENT non-stopped kind well before the first window
      // would have expired (comfortably inside activityExpiry, but well
      // past settle()'s own overhead): this must cancel+rearm the timer,
      // not stack a second `stopped` emission from the original schedule.
      await Future<void>.delayed(activityExpiry ~/ 3);
      await systemA.chatService.sendActivityStatus(bId, PeerActivity.recording);
      await settle();
      expect(events, [
        PeerActivity.stopped,
        PeerActivity.typing,
        PeerActivity.recording,
      ]);

      // Polls (rather than a fixed delay) for the rearmed timer's eventual
      // expiry, so the test is neither flaky nor slower than necessary.
      await _waitUntil(() => events.length > 3);

      expect(events.last, PeerActivity.stopped);
      // Exactly two `stopped`s total: the initial seed value and this one
      // synthesized expiry -- the original (superseded) timer from the
      // first `typing` never fired a second, premature one.
      expect(events.where((e) => e == PeerActivity.stopped).length, 2);
      expect(events.length, 4);
    });

    test(
      'survives chatServiceProvider (identity-reset-style) invalidation: '
      'peerActivityProvider MUST use ref.watch, not ref.read, on '
      'chatServiceProvider.future -- reading '
      '`await ref.watch(chatServiceProvider.future)` (providers.dart) makes '
      'this provider itself a dependent of chatServiceProvider, so '
      'invalidating chatServiceProvider (exactly what an identity reset '
      'does by invalidating identityProvider and cascading through '
      'chatSystemProvider) tears down the old subscription/timer and '
      'rebuilds, resubscribing to the NEW ChatService instance. A future '
      'refactor to ref.read would instead leave this provider silently '
      'frozen on the old (already-superseded, torn-down) instance -- this '
      'test fails if that regresses.\n\n'
      'A full two-container mesh identity reset is impractical to drive '
      'deterministically here (there is no public API to reset '
      'chatSystemProvider mid-test other than invalidating its own '
      'dependency chain), so this overrides chatServiceProvider directly '
      'with two independent fake ChatServices whose peerActivity streams '
      'the test fully controls -- chatServiceProvider is exactly the '
      'provider peerActivityProvider watches, so invalidating it exercises '
      'precisely the same rebuild/resubscribe path an identity reset would.',
      () async {
        final fake1 = await _buildFakeActivityChatService();
        final fake2 = await _buildFakeActivityChatService();
        var resolveCount = 0;

        final container = ProviderContainer(
          overrides: [
            chatServiceProvider.overrideWith((ref) async {
              resolveCount++;
              return resolveCount == 1 ? fake1 : fake2;
            }),
          ],
        );
        addTearDown(container.dispose);

        final peerHex = 'ee' * 16;
        final events = <PeerActivity>[];
        container.listen(
          peerActivityProvider(peerHex),
          (_, next) => next.whenData(events.add),
        );
        await settle();

        // Initial resolution: subscribed to fake1, seeded at `stopped`.
        expect(resolveCount, 1);
        expect(events, [PeerActivity.stopped]);

        fake1.emit(peerHex, PeerActivity.typing);
        await settle();
        expect(events, [PeerActivity.stopped, PeerActivity.typing]);

        // Invalidate chatServiceProvider directly -- standing in for the
        // identityProvider invalidation that, in the real app, cascades
        // through chatSystemProvider to produce a brand-new ChatService.
        container.invalidate(chatServiceProvider);
        await settle();

        // chatServiceProvider itself rebuilt and resolved the SECOND fake.
        expect(resolveCount, 2);
        // peerActivityProvider rebuilt too (proving the ref.watch, not a
        // captured/ref.read instance): its generator reran from the top,
        // re-emitting the `stopped` seed value before resubscribing --
        // this could only happen if it re-awaited chatServiceProvider.future
        // and got a fresh subscription.
        expect(events, [
          PeerActivity.stopped,
          PeerActivity.typing,
          PeerActivity.stopped,
        ]);

        // Push an event through the NEW instance: only observed if
        // peerActivityProvider actually resubscribed to it.
        fake2.emit(peerHex, PeerActivity.recording);
        await settle();
        expect(events.last, PeerActivity.recording);

        // The OLD (now-superseded) instance emitting must have NO further
        // effect -- proving the old subscription was actually torn down
        // (via peerActivityProvider's `ref.onDispose`), not merely joined
        // by a second one still listening alongside it.
        fake1.emit(peerHex, PeerActivity.typing);
        await settle();
        expect(events.last, PeerActivity.recording);
        expect(events, [
          PeerActivity.stopped,
          PeerActivity.typing,
          PeerActivity.stopped,
          PeerActivity.recording,
        ]);
      },
    );
  });
}
