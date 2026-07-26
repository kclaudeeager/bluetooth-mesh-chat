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
import 'dart:developer' as developer;
import 'dart:io' show Directory, Platform;
import 'dart:typed_data';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart'
    show BluetoothLowEnergyState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../core/file/file_transfer_service.dart';
import '../core/file/http_file_transfer.dart';
import '../core/identity/device_id.dart';
import '../core/identity/identity.dart';
import '../core/mesh/contact_store.dart';
import '../core/mesh/forward_queue.dart';
import '../core/mesh/mesh_router.dart';
import '../core/transport/transport.dart';
import '../data/app_database.dart' hide Contact;
import '../data/drift_contact_store.dart';
import '../data/drift_forward_queue.dart';
import '../data/file_repository.dart';
import '../data/file_storage.dart';
import '../data/message_repository.dart';
import '../data/view_once_janitor.dart';
import '../services/chat_service.dart';
import '../services/identity_store.dart';
import '../services/media_saver.dart';
import '../services/permissions.dart';
import '../services/voice_player.dart';
import '../services/voice_recorder.dart';
import '../transport/ble/ble_log.dart';
import '../transport/ble/ble_transport.dart';
import '../web_share/network_address.dart';
import '../web_share/web_share_service.dart';
import 'null_transport.dart';
import 'preferences.dart';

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

/// The base directory received files are saved under (via [FileStorage]),
/// resolved through `path_provider`'s app-documents directory.
///
/// This is the ONLY place `path_provider` is called anywhere in the
/// composition root -- deliberately factored into its own overridable
/// provider (rather than calling `getApplicationDocumentsDirectory()`
/// inline inside [chatSystemProvider]) so tests can swap in a temp
/// directory (`Directory.systemTemp.createTempSync(...)`) instead, the same
/// way [appDatabaseProvider] is overridden with an in-memory database. See
/// `test/ui/test_harness.dart`'s `testOverrides()` -- every widget test
/// overrides this, or it would hit the real plugin, which isn't available
/// under `flutter test`'s host platform.
final fileStorageDirectoryProvider = FutureProvider<Directory>(
  (ref) async => getApplicationDocumentsDirectory(),
  retry: _noRetry,
);

/// Platform secure storage (Keystore on Android, Keychain on iOS) backing
/// [identityStoreProvider]. Tests override this with `FakeSecureStorage`.
///
/// ## Hardened platform options (P6 Task 2)
///
/// The identity blob ([IdentityStore]'s persisted Ed25519/X25519 seeds) is
/// this app's trust anchor, so it gets stricter-than-default platform
/// options here, applied once at construction (rather than per-call in
/// [IdentityStore]) so every read/write/delete automatically inherits them:
///
/// - iOS: `IOSOptions(accessibility:
///   KeychainAccessibility.first_unlock_this_device)` — the keychain item is
///   readable only after the device has been unlocked at least once since
///   boot (vs. the plugin default `KeychainAccessibility.unlocked`, which
///   requires the device to be *currently* unlocked), is never synced to
///   iCloud (`synchronizable` stays at its default `false`), and — critically
///   — the `_this_device` suffix means it is never restorable to a different
///   device from an encrypted backup, unlike the plugin default.
/// - Android: left at `AndroidOptions()`'s own defaults. The plan called for
///   `AndroidOptions(encryptedSharedPreferences: true)`, but in the pinned
///   plugin version (`flutter_secure_storage: ^10.3.1`, see
///   `~/.pub-cache/hosted/pub.dev/flutter_secure_storage-10.3.1/lib/options/
///   android_options.dart`) that parameter is `@Deprecated` and *ignored* —
///   the Jetpack "EncryptedSharedPreferences" library it used to select is
///   itself deprecated by Google, and the plugin auto-migrates every
///   existing entry to its own cipher on first access regardless of this
///   flag. That default cipher is already Keystore-backed
///   `RSA_ECB_OAEPwithSHA_256andMGF1Padding` (key wrap) +
///   `AES_GCM_NoPadding` (data) — strictly stronger than the old
///   EncryptedSharedPreferences path — so passing the deprecated flag would
///   both do nothing at runtime and break `flutter analyze`'s clean baseline
///   for no benefit. `AndroidOptions()` is written out explicitly below (not
///   just omitted) to document that this default *is* the deliberate,
///   already-hardened choice for this plugin version.
///
/// [FakeSecureStorage] (used by every test override) ignores every
/// `iOptions`/`aOptions` argument entirely (see that class's doc), so none
/// of this affects test behavior.
final secureStorageProvider = Provider<FlutterSecureStorage>((ref) {
  return const FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    aOptions: AndroidOptions(),
  );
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
/// Platform-gated (Phase 2b Task 6): [BleTransport] on Android and iOS —
/// the only platforms `bluetooth_low_energy` actually supports a dual
/// central+peripheral GATT role on — and [NullTransport] everywhere else
/// (macOS/Windows/Linux/web), so a desktop/web build still composes (no
/// peers ever, but nothing crashes).
///
/// This also covers `flutter test`: the test runner executes on the host
/// (macOS/Linux/Windows), so `Platform.isAndroid`/`Platform.isIOS` are both
/// false there and this resolves to [NullTransport] by default — exactly
/// what every existing widget/unit test expects. Tests that want a
/// transport they can drive directly (e.g. an `InMemoryNetwork` node)
/// override this provider explicitly, same as before.
final transportProvider = Provider<Transport>((ref) {
  if (Platform.isAndroid || Platform.isIOS) {
    return BleTransport();
  }
  return NullTransport();
});

/// Live BLE radio state (permission + power), for the Home screen's
/// Bluetooth status banner.
///
/// This is deliberately a thin passthrough of [BleTransport.state]/
/// [BleTransport.stateChanged] -- it reflects the *radio's* live state
/// (updates immediately if the user flips Bluetooth off/on, or grants/denies
/// the permission, while the app is running), which is a different signal
/// from [bluetoothAvailableProvider] (a one-shot snapshot of whether
/// `BleTransport.start()` came up at composition time, taken once and never
/// updated afterwards). The status banner wants the former: an always-live
/// indication, not a boot-time snapshot.
///
/// Yields `null` when [transportProvider] isn't a [BleTransport] at all
/// (desktop/web, and the `flutter test` host platform where
/// [transportProvider] always resolves to [NullTransport]) -- there is no
/// radio to report on, and the UI treats `null` the same as "unavailable".
final bleRadioStateProvider = StreamProvider<BluetoothLowEnergyState?>((
  ref,
) async* {
  final transport = ref.watch(transportProvider);
  if (transport is! BleTransport) {
    yield null;
    return;
  }
  yield transport.state;
  yield* transport.stateChanged;
}, retry: _noRetry);

/// The [BleLogSink] backing the on-screen "Bluetooth diagnostics" screen
/// (`lib/ui/diagnostics/ble_diagnostics_screen.dart`).
///
/// Defaults to the process-wide [BleLogSink.instance] -- the same sink
/// [BleTransport]'s `_log` helper writes every diagnostic line to -- so the
/// real app's diagnostics screen shows the real transport's trace. Widget
/// tests override this with a fresh, pre-seeded `BleLogSink()` instance so
/// they never depend on (or leak state into/out of) the process-wide
/// singleton.
final bleLogSinkProvider = Provider<BleLogSink>((ref) => BleLogSink.instance);

/// The injectable voice-recording engine (see `lib/services/voice_recorder
/// .dart`) backing the mic recording UI in `_ChatInputRow`
/// (chat_screen.dart).
///
/// The real app uses [RecordVoiceRecorder] (backed by the `record` plugin).
/// Widget tests override this with a fake so recording UI tests never touch
/// the real plugin, which isn't available under `flutter test`'s host
/// platform.
final voiceRecorderProvider = Provider<VoiceRecorder>((ref) {
  return RecordVoiceRecorder();
});

/// The injectable voice-playback engine (see `lib/services/voice_player
/// .dart`) backing `VoiceMessageBubble`. A single shared instance -- only
/// one voice note plays at a time (see [VoicePlayer.currentPath]'s doc).
///
/// The real app uses [JustAudioVoicePlayer] (backed by the `just_audio`
/// plugin). Widget tests override this with a fake so playback UI tests
/// never touch the real plugin, which isn't available under `flutter
/// test`'s host platform.
final voicePlayerProvider = Provider<VoicePlayer>((ref) {
  final player = JustAudioVoicePlayer();
  ref.onDispose(() => unawaited(player.dispose()));
  return player;
});

/// Saves media files to the OS photo library (see [MediaSaver]). Widget
/// tests override this with `FakeMediaSaver`.
final mediaSaverProvider = Provider<MediaSaver>((ref) => GalMediaSaver());

/// The injectable LAN/hotspot IPv4 address detector (see `lib/web_share/
/// network_address.dart`) backing the "Share to anyone" (Wi-Fi + QR) flow.
///
/// The real app uses [NetworkInfoPlusAddressProvider] (backed by the
/// `network_info_plus` plugin). Widget/unit tests override this with
/// `FakeNetworkAddressProvider` so those tests never touch the real plugin,
/// which isn't available under `flutter test`'s host platform.
final networkAddressProvider = Provider<NetworkAddressProvider>((ref) {
  return NetworkInfoPlusAddressProvider();
});

/// The [WebShareService] backing the "Share to anyone" (Wi-Fi + QR) flow: a
/// temporary, token-scoped HTTP file server (see `lib/web_share/
/// web_share_service.dart`) that lets an app-less device on the same
/// network download shared files via a browser.
///
/// A single shared instance -- only one share session runs at a time (there
/// is at most one session per [WebShareService], per that class's doc). On
/// dispose (e.g. a test's `container.dispose()`, or this provider being
/// invalidated), the running server -- if any -- is stopped so its socket
/// isn't leaked past the provider's lifetime.
final webShareServiceProvider = Provider<WebShareService>((ref) {
  final service = WebShareService();
  ref.onDispose(() => unawaited(service.stop()));
  return service;
});

/// Reactive view of [bleLogSinkProvider]'s current log lines: yields the
/// sink's current snapshot immediately, then re-yields the full snapshot
/// every time a line is appended or the buffer is cleared (see
/// [BleLogSink.changes]). The diagnostics screen watches this to render a
/// live-updating list without polling.
final bleLogProvider = StreamProvider<List<String>>((ref) async* {
  final sink = ref.watch(bleLogSinkProvider);
  yield sink.lines;
  yield* sink.changes;
}, retry: _noRetry);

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
  final FileRepository fileRepository;
  final FileStorage fileStorage;
  final FileTransferService fileTransfer;
  final HttpFileTransfer? httpFileTransfer;

  /// Whether the underlying transport's `start()` actually came up (Phase
  /// 2b Task 6). `true` for [NullTransport] (a no-op `start()` that never
  /// fails) and for a [BleTransport] whose radio init succeeded; `false`
  /// when [BleTransport.start] threw (Bluetooth off, permission denied,
  /// unsupported hardware) OR timed out without ever completing (the iOS
  /// hang described in [startTimeoutProvider]'s doc), and
  /// [_ResilientTransport] swallowed it so the rest of the graph could
  /// still compose. See [bluetoothAvailableProvider] for the reactive
  /// projection UI code can watch to show a "Bluetooth unavailable"
  /// indication instead of a hard error screen (or an endless loading
  /// screen).
  final bool transportAvailable;

  const ChatSystem({
    required this.identity,
    required this.router,
    required this.contactStore,
    required this.forwardQueue,
    required this.messageRepository,
    required this.chatService,
    required this.fileRepository,
    required this.fileStorage,
    required this.fileTransfer,
    this.httpFileTransfer,
    required this.transportAvailable,
  });
}

/// How long [_ResilientTransport.start] waits for the wrapped transport's
/// own `start()` before treating it as failed.
///
/// `BleTransport.start()` on iOS resolves only when a CoreBluetooth
/// delegate callback fires — the `bluetooth_low_energy` plugin imposes no
/// timeout of its own. When Bluetooth is off or the runtime permission is
/// denied, that callback can simply never fire, so `start()` doesn't
/// throw — it *hangs forever*. Left unbounded, that hang would propagate
/// straight through `router.start()` into [chatSystemProvider], which
/// would then never resolve, leaving the app stuck on its loading screen
/// forever — exactly the failure mode [_ResilientTransport] exists to
/// prevent (see its doc). 8 seconds is generous for a real radio to come
/// up while still being far short of "forever".
///
/// Exposed as its own [Provider] (rather than a constant baked into
/// [_ResilientTransport]) purely so tests can override it to a few
/// milliseconds and exercise the timeout path without actually waiting 8
/// seconds; see test/app/providers_test.dart's `_HangingStartTransport`
/// test.
final startTimeoutProvider = Provider<Duration>((ref) {
  return const Duration(seconds: 8);
});

/// Wraps a [Transport] so neither a thrown failure nor a hang in [start]
/// ever propagates out of [MeshRouter.start] and aborts
/// [chatSystemProvider]'s composition.
///
/// `BleTransport.start()` calls straight into the `bluetooth_low_energy`
/// plugin's `startAdvertising`/`startDiscovery`, which can throw if
/// Bluetooth is off, the runtime permission was denied, or the hardware
/// doesn't support peripheral mode (see that class's doc, "What is and
/// isn't verified") — but on iOS it can also simply *hang forever* instead
/// of throwing, because the plugin's `start()` only completes when a
/// CoreBluetooth delegate callback fires, and nothing fires that callback
/// when Bluetooth is off / the permission is denied (see
/// [startTimeoutProvider]'s doc). `lib/core`'s `MeshRouter.start()` is
/// `await transport.start()` unguarded, and per this phase's plan must not
/// be modified — so the guard lives here, at the composition-root
/// boundary, instead: wrap the transport itself so its own `start()`
/// never throws AND never takes longer than [startTimeout], and remember
/// whether it actually came up ([isAvailable]) so the UI can surface a
/// non-fatal indication rather than the app failing to boot (or hanging on
/// it forever).
///
/// The mesh simply won't discover or connect to anything until the
/// underlying issue is resolved and the app is relaunched (there is no
/// retry loop here — keeping this simple is deliberate for this phase; see
/// plan Task 6).
class _ResilientTransport implements Transport {
  _ResilientTransport(
    this._inner, {
    this.startTimeout = const Duration(seconds: 8),
  });

  final Transport _inner;

  /// How long [start] waits for [_inner]'s own `start()` before treating it
  /// as failed. See [startTimeoutProvider]'s doc for why this must be
  /// injectable rather than a hard-coded constant.
  final Duration startTimeout;

  bool _available = false;

  /// Whether [_inner]'s [start] completed (without throwing or timing out).
  /// `false` until [start] has actually been called.
  bool get isAvailable => _available;

  @override
  Stream<PeerEvent> get peerEvents => _inner.peerEvents;

  @override
  Stream<InboundFrame> get inbound => _inner.inbound;

  @override
  Set<PeerId> get connectedPeers => _inner.connectedPeers;

  @override
  Future<void> send(PeerId peer, Uint8List frame) => _inner.send(peer, frame);

  @override
  int mtuFor(PeerId peer) => _inner.mtuFor(peer);

  @override
  Future<void> start() async {
    try {
      // .timeout's onTimeout throws instead of completing so a hang is
      // funneled into the exact same catch/log/isAvailable=false path as a
      // thrown failure below — one failure path for both cases.
      await _inner.start().timeout(
        startTimeout,
        onTimeout: () {
          throw TimeoutException(
            'Transport.start() did not complete within $startTimeout',
          );
        },
      );
      _available = true;
    } catch (e, st) {
      _available = false;
      developer.log(
        'Transport failed to start (Bluetooth off / permission denied?): $e',
        name: 'ChatSystem',
        error: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> stop() => _inner.stop();
}

/// The composition root. Performs every async construction/hydration/start
/// step in the required order (see the library-level doc above) and
/// returns the fully-wired [ChatSystem]:
///
/// 1. await [identityProvider] (load-or-create the device identity).
/// 2. construct [DriftContactStore]/[DriftForwardQueue] over
///    [appDatabaseProvider] and `await` their `init()` (hydrate from disk)
///    — required before a [MeshRouter] is allowed to use them.
/// 3. construct [MeshRouter] from the identity, [transportProvider] wrapped
///    in [_ResilientTransport] (so a transport `start()` failure — see that
///    class's doc — can't abort composition), and the now-hydrated stores,
///    and `await router.start()`.
/// 4. construct [MessageRepository] over the same database.
/// 5. construct [FileRepository] over the same database, resolve
///    [fileStorageDirectoryProvider] and build a [FileStorage] over it, then
///    construct [FileTransferService] and `await fileTransfer.start()`
///    (also subscribes to `router.delivered`/`router.peerConnected` — both
///    broadcast streams, so this coexists with [ChatService]'s own
///    subscription without stepping on it). Every [FileTransferService]
///    progress/state update is persisted via [FileRepository.upsert];
///    `onFileReceived` additionally writes the file's bytes to disk via
///    [FileStorage.save], records the resulting path with
///    [FileRepository.setLocalPath], then (T5) appends a `kind:'file'`
///    incoming chat message via [MessageRepository.appendIncoming] so the
///    file appears in the sender's DM. [FileTransferService] is constructed
///    (and started) BEFORE [ChatService] because [ChatService] now takes it
///    as a constructor dependency (`sendFileDm`).
/// 6. construct [ChatService] (injecting the [FileTransferService],
///    [FileRepository], and [FileStorage] from step 5 -- the latter two so
///    `sendFileDm` can persist the sender's own outgoing media, see that
///    method's doc) and `await chatService.start()` (subscribes to
///    `router.delivered`).
///
/// On dispose, best-effort stops the chat service, file-transfer service,
/// and router (fire-and-forget: `Ref.onDispose` callbacks are synchronous,
/// so the `Future`s returned by `stop()` are not awaited here — this
/// matches the composition root's job of teardown-on-best-effort, e.g. on
/// hot restart or a test's `container.dispose()`, not a durability
/// guarantee).
final chatSystemProvider = FutureProvider<ChatSystem>((ref) async {
  final identity = await ref.watch(identityProvider.future);
  final db = ref.watch(appDatabaseProvider);

  final contactStore = DriftContactStore(db);
  final forwardQueue = DriftForwardQueue(db);
  await contactStore.init();
  await forwardQueue.init();

  // Wrapped so BleTransport.start() throwing OR hanging (Bluetooth off,
  // permission denied) can't propagate out of router.start() and fail (or
  // stall) this whole FutureProvider — see _ResilientTransport's doc.
  final transport = _ResilientTransport(
    ref.watch(transportProvider),
    startTimeout: ref.watch(startTimeoutProvider),
  );
  final router = MeshRouter(
    identity: identity,
    transport: transport,
    contacts: contactStore,
    forwardQueue: forwardQueue,
  );
  await router.start();

  final messageRepository = MessageRepository(db);

  final fileRepository = FileRepository(db);
  final fileStorageDir = await ref.watch(fileStorageDirectoryProvider.future);
  final fileStorage = FileStorage(fileStorageDir);

  // F5-T4: crash-recovery sweep for view-once files -- catches any cleanup
  // a previous run's crash interrupted (a viewed-but-not-yet-deleted file,
  // or a completed transfer whose localPath/viewedAt were never recorded).
  // Fire-and-forget: must not delay the rest of composition on disk I/O,
  // and a clean system does no work anyway. See ViewOnceJanitor's doc.
  unawaited(ViewOnceJanitor(fileRepository, fileStorage).sweep());

  final fileTransfer = FileTransferService(
    identity: identity,
    router: router,
    contacts: contactStore,
    onFileReceived: (rf) {
      // Sync callback (see FileTransferService.onFileReceived) — kick off
      // the async disk write + localPath persistence without blocking it.
      // The `events` stream (subscribed just below) has already persisted
      // this transfer's row as `complete`; this only adds the path, then
      // (T5) creates the incoming `kind:'file'` chat message so the file
      // shows up in the DM with its sender. `TransferProgress` carries no
      // sender id, so the conversation can only be resolved here, at
      // completion, once `rf.from` is known — incoming LIVE progress (a
      // card that updates mid-transfer on the receiving side) is therefore
      // deferred; see `.superpowers/sdd/task-p3-t5-report.md`.
      unawaited(() async {
        try {
          final path = await fileStorage.save(rf);
          final hexId = FileRepository.hexOf(rf.fileId);
          await fileRepository.setLocalPath(hexId, path);
          final convo = await messageRepository.ensureDm(rf.from);
          await messageRepository.appendIncoming(
            messageId: hexId,
            conversationId: convo.id,
            senderId: rf.from.hex,
            kind: 'file',
            body: rf.name,
            fileId: hexId,
            createdAt: DateTime.now().millisecondsSinceEpoch,
          );
        } catch (e, st) {
          // Disk/DB failure here (e.g. SQLITE_BUSY) must not become an
          // uncaught async error — log it, mirroring ChatService/
          // FileTransferService's _onDelivered handlers, so a failed persist
          // is a recoverable, visible event rather than a silent drop.
          developer.log(
            'onFileReceived: failed to persist received file: $e',
            name: 'providers',
            error: e,
            stackTrace: st,
          );
        }
      }());
    },
  );
  // F7a: let the router exempt an active transfer's file packets from the
  // per-peer inbound rate limit (a burst of chunks + a concurrent DM would
  // otherwise drop a chunk and stall the transfer). Gated on an ACTIVE
  // transfer so the exemption can't be abused by a stranger.
  router.hasActiveFileTransfer = fileTransfer.hasActiveTransferWith;

  // Persist every progress/state update. Capture the subscription so it can
  // be cancelled on dispose — matching ChatService's own subscription
  // management (chat_service.dart) rather than leaving a listener dangling on
  // the broadcast controller.
  final fileEventsSub = fileTransfer.events.listen(
    (p) => unawaited(fileRepository.upsert(p)),
  );
  await fileTransfer.start();

  final chatService = ChatService(
    identity: identity,
    router: router,
    contacts: contactStore,
    messages: messageRepository,
    fileTransfer: fileTransfer,
    fileRepository: fileRepository,
    fileStorage: fileStorage,
    shareActivity: () => ref.read(typingIndicatorsEnabledProvider),
    sendMediaOverWifi: () => ref.read(sendMediaOverWifiProvider),
  );
  await chatService.start();

  // F6: Wi-Fi HTTP file transfer coordinator. Constructed AFTER
  // FileTransferService (needs sealFile/ingestSealedBlob) and AFTER
  // ChatService (needs router.delivered subscription). Started immediately.
  final httpFileTransfer = HttpFileTransfer(
    router: router,
    fileTransfer: fileTransfer,
    webShare: ref.read(webShareServiceProvider),
    networkAddress: ref.read(networkAddressProvider),
    contacts: contactStore,
  );
  chatService.setHttpFileTransfer(httpFileTransfer);
  await httpFileTransfer.start();

  ref.onDispose(() {
    unawaited(httpFileTransfer.stop());
    unawaited(fileEventsSub.cancel());
    unawaited(chatService.stop());
    unawaited(fileTransfer.stop());
    unawaited(router.stop());
  });

  return ChatSystem(
    identity: identity,
    router: router,
    contactStore: contactStore,
    forwardQueue: forwardQueue,
    messageRepository: messageRepository,
    chatService: chatService,
    fileRepository: fileRepository,
    fileStorage: fileStorage,
    fileTransfer: fileTransfer,
    httpFileTransfer: httpFileTransfer,
    transportAvailable: transport.isAvailable,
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

/// Convenience projection of [chatSystemProvider] for UI code that only
/// needs the file-transfer service (e.g. to call `sendFile`/`cancelTransfer`
/// or watch its `events`).
final fileTransferServiceProvider = FutureProvider<FileTransferService>(
  (ref) async => (await ref.watch(chatSystemProvider.future)).fileTransfer,
  retry: _noRetry,
);

/// Convenience projection of [chatSystemProvider] for the Wi-Fi HTTP file
/// transfer coordinator (F6). `null` if the system hasn't composed yet.
final httpFileTransferProvider = FutureProvider<HttpFileTransfer?>(
  (ref) async => (await ref.watch(chatSystemProvider.future)).httpFileTransfer,
  retry: _noRetry,
);

/// Convenience projection of [chatSystemProvider] for UI code that only
/// needs the file repository.
final fileRepositoryProvider = FutureProvider<FileRepository>(
  (ref) async => (await ref.watch(chatSystemProvider.future)).fileRepository,
  retry: _noRetry,
);

/// Convenience projection of [chatSystemProvider] for UI code that needs to
/// resolve a STORED `localPath` (the relative form [FileStorage.save]/
/// [FileStorage.saveBytes] return, see that class's doc) into an absolute,
/// currently-valid path before touching disk -- e.g. `Image.file`, `XFile`
/// (share), `MediaViewerScreen`'s `path`, or a voice note's playback path.
/// Mirrors [fileRepositoryProvider]'s pattern exactly: a thin projection,
/// not a second [FileStorage] instance, so every read site resolves through
/// the SAME [FileStorage] (and therefore the same `baseDir`)
/// [chatSystemProvider] constructed.
///
/// UI call sites read `ref.watch(fileStorageProvider)` and get a
/// `FileStorage?` SYNCHRONOUSLY -- deliberately a plain [Provider] over
/// [chatSystemProvider]'s current value (not a `FutureProvider`): a file with
/// a non-null `localPath` implies [chatSystemProvider] has already finished
/// composing (nothing can persist a `localPath` before that), so in practice
/// this is non-null by the time any read site needs it. `null` (chat system
/// not up yet) is handled by the call site falling back to the same
/// loading/placeholder affordance it already shows for a not-yet-resolved
/// row. Synchronous (rather than async) so a read site renders its resolved
/// file on the FIRST frame instead of flashing the placeholder for a frame
/// while a future settles -- which also keeps widget tests simple (override
/// with `overrideWithValue(FileStorage(tmp))`, no extra pump).
final fileStorageProvider = Provider<FileStorage?>(
  (ref) => ref.watch(chatSystemProvider).value?.fileStorage,
);

/// A [ViewOnceJanitor] built from the same [FileRepository]/[FileStorage]
/// instances [chatSystemProvider] wires up (mirrors [fileRepositoryProvider]
/// -- a thin projection, not a second composition). The composition root
/// itself already runs [ViewOnceJanitor.sweep] once at startup (see
/// [chatSystemProvider]); this provider exists so the view-once viewer UI
/// (Task 6) can call [ViewOnceJanitor.consume] after a file is burned and
/// viewed, without reconstructing the janitor or reaching into
/// [ChatSystem]'s fields itself.
final viewOnceJanitorProvider = FutureProvider<ViewOnceJanitor>(
  (ref) async {
    final system = await ref.watch(chatSystemProvider.future);
    return ViewOnceJanitor(system.fileRepository, system.fileStorage);
  },
  retry: _noRetry,
);

/// Reactive per-file progress/state view (for a file card in a chat
/// bubble), keyed by the same hex file id [FileRepository.hexOf] produces
/// (and [FileRepository.upsert]/`setLocalPath` key rows by). Waits for
/// [chatSystemProvider] to finish composing before subscribing, then mirrors
/// [FileRepository.watchById] -- `null` until a row for [id] exists (no
/// transfer started/received yet), then the latest persisted [FileRow] on
/// every change (including once `localPath` is set after a receive
/// completes).
final fileTransferProgressProvider = StreamProvider.family<FileRow?, String>((
  ref,
  id,
) async* {
  final repo = await ref.watch(fileRepositoryProvider.future);
  yield* repo.watchById(id);
}, retry: _noRetry);

/// One-shot duration back-fill for an audio file that predates (or, for an
/// incoming transfer, never had) a persisted `durationMs`: probes the saved
/// file via [VoicePlayer.probeDuration] and persists the result through
/// [FileRepository.setDurationMs], which the row-watching
/// [fileTransferProgressProvider] then re-emits. Family-cached per
/// (fileId, path), so concurrent bubble rebuilds share a single in-flight
/// probe instead of stampeding the decoder.
final voiceDurationProbeProvider =
    FutureProvider.family<int?, ({String fileId, String path})>((
      ref,
      args,
    ) async {
      final duration = await ref
          .watch(voicePlayerProvider)
          .probeDuration(args.path);
      if (duration == null) return null;
      final repo = await ref.watch(fileRepositoryProvider.future);
      await repo.setDurationMs(args.fileId, duration.inMilliseconds);
      return duration.inMilliseconds;
    });

/// Convenience projection of [chatSystemProvider] for UI code that wants to
/// show a non-fatal "Bluetooth unavailable — turn it on to connect"
/// indication (Phase 2b Task 6) instead of a hard error screen when the
/// transport failed to start. See [ChatSystem.transportAvailable] /
/// [_ResilientTransport] for why a failed `start()` doesn't already surface
/// as an `AsyncError` here.
final bluetoothAvailableProvider = FutureProvider<bool>(
  (ref) async =>
      (await ref.watch(chatSystemProvider.future)).transportAvailable,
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

/// The set of hex [DeviceId]s currently reachable over a live direct mesh
/// link (F4) -- i.e. `router.directPeers.values.map((d) => d.hex).toSet()`,
/// reactively. Backs the "online" indicator (chat app bar subtitle, the
/// chats-list green dot).
///
/// Mirrors [nearbyStateProvider]'s pattern: awaits [chatSystemProvider]'s
/// `.future` first (so `system.router`/[transportProvider] are always the
/// fully-wired, currently-live instances), samples once immediately, then
/// re-samples on every subsequent trigger. Unlike [nearbyStateProvider] --
/// which only needs to react to `transport.peerEvents` (a raw link
/// connect/disconnect) -- this also needs `router.peerConnected` (which
/// fires only once an ANNOUNCE round-trip has actually *bound* a `PeerId`
/// to a `DeviceId` in `directPeers`, per [MeshRouter.peerConnected]'s doc):
/// `peerEvents` alone would under-report (a link can be physically
/// connected before its owning `DeviceId` is known), and `peerConnected`
/// alone would under-report a *disconnect* (only `peerEvents`' raw
/// connected:false clears `directPeers` on the router side). Combining both
/// is what actually keeps this set eventually consistent in both
/// directions.
///
/// `async*`'s `yield*` can only ever drain one source [Stream], so
/// combining two independent streams needs a small manually-managed fan-in:
/// a broadcast-free [StreamController] fed by two subscriptions, one per
/// source. Both subscriptions (and the controller) are torn down via
/// [Ref.onDispose] -- registered before either subscription is created, so
/// there is no window in which an event could be delivered without a
/// matching teardown path already wired up -- when this provider itself is
/// disposed (Riverpod stops listening, e.g. the last UI watcher unmounts).
final onlineContactsProvider = StreamProvider<Set<String>>((ref) async* {
  final system = await ref.watch(chatSystemProvider.future);
  final transport = ref.watch(transportProvider);

  Set<String> snapshot() =>
      system.router.directPeers.values.map((d) => d.hex).toSet();

  final controller = StreamController<Set<String>>();
  final subs = <StreamSubscription<Object?>>[];
  ref.onDispose(() {
    for (final sub in subs) {
      unawaited(sub.cancel());
    }
    unawaited(controller.close());
  });
  subs
    ..add(transport.peerEvents.listen((_) => controller.add(snapshot())))
    ..add(
      system.router.peerConnected.listen((_) => controller.add(snapshot())),
    );

  yield snapshot();
  yield* controller.stream;
}, retry: _noRetry);

/// How long a non-`stopped` [PeerActivity] (typing/recording) auto-expires
/// to [PeerActivity.stopped] on [peerActivityProvider] after no further
/// activity arrives from that peer.
///
/// The production default is 6 seconds. Exposed as its own overridable
/// [Provider] -- rather than a constant baked directly into
/// [peerActivityProvider] -- purely so tests can shrink it to a few
/// milliseconds and observe the expiry deterministically without a real 6s
/// wait; same rationale as [startTimeoutProvider] (see its doc).
final peerActivityExpiryProvider = Provider<Duration>((ref) {
  return const Duration(seconds: 6);
});

/// Reactive per-peer typing/recording indicator (F4), keyed by the peer's
/// hex [DeviceId]. Filters [ChatService.peerActivity] (every peer's
/// ephemeral status events, mixed together) down to just [peerHex], and
/// layers on client-side auto-expiry: any non-`stopped` activity that isn't
/// followed by another event from the same peer within
/// [peerActivityExpiryProvider] is treated as abandoned (the sender's app
/// backgrounded, crashed, or walked out of range without ever sending its
/// own `stopped`) and synthesized to [PeerActivity.stopped] locally, so a
/// stale "typing…" can never linger on screen forever.
///
/// Starts at [PeerActivity.stopped] (no activity known yet) rather than
/// leaving the `AsyncValue` in its `loading` state indefinitely once
/// [chatServiceProvider] resolves -- there is always a well-defined current
/// activity to show.
///
/// ## Attack findings this encodes
///
/// - `await ref.watch(chatServiceProvider.future)`, never
///   `ref.read`/captured: this provider MUST rebuild -- tearing down its old
///   subscription/timer and re-subscribing to the new instance -- whenever
///   `chatServiceProvider` resolves a *different* [ChatService] (e.g. an
///   identity reset invalidates [chatSystemProvider] and the whole graph is
///   rebuilt underneath it). A captured, stale [ChatService] would keep this
///   provider listening to a `ChatService` that has already been `stop()`'d
///   (its `peerActivity` controller closed) -- silently frozen, never
///   updating again.
/// - The [Ref.onDispose] that cancels the expiry [Timer] and the
///   subscription is registered BEFORE `chatService.peerActivity.listen` is
///   called, so there is no window in which disposal could race a delivered
///   event without a teardown path already wired up.
final peerActivityProvider = StreamProvider.family<PeerActivity, String>((
  ref,
  peerHex,
) async* {
  final chatService = await ref.watch(chatServiceProvider.future);
  final expiry = ref.watch(peerActivityExpiryProvider);

  final controller = StreamController<PeerActivity>();
  Timer? expiryTimer;
  StreamSubscription<PeerActivityEvent>? sub;

  ref.onDispose(() {
    expiryTimer?.cancel();
    unawaited(sub?.cancel());
    unawaited(controller.close());
  });

  sub = chatService.peerActivity
      .where((event) => event.peer.hex == peerHex)
      .listen((event) {
        expiryTimer?.cancel();
        controller.add(event.activity);
        if (event.activity != PeerActivity.stopped) {
          expiryTimer = Timer(expiry, () {
            controller.add(PeerActivity.stopped);
          });
        }
      });

  yield PeerActivity.stopped;
  yield* controller.stream;
}, retry: _noRetry);

/// The UI's single entry point for sending an ephemeral typing/recording
/// signal (F4): returns a closure over [DeviceId] + [PeerActivity] rather
/// than exposing [ChatService.sendActivityStatus] directly, so call sites
/// (the composer, the voice recorder) don't need to know how to resolve a
/// [ChatService] themselves.
///
/// The returned closure resolves `chatServiceProvider.future` FRESH on
/// every call (`ref.read`, not a captured instance) -- deliberately: this
/// [Provider] itself is only built once and its closure is long-lived (a
/// widget may hold onto it across many keystrokes), so if it captured a
/// single [ChatService] up front, an identity reset that rebuilds
/// [chatSystemProvider] partway through the widget's lifetime would leave
/// every subsequent call silently talking to a torn-down instance.
final sendTypingSignalProvider =
    Provider<Future<void> Function(DeviceId, PeerActivity)>((ref) {
      return (to, activity) async {
        // Fire-and-forget, ephemeral: callers use `unawaited(...)`, so guard
        // the whole body — if chatServiceProvider is transiently in an error
        // state, an unguarded rejection would surface as an unhandled zone
        // error. Silently dropping a typing/recording signal is the correct,
        // best-effort behavior (matches ChatService.sendActivityStatus and
        // MeshRouter.sendDirectEphemeral, which already swallow send errors).
        try {
          final chatService = await ref.read(chatServiceProvider.future);
          await chatService.sendActivityStatus(to, activity);
        } catch (_) {
          // Ephemeral indicator — drop on any failure.
        }
      };
    });
