/// Riverpod composition root: wires identity persistence, the drift
/// database, the mesh router, and the chat service into one graph that the
/// UI (Phase 2b) reads from.
///
/// ## The async wiring order
///
/// Construction has real ordering constraints — the database must open;
/// [IdentityStore.loadOrCreate] is async; [DriftContactStore]/
/// [DriftForwardQueue] must `await init()` (hydrate their in-memory mirrors
/// from disk) *before* a [MeshRouter] is allowed to touch them; and
/// `MeshRouter.start()` / `ChatService.start()` are themselves async
/// (`start()` awaits `identity.deviceId`; `ChatService.start()` subscribes
/// to `router.delivered`). Modelling each step as its own independent
/// top-level provider would let Riverpod resolve them in any order (or
/// re-resolve one without the others on invalidation), which could hand a
/// [MeshRouter] a not-yet-hydrated [DriftContactStore]/[DriftForwardQueue],
/// or start a [ChatService] before its router has started — a genuinely
/// racy bootstrap.
///
/// Instead, [chatSystemProvider] is the single composition-root
/// `FutureProvider`: one `async` function performs every construction step
/// in the required sequence and awaits each one before starting the next,
/// then returns the fully-wired [ChatSystem] holder. Everything downstream
/// (the convenience projections below, and the reactive UI providers)
/// depends on `chatSystemProvider.future` rather than reconstructing any
/// piece itself, so there is exactly one place the ordering is encoded and
/// no way to observe a partially-wired system.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/identity/device_id.dart';
import '../core/identity/identity.dart';
import '../core/mesh/contact_store.dart';
import '../core/mesh/forward_queue.dart';
import '../core/mesh/mesh_router.dart';
import '../core/transport/transport.dart';
import '../data/app_database.dart' hide Contact;
import '../data/drift_contact_store.dart';
import '../data/drift_forward_queue.dart';
import '../data/message_repository.dart';
import '../services/chat_service.dart';
import '../services/identity_store.dart';
import '../services/permissions.dart';
import 'null_transport.dart';

/// Disables Riverpod's built-in automatic retry-with-backoff for every
/// async provider in this file.
///
/// Riverpod 3 retries a failed `FutureProvider`/`StreamProvider` by default
/// (`ProviderContainer.defaultRetry`): up to 10 attempts with exponential
/// backoff (200ms doubling to a 6.4s cap), UNLESS the thrown error is a
/// `dart:core` [Error] (in which case it never retries, treating it as a
/// programming bug). [IdentityCorruptedException] deliberately
/// `implements Exception`, not `Error` (see its doc), so without this
/// override it would silently retry `loadOrCreate` — recomputing the exact
/// same deterministic failure — for a cumulative ~30+ seconds before
/// `identityProvider` ever reached its `AsyncError` state. Every failure
/// mode in this composition root (a corrupted identity blob, a database
/// that fails to open, a router/service that fails to start) is
/// deterministic, not transient, so retrying can only delay the UI from
/// seeing the real error; there is no legitimate case here for Riverpod's
/// default retry-as-if-flaky-network behavior.
Duration? _noRetry(int retryCount, Object error) => null;

/// The on-disk (SQLite via drift) database.
///
/// The real app opens (or creates) the on-device file via
/// `AppDatabase.connect()`. Tests override this — typically with
/// `AppDatabase(NativeDatabase.memory())` — to get an isolated in-memory
/// database per test.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.connect();
  ref.onDispose(db.close);
  return db;
});

/// Platform secure storage (Keystore on Android, Keychain on iOS) backing
/// [identityStoreProvider]. Tests override this with `FakeSecureStorage`.
final secureStorageProvider = Provider<FlutterSecureStorage>((ref) {
  return const FlutterSecureStorage();
});

/// Persists/loads this device's [Identity] via [secureStorageProvider].
final identityStoreProvider = Provider<IdentityStore>((ref) {
  return IdentityStore(ref.watch(secureStorageProvider));
});

/// Loads the persisted [Identity], or generates and persists a new one on
/// first launch.
///
/// ## Error surface: `IdentityCorruptedException`
///
/// `IdentityStore.loadOrCreate` throws [IdentityCorruptedException] if a
/// persisted identity blob exists but cannot be decoded (bad JSON, a
/// missing field, invalid base64, or a seed that isn't exactly 32 bytes) —
/// see that class's doc for why it is deliberately never swallowed into
/// "no identity yet, generate a fresh one" (that would silently mint a new
/// deviceId and break trust with every existing contact). Because this is
/// a [FutureProvider], that exception does not propagate as a Dart
/// exception out of `ref.watch`/`ref.read` — it becomes this provider's
/// `AsyncError` state (`AsyncValue<Identity>.hasError == true`,
/// `.error is IdentityCorruptedException`). The UI (Phase 2b) is expected
/// to inspect that state (e.g. via `.when(error: ...)` or a
/// `switch`/pattern match on `AsyncValue`) and show a recovery screen —
/// this file only documents where the error surfaces; it does not attempt
/// any recovery itself.
final identityProvider = FutureProvider<Identity>((ref) {
  return ref
      .watch(identityStoreProvider)
      .loadOrCreate(defaultDisplayName: () => 'New Device');
}, retry: _noRetry);

/// Whether this device has completed onboarding (display-name confirmation
/// + the BLE permission walkthrough) — see [IdentityStore.isOnboarded] for
/// why this can't be inferred from the identity itself.
///
/// The UI (Phase 2b's `RootGate`) watches this alongside [identityProvider]
/// to decide between the onboarding flow and the home screen. Onboarding
/// completion calls `ref.invalidate(onboardedProvider)` after
/// `IdentityStore.setOnboarded()` to make that transition happen; the
/// identity-recovery flow does the same after `IdentityStore.reset()` so a
/// freshly-regenerated identity is correctly treated as not-yet-onboarded.
final onboardedProvider = FutureProvider<bool>(
  (ref) => ref.watch(identityStoreProvider).isOnboarded(),
  retry: _noRetry,
);

/// The injectable BLE runtime-permissions backend (see
/// `lib/services/permissions.dart`).
///
/// The real app uses [PermissionHandlerBlePermissions] (backed by the
/// `permission_handler` plugin). Widget tests override this with
/// `FakeBlePermissions` so the onboarding permission step never touches the
/// real plugin, which isn't available under `flutter test`'s host platform.
final blePermissionsProvider = Provider<BlePermissions>((ref) {
  return PermissionHandlerBlePermissions();
});

/// The mesh transport.
///
/// THERE IS NO BLE TRANSPORT YET. [NullTransport] is a placeholder — no
/// peers ever, every send throws — that lets the rest of the graph
/// (identity, persistence, router, chat service) start up and be exercised
/// end-to-end without hardware. It will be replaced by `BleTransport` in
/// Phase 2b; nothing else in this file depends on anything beyond the
/// [Transport] interface, so that swap is local to this one provider.
/// Tests override this with a transport they can drive directly (e.g. an
/// `InMemoryNetwork` node).
final transportProvider = Provider<Transport>((ref) => NullTransport());

/// Holds every object [chatSystemProvider] constructs, once fully wired and
/// started. UI code (Phase 2b) reads from this (directly, or via the
/// per-field convenience providers below) rather than reaching into
/// individual construction steps.
class ChatSystem {
  final Identity identity;
  final MeshRouter router;
  final ContactStore contactStore;
  final ForwardQueue forwardQueue;
  final MessageRepository messageRepository;
  final ChatService chatService;

  const ChatSystem({
    required this.identity,
    required this.router,
    required this.contactStore,
    required this.forwardQueue,
    required this.messageRepository,
    required this.chatService,
  });
}

/// The composition root. Performs every async construction/hydration/start
/// step in the required order (see the library-level doc above) and
/// returns the fully-wired [ChatSystem]:
///
/// 1. await [identityProvider] (load-or-create the device identity).
/// 2. construct [DriftContactStore]/[DriftForwardQueue] over
///    [appDatabaseProvider] and `await` their `init()` (hydrate from disk)
///    — required before a [MeshRouter] is allowed to use them.
/// 3. construct [MeshRouter] from the identity, [transportProvider], and
///    the now-hydrated stores, and `await router.start()`.
/// 4. construct [MessageRepository] over the same database.
/// 5. construct [ChatService] and `await chatService.start()` (subscribes
///    to `router.delivered`).
///
/// On dispose, best-effort stops the chat service and router (fire-and-
/// forget: `Ref.onDispose` callbacks are synchronous, so the `Future`s
/// returned by `stop()` are not awaited here — this matches the
/// composition root's job of teardown-on-best-effort, e.g. on hot restart
/// or a test's `container.dispose()`, not a durability guarantee).
final chatSystemProvider = FutureProvider<ChatSystem>((ref) async {
  final identity = await ref.watch(identityProvider.future);
  final db = ref.watch(appDatabaseProvider);

  final contactStore = DriftContactStore(db);
  final forwardQueue = DriftForwardQueue(db);
  await contactStore.init();
  await forwardQueue.init();

  final transport = ref.watch(transportProvider);
  final router = MeshRouter(
    identity: identity,
    transport: transport,
    contacts: contactStore,
    forwardQueue: forwardQueue,
  );
  await router.start();

  final messageRepository = MessageRepository(db);
  final chatService = ChatService(
    identity: identity,
    router: router,
    contacts: contactStore,
    messages: messageRepository,
  );
  await chatService.start();

  ref.onDispose(() {
    unawaited(chatService.stop());
    unawaited(router.stop());
  });

  return ChatSystem(
    identity: identity,
    router: router,
    contactStore: contactStore,
    forwardQueue: forwardQueue,
    messageRepository: messageRepository,
    chatService: chatService,
  );
}, retry: _noRetry);

/// Convenience projection of [chatSystemProvider] for UI code that only
/// needs the router.
final meshRouterProvider = FutureProvider<MeshRouter>(
  (ref) async => (await ref.watch(chatSystemProvider.future)).router,
  retry: _noRetry,
);

/// Convenience projection of [chatSystemProvider] for UI code that only
/// needs the contact store.
final contactStoreProvider = FutureProvider<ContactStore>(
  (ref) async => (await ref.watch(chatSystemProvider.future)).contactStore,
  retry: _noRetry,
);

/// Reactive per-contact verification state (spec §5 QR verify/key-change),
/// for the Contact Detail screen (Phase 2b Task 5).
///
/// [ContactStore] itself has no notion of "verified"/"key changed" -- those
/// columns are additive, read through [DriftContactStore.watchVerification]
/// (not part of the [ContactStore] interface, since that interface must
/// stay synchronous for `MeshRouter`). If [chatSystemProvider] somehow ends
/// up wired with a non-[DriftContactStore] contact store (never true in the
/// real app; only a hard-coded [InMemoryContactStore] elsewhere would do
/// that), this yields `null` rather than throwing, so a test/host that
/// swaps the contact store entirely just sees "no verification data" instead
/// of a crash.
final contactVerificationProvider =
    StreamProvider.family<ContactVerification?, DeviceId>((ref, id) async* {
  final system = await ref.watch(chatSystemProvider.future);
  final store = system.contactStore;
  if (store is! DriftContactStore) {
    yield null;
    return;
  }
  yield* store.watchVerification(id);
}, retry: _noRetry);

/// Convenience projection of [chatSystemProvider] for UI code that only
/// needs the forward queue.
final forwardQueueProvider = FutureProvider<ForwardQueue>(
  (ref) async => (await ref.watch(chatSystemProvider.future)).forwardQueue,
  retry: _noRetry,
);

/// Convenience projection of [chatSystemProvider] for UI code that only
/// needs the message repository.
final messageRepositoryProvider = FutureProvider<MessageRepository>(
  (ref) async => (await ref.watch(chatSystemProvider.future)).messageRepository,
  retry: _noRetry,
);

/// Convenience projection of [chatSystemProvider] for UI code that only
/// needs the chat service.
final chatServiceProvider = FutureProvider<ChatService>(
  (ref) async => (await ref.watch(chatSystemProvider.future)).chatService,
  retry: _noRetry,
);

/// Reactive stream of every conversation, most-recently-active first (see
/// `MessageRepository.watchConversations`). Waits for [chatSystemProvider]
/// to finish composing before subscribing.
///
/// Note (test-writers): like any non-`autoDispose` `StreamProvider`, Riverpod
/// only keeps its underlying subscription alive while something is actively
/// listening — always true for a widget's `ref.watch` in the real app, but a
/// bare one-shot `container.read(provider.future)` with no listener at all
/// can race the container's own idle teardown and never resolve. Tests
/// should keep a listener alive first (e.g. `container.listen(provider, (_,
/// _) {})`) before awaiting `.future` — see `test/app/providers_test.dart`'s
/// `_readStream` helper.
final conversationsProvider = StreamProvider<List<Conversation>>((ref) async* {
  final system = await ref.watch(chatSystemProvider.future);
  yield* system.messageRepository.watchConversations();
}, retry: _noRetry);

/// Reactive stream of every message in one conversation, oldest first (see
/// `MessageRepository.watchConversation`). Waits for [chatSystemProvider]
/// to finish composing before subscribing.
final conversationMessagesProvider =
    StreamProvider.family<List<Message>, String>((ref, conversationId) async* {
      final system = await ref.watch(chatSystemProvider.future);
      yield* system.messageRepository.watchConversation(conversationId);
    }, retry: _noRetry);

/// This device's [DeviceId], derived once from [identityProvider].
///
/// UI code (Phase 2b) frequently needs to compare a persisted `Message`'s
/// `senderId` (hex) against "is this mine" (e.g. to align a chat bubble
/// right vs. left, or to only show a delivery tick on outgoing messages).
/// `Identity.deviceId` re-derives its SHA-256 hash on every access (it's a
/// plain getter, not cached) -- watching it directly from a widget's
/// `build` would recompute that hash, and re-resolve a fresh `Future`, on
/// every rebuild. `FutureProvider` caches its resolved value instead, so
/// this resolves the hash exactly once per identity and every watcher
/// after that reads the same cached [DeviceId].
final myDeviceIdProvider = FutureProvider<DeviceId>(
  (ref) async => (await ref.watch(identityProvider.future)).deviceId,
  retry: _noRetry,
);

/// A snapshot of the Nearby tab's data: every contact this device has ever
/// learned of ([ContactStore.all]), plus which of those contacts currently
/// sit on the other end of a live direct mesh link (the hex [DeviceId]s in
/// [MeshRouter.directPeers]'s values).
class NearbyState {
  final List<Contact> contacts;
  final Set<String> reachableContactIds;

  const NearbyState({
    required this.contacts,
    required this.reachableContactIds,
  });
}

/// Reactive view of the Nearby tab's data (see [NearbyState]) -- additive:
/// neither the Phase 1/2 graph nor `lib/core` exposes a reactive "peer set
/// changed" stream to watch directly. `MeshRouter.directPeers` is a plain
/// synchronous getter and `ContactStore.all` is a plain synchronous list;
/// neither notifies on change. The one reactive signal the graph does
/// expose for "the physical link set changed" is `Transport.peerEvents` (a
/// peer connected or disconnected), so this provider re-samples both
/// `directPeers` and `contactStore.all` once immediately and again every
/// time `peerEvents` fires -- without adding any new reactive primitive to
/// `lib/core` itself.
///
/// This does not catch every possible moment `directPeers` changes (e.g. an
/// ANNOUNCE round-trip completing well after its `peerEvents` connect, with
/// no further transport event to trigger a re-sample), so the Nearby tab's
/// "reachable" indicator is best-effort/eventually-consistent, not a hard
/// real-time guarantee -- acceptable for a presence indicator.
final nearbyStateProvider = StreamProvider<NearbyState>((ref) async* {
  final system = await ref.watch(chatSystemProvider.future);
  final transport = ref.watch(transportProvider);

  NearbyState snapshot() => NearbyState(
    contacts: system.contactStore.all,
    reachableContactIds: system.router.directPeers.values
        .map((d) => d.hex)
        .toSet(),
  );

  yield snapshot();
  yield* transport.peerEvents.map((_) => snapshot());
}, retry: _noRetry);
