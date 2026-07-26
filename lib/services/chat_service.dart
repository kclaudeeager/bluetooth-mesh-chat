import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show SecretBoxAuthenticationError;

import '../core/crypto/crypto_box.dart';
import '../core/crypto/random_bytes.dart';
import '../core/file/file_transfer_service.dart';
import '../core/file/http_file_transfer.dart';
import '../core/identity/device_id.dart';
import '../core/identity/identity.dart';
import '../core/mesh/contact_store.dart';
import '../core/mesh/mesh_router.dart';
import '../core/protocol/packet.dart';
import '../data/file_repository.dart';
import '../data/file_storage.dart';
import '../data/message_repository.dart';
import '../data/app_database.dart' show Message;

/// Wires Phase 1's `CryptoBox` E2E encryption into the live message flow
/// over a `MeshRouter`: encrypted DMs with delivery receipts, and a signed
/// (not encrypted) "Nearby" broadcast channel. Persists everything through
/// `MessageRepository`.
///
/// ## The AAD problem and how encrypt/decrypt are made to match
///
/// `CryptoBox.aadFor(Packet)` binds the sealed box to
/// `messageId(8) ‖ senderId(16) ‖ recipientId(16) ‖ timestampLE(4)` (spec §7;
/// senderId/recipientId are the 128-bit DeviceId per P6).
/// But encryption must happen *before* `router.sendPacket` builds the
/// `Packet` — and `messageId`/`timestamp` are normally generated inside
/// `PacketBuilder`. This class resolves the ordering problem, not the AAD
/// definition (which is untouched): it generates `messageId`/`timestamp`
/// itself, computes the AAD from those exact values via the new
/// `CryptoBox.aad(...)` field-based builder, encrypts, and then passes the
/// SAME `messageId`/`timestamp` through to `MeshRouter.sendPacket` (which
/// threads them into `PacketBuilder.build`, additive optional params that
/// default to "generate as before" for every other caller). The `Packet`
/// that is actually put on the wire therefore has exactly the header
/// fields the AAD was computed from, so the receiver's
/// `CryptoBox.aadFor(receivedPacket)` reproduces the identical 44 bytes and
/// decryption succeeds. See `test/services/chat_service_test.dart` for the
/// round-trip proof and a tampered-header failure case.
///
/// ## Message id correlation for DELIVERED receipts
///
/// The persisted `Message.id` for an outgoing DM is set to the *hex of the
/// wire packet's `messageId`* (via `MessageRepository.appendOutgoing`'s
/// additive `id` param), and an incoming DM is persisted under
/// `messageId.hex` too (`appendIncoming`'s `messageId` param is exactly
/// that hex string). A DELIVERED receipt's payload is the original
/// packet's raw `messageId` bytes, so `hex(payload)` always names the
/// right row *by id* — but the id alone isn't proof the receipt is
/// genuine, since it travels in the plaintext packet header. `_onReceipt`
/// additionally authenticates that the receipt's signed sender is the
/// contact the matching outgoing DM was actually sent to before calling
/// `markStatus`; see that method's doc for the full threat and guard.
class ChatService {
  final Identity identity;
  final MeshRouter router;
  final ContactStore contacts;
  final MessageRepository messages;
  final FileTransferService fileTransfer;
  final FileRepository fileRepository;
  final FileStorage fileStorage;
  final CryptoBox crypto;
  final int Function() _clock;
  final bool Function() _shareActivity;
  final bool Function() _sendMediaOverWifi;

  DeviceId? _selfId;
  StreamSubscription<Packet>? _sub;
  final _peerActivityController =
      StreamController<PeerActivityEvent>.broadcast();
  final Map<String, _LastActivity> _lastSentActivity = {};

  /// [clock] returns unix-epoch **seconds** (matching `Packet.timestamp`'s
  /// unit and `PacketBuilder`'s default clock) — defaults to wall-clock
  /// time. Tests may inject a deterministic clock.
  ///
  /// [fileRepository]/[fileStorage] are injected (rather than this class
  /// constructing its own) so [sendFileDm] can persist the sender's own
  /// outgoing media to disk on the same `FileStorage`/`FileRepository`
  /// instances the composition root uses for incoming files — see
  /// [sendFileDm]'s doc.
  ///
  /// [shareActivity], when it returns `false`, makes [sendActivityStatus] a
  /// no-op — the composition root wires this to the F3 "share typing
  /// status" preference, keeping this class pure Dart (no direct dependency
  /// on the settings/prefs layer).
  ///
  /// [sendMediaOverWifi], when it returns `true`, makes [sendFileDm] try
  /// the Wi-Fi HTTP path first before falling back to BLE.
  ChatService({
    required this.identity,
    required this.router,
    required this.contacts,
    required this.messages,
    required this.fileTransfer,
    required this.fileRepository,
    required this.fileStorage,
    CryptoBox? crypto,
    int Function()? clock,
    bool Function()? shareActivity,
    bool Function()? sendMediaOverWifi,
  })  : crypto = crypto ?? CryptoBox(),
        _clock = clock ?? _wallClockSeconds,
        _shareActivity = shareActivity ?? _alwaysShare,
        _sendMediaOverWifi = sendMediaOverWifi ?? _neverWifi;

  static int _wallClockSeconds() =>
      DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static bool _alwaysShare() => true;

  static bool _neverWifi() => false;

  HttpFileTransfer? _httpFileTransferInstance;

  /// Sets the HTTP file transfer instance. Called by the composition root
  /// after constructing both ChatService and HttpFileTransfer.
  void setHttpFileTransfer(HttpFileTransfer? instance) {
    _httpFileTransferInstance = instance;
  }

  /// Ephemeral typing/recording indicators from peers (F4): fired only from
  /// a strictly-validated inbound `status` packet — see `_onStatus`. Never
  /// persisted, never surfaced as a receipt.
  Stream<PeerActivityEvent> get peerActivity => _peerActivityController.stream;

  Future<DeviceId> _self() async => _selfId ??= await identity.deviceId;

  /// Subscribes to `router.delivered` and starts routing packets to their
  /// handlers. Must be called once before `sendDm`/`sendNearby` are relied
  /// upon to receive replies (sending itself doesn't require `start()`,
  /// but nothing will process replies/receipts without it).
  Future<void> start() async {
    await _self();
    _sub = router.delivered.listen((p) {
      unawaited(_onDelivered(p));
    });
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    await _peerActivityController.close();
  }

  /// Sends an E2E-encrypted DM to [to]. Persists an outgoing message
  /// (status `sending`) immediately so the UI can show it right away, then
  /// encrypts and sends over the mesh, then marks it `sent`.
  ///
  /// If [to]'s X25519 key isn't known yet (no verified ANNOUNCE has been
  /// seen from them), the message is marked `failed` and nothing is sent —
  /// there is no plaintext fallback and no automatic retry queue for this
  /// case. Recovery is: the contact's ANNOUNCE arrives later (learned
  /// automatically by `MeshRouter`), and the user retries by calling
  /// `sendDm` again.
  Future<void> sendDm(DeviceId to, String text) async {
    final selfId = await _self();
    final convo = await messages.ensureDm(to);
    final mid = randomBytes(8);
    final msg = await messages.appendOutgoing(
      conversationId: convo.id,
      senderId: selfId.hex,
      kind: 'text',
      body: text,
      id: _hexOf(mid),
    );

    final recipientX25519 = contacts.x25519For(to);
    if (recipientX25519 == null) {
      await messages.markStatus(msg.id, 'failed');
      return;
    }

    final ts = _clock();
    final aad = CryptoBox.aad(
      messageId: mid,
      senderId: selfId,
      recipientId: to,
      timestamp: ts,
    );
    final sealed = await crypto.encryptFor(
      recipientX25519PublicKey: recipientX25519,
      plaintext: Uint8List.fromList(utf8.encode(text)),
      aad: aad,
    );
    await router.sendPacket(
      type: PacketType.message,
      recipient: to,
      payload: sealed,
      flags: PacketFlags.encrypted,
      messageId: mid,
      timestamp: ts,
    );
    await messages.markStatus(msg.id, 'sent');
  }

  /// Retries sending a failed outgoing message. For text messages, the
  /// existing row is updated in place (new wire messageId for dedup,
  /// status transitions back through `sending` → `sent` or `failed`).
  /// For file messages, the file bytes are read from the sender's local
  /// copy and a fresh transfer is kicked off — this creates a NEW message
  /// row (the old failed row is left as-is). View-once files cannot be
  /// retried (no sender copy) — this method is a no-op for them.
  ///
  /// No-op if [messageId] doesn't exist or its status is not `'failed'`.
  Future<void> resendMessage(String messageId) async {
    final msg = await messages.messageById(messageId);
    if (msg == null || msg.status != 'failed') return;

    if (msg.kind == 'text') {
      await _resendText(msg);
    } else if (msg.kind == 'file') {
      await _resendFile(msg);
    }
  }

  Future<void> _resendText(Message msg) async {
    final selfId = await _self();
    final convo = await messages.conversationById(msg.conversationId);
    if (convo == null || convo.contactId == null) return;
    final recipient = DeviceId.fromHex(convo.contactId!);

    // Reset to sending while we re-encrypt + dispatch.
    await messages.markStatus(msg.id, 'sending');

    final recipientX25519 = contacts.x25519For(recipient);
    if (recipientX25519 == null) {
      await messages.markStatus(msg.id, 'failed');
      return;
    }

    final mid = randomBytes(8);
    final ts = _clock();
    final aad = CryptoBox.aad(
      messageId: mid,
      senderId: selfId,
      recipientId: recipient,
      timestamp: ts,
    );
    final plaintext = Uint8List.fromList(utf8.encode(msg.body ?? ''));
    final sealed = await crypto.encryptFor(
      recipientX25519PublicKey: recipientX25519,
      plaintext: plaintext,
      aad: aad,
    );
    try {
      await router.sendPacket(
        type: PacketType.message,
        recipient: recipient,
        payload: sealed,
        flags: PacketFlags.encrypted,
        messageId: mid,
        timestamp: ts,
      );
      await messages.markStatus(msg.id, 'sent');
    } catch (_) {
      await messages.markStatus(msg.id, 'failed');
    }
  }

  Future<void> _resendFile(Message msg) async {
    final fileId = msg.fileId;
    if (fileId == null) return;

    final row = await fileRepository.byId(fileId);
    if (row == null) return;

    // View-once: no sender copy on disk — cannot retry.
    if (row.viewOnce) return;

    final localPath = row.localPath;
    if (localPath == null) return;

    final file = File(fileStorage.resolve(localPath));
    if (!file.existsSync()) return;

    final bytes = file.readAsBytesSync();
    final convo = await messages.conversationById(msg.conversationId);
    if (convo == null || convo.contactId == null) return;
    final recipient = DeviceId.fromHex(convo.contactId!);

    await sendFileDm(
      to: recipient,
      name: row.name,
      mime: row.mime,
      bytes: bytes,
      durationMs: row.durationMs,
      viewOnce: false, // always false: we're re-sending from a copy
      caption: msg.caption, // F8: preserve the original caption on retry
    );
  }

  /// Sends [text] to the shared Nearby broadcast channel. Signed (via
  /// `MeshRouter`/`PacketBuilder`'s normal packet signing) but NOT
  /// encrypted — Nearby is a public local channel, not a DM.
  Future<void> sendNearby(String text) async {
    final selfId = await _self();
    final convo = await messages.ensureNearby();
    final mid = randomBytes(8);
    final ts = _clock();
    final msg = await messages.appendOutgoing(
      conversationId: convo.id,
      senderId: selfId.hex,
      kind: 'text',
      body: text,
      id: _hexOf(mid),
    );
    await router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList(utf8.encode(text)),
      messageId: mid,
      timestamp: ts,
    );
    await messages.markStatus(msg.id, 'sent');
  }

  /// Sends [bytes] as a file attachment in a DM to [to], via
  /// [FileTransferService.sendFile] (chunked, encrypted transfer — see that
  /// class), and records it as a `kind:'file'` outgoing chat message so it
  /// shows up in the DM timeline.
  ///
  /// The message id AND `fileId` are both set to the transfer's hex file id
  /// (`FileRepository.hexOf(handle.fileId)`) — stable and dedup-friendly,
  /// mirroring how `sendDm` reuses the wire `messageId` for its outgoing
  /// row. Live progress for this message is read reactively off
  /// `fileTransferProgressProvider(fileId)` (backed by `FileRepository`,
  /// populated by the composition root's `fileTransfer.events` listener) —
  /// this method itself does not need to await the transfer's completion.
  ///
  /// If [to]'s X25519 key isn't known, `FileTransferService.sendFile`
  /// already marks the transfer `failed` and sends nothing (no plaintext
  /// fallback — same posture as `sendDm`); the message row is still created
  /// so the failure is visible in the chat via the file card's failed state.
  ///
  /// ## Persisting the sender's own outgoing copy
  ///
  /// Beyond the encrypted transfer, [bytes] are ALSO written to disk locally
  /// via [fileStorage.saveBytes] and recorded via
  /// [fileRepository.saveOutgoingCopy] — this is what lets the sender
  /// themselves replay a voice note or preview a photo they just sent (a
  /// `FileRow`/`VoiceMessageBubble` otherwise only ever gets a `localPath`
  /// for an INCOMING file). This happens unconditionally (even if the
  /// transfer above failed) since the bytes are already in hand locally
  /// regardless of whether they reached the peer. See
  /// `FileRepository.saveOutgoingCopy`'s doc for why it's safe to call this
  /// in any order relative to the composition root's
  /// `fileTransfer.events` -> `FileRepository.upsert` listener.
  ///
  /// [durationMs], when provided (voice notes), is persisted onto the files
  /// row alongside the outgoing copy so the bubble can show total duration
  /// without probing the audio file.
  ///
  /// ## [viewOnce] (F5): sender keeps NO plaintext copy
  ///
  /// When [viewOnce] is `true`, the outgoing-copy block above is SKIPPED
  /// entirely -- neither [fileStorage.saveBytes] nor
  /// [fileRepository.saveOutgoingCopy] runs, so [bytes] are never written to
  /// disk outside the encrypted transfer itself and the sender's own `files`
  /// row never gets a `localPath`. The row still ends up with `viewOnce:
  /// true` (so the sender's own bubble renders the view-once stub rather
  /// than a normal file card) via the composition root's
  /// `fileTransfer.events` -> `FileRepository.upsert` listener, which reads
  /// `viewOnce` straight off each `TransferProgress` snapshot -- no extra
  /// write is needed here for that.
  ///
  /// For a view-once voice note ([durationMs] non-null), that events-upsert
  /// path carries no `durationMs` (`TransferProgress` doesn't have the
  /// field -- see `FileRepository.upsert`'s doc), so it's persisted here via
  /// [fileRepository.ensureDurationMs] instead of
  /// [fileRepository.saveOutgoingCopy] -- same idea (order-independent
  /// w.r.t. the events listener) but without ever touching `localPath`.
  Future<void> sendFileDm({
    required DeviceId to,
    required String name,
    required String mime,
    required Uint8List bytes,
    int? durationMs,
    bool viewOnce = false,
    String? caption,
  }) async {
    final selfId = await _self();
    final convo = await messages.ensureDm(to);

    // F6: try Wi-Fi HTTP path first when the toggle is ON.
    Uint8List? wifiFileId;
    if (_sendMediaOverWifi()) {
      try {
        final httpTransfer = _httpFileTransferInstance;
        if (httpTransfer != null) {
          wifiFileId = await httpTransfer.trySendViaWifi(
            to: to,
            name: name,
            mime: mime,
            bytes: bytes,
            viewOnce: viewOnce,
          );
        }
      } catch (e, st) {
        developer.log(
          'ChatService: Wi-Fi transfer attempt failed, falling back to BLE: $e',
          name: 'ChatService',
          error: e,
          stackTrace: st,
        );
        wifiFileId = null;
      }
    }

    Uint8List fileIdBytes;
    if (wifiFileId != null) {
      // Wi-Fi succeeded — no BLE transfer needed.
      fileIdBytes = wifiFileId;
    } else {
      // Fall back to BLE transfer.
      final handle = await fileTransfer.sendFile(
        to: to,
        name: name,
        mime: mime,
        bytes: bytes,
        viewOnce: viewOnce,
      );
      fileIdBytes = handle.fileId;
    }

    final fileId = FileRepository.hexOf(fileIdBytes);
    // F8: normalize an empty/whitespace caption to null so bubbles can treat
    // "no caption" uniformly.
    final trimmedCaption = caption?.trim();
    await messages.appendOutgoing(
      conversationId: convo.id,
      senderId: selfId.hex,
      kind: 'file',
      body: name,
      fileId: fileId,
      id: fileId,
      caption: (trimmedCaption == null || trimmedCaption.isEmpty)
          ? null
          : trimmedCaption,
    );

    if (viewOnce) {
      // No plaintext sender copy -- see the [viewOnce] doc above. Voice
      // notes still need their duration persisted, since the events-upsert
      // path (TransferProgress) carries no durationMs field.
      if (durationMs != null) {
        try {
          await fileRepository.ensureDurationMs(
            id: fileId,
            name: name,
            mime: mime,
            size: bytes.length,
            durationMs: durationMs,
            viewOnce: true,
          );
        } catch (e, st) {
          developer.log(
            'ChatService: failed to persist view-once durationMs for '
            '$fileId: $e',
            name: 'ChatService',
            error: e,
            stackTrace: st,
          );
        }
      }
    } else {
      // Best-effort: this local replay copy is a nice-to-have (see the
      // class doc above), NOT part of the actual encrypted transfer -- a
      // failure here (e.g. disk full/IO error writing the sender's own
      // copy) must never strand the message row at 'sending' by
      // propagating past the markStatus call below.
      try {
        final localPath = await fileStorage.saveBytes(
          id: fileId,
          name: name,
          bytes: bytes,
        );
        await fileRepository.saveOutgoingCopy(
          id: fileId,
          name: name,
          mime: mime,
          size: bytes.length,
          localPath: localPath,
          durationMs: durationMs,
        );
      } catch (e, st) {
        developer.log(
          'ChatService: failed to persist outgoing copy for $fileId: $e',
          name: 'ChatService',
          error: e,
          stackTrace: st,
        );
      }
    }

    // Move the row off appendOutgoing's default 'sending' status, mirroring
    // sendDm — otherwise the Chats-tab row's DeliveryTick shows a perpetual
    // clock even after the file has sent or failed. FileTransferService.
    // sendFile marks the transfer 'failed' synchronously when the recipient's
    // X25519 key is unknown (no plaintext fallback); otherwise the OFFER was
    // dispatched and the transfer is under way. Byte-level progress/completion
    // is surfaced separately by the file card (fileTransferProgressProvider);
    // this status only drives the conversation-list tick, exactly as a text
    // DM's 'sent'/'failed' does.
    // When Wi-Fi succeeded, the file is already delivered — mark sent.
    // When BLE was used, check the transfer progress for failure.
    bool failed;
    if (wifiFileId != null) {
      failed = false; // Wi-Fi ack received — delivered.
    } else {
      failed = fileTransfer.progressOf(fileIdBytes)?.state ==
          TransferState.failed;
    }
    await messages.markStatus(fileId, failed ? 'failed' : 'sent');
  }

  /// Sends an ephemeral typing/recording indicator to [to] (F4), over
  /// `router.sendDirectEphemeral` — single-hop, unencrypted, never stored,
  /// never queued for store-and-forward (see `PacketType.status`'s doc).
  ///
  /// A no-op if [shareActivity] (constructor param) currently returns
  /// `false` — the caller/composition root decides whether the user has
  /// opted in to sharing this.
  ///
  /// Debounced per recipient: a repeat of the SAME non-`stopped` [activity]
  /// sent again within 2s of the last one actually sent to [to] is
  /// suppressed (keeps a keystroke-driven UI from flooding the link with a
  /// packet per keystroke). A change of kind, or `stopped`, always sends
  /// immediately and resets the debounce window — `stopped` must never be
  /// swallowed by the debounce, since it is what clears the peer's
  /// indicator.
  ///
  /// Any failure sending (e.g. [to] isn't currently a direct peer) is
  /// swallowed — this is a best-effort, ephemeral signal, not a message;
  /// there is no retry, no persistence, no delivery receipt.
  Future<void> sendActivityStatus(DeviceId to, PeerActivity activity) async {
    if (!_shareActivity()) return;

    final key = to.hex;
    final now = _clock();
    final last = _lastSentActivity[key];
    if (last != null &&
        last.activity == activity &&
        activity != PeerActivity.stopped &&
        now - last.at < 2) {
      return; // debounced: same non-stopped kind repeated within 2s
    }
    _lastSentActivity[key] = _LastActivity(activity, now);

    try {
      await router.sendDirectEphemeral(
        type: PacketType.status,
        recipient: to,
        payload: Uint8List.fromList([activity.index]),
      );
    } catch (_) {
      // Ephemeral, best-effort: any failure here is an acceptable silent
      // loss (mirrors sendDirectEphemeral's own transport-failure posture).
    }
  }

  Future<void> _onDelivered(Packet p) async {
    try {
      switch (p.type) {
        case PacketType.message:
          await _onMessage(p);
          break;
        case PacketType.delivered:
          await _onReceipt(p);
          break;
        case PacketType.broadcast:
          await _onBroadcast(p);
          break;
        case PacketType.status:
          await _onStatus(p);
          break;
        default:
          break; // announce/file*/fragment: not this service's concern
      }
    } catch (e, st) {
      developer.log('ChatService: error handling delivered packet: $e',
          name: 'ChatService', error: e, stackTrace: st);
    }
  }

  Future<void> _onMessage(Packet p) async {
    final selfId = await _self();
    if (p.recipientId != selfId) return; // not addressed to me
    if (p.flags & PacketFlags.encrypted == 0) return; // not an encrypted DM

    final String plaintextBody;
    try {
      final plaintext = await crypto.decrypt(
        myX25519KeyPair: identity.x25519KeyPair,
        box: p.payload,
        aad: CryptoBox.aadFor(p),
      );
      plaintextBody = utf8.decode(plaintext);
    } on SecretBoxAuthenticationError catch (e) {
      // Wrong recipient, tampered header/ciphertext, or AAD mismatch: drop
      // silently, per spec — this is not necessarily an attack (could be a
      // stray packet), so no error surfaces to the user.
      developer.log('ChatService: DM decryption failed, dropping: $e',
          name: 'ChatService');
      return;
    } on ArgumentError catch (e) {
      // Malformed box (e.g. shorter than CryptoBox.minBoxLength — a
      // truncated payload from a known contact, or line noise): same quiet
      // drop as a failed decrypt. Scoped to this decrypt call only, so a
      // genuine programming-error ArgumentError elsewhere is unaffected.
      developer.log('ChatService: malformed DM box, dropping: $e',
          name: 'ChatService');
      return;
    } on FormatException catch (e) {
      // Decrypted, but the plaintext isn't valid UTF-8 — treat as malformed
      // rather than crash/surface an error.
      developer.log('ChatService: DM plaintext not valid UTF-8, dropping: $e',
          name: 'ChatService');
      return;
    }

    final convo = await messages.ensureDm(p.senderId);
    final persisted = await messages.appendIncoming(
      messageId: _hexOf(p.messageId),
      conversationId: convo.id,
      senderId: p.senderId.hex,
      kind: 'text',
      body: plaintextBody,
      createdAt: p.timestamp * 1000, // Packet.timestamp is unix seconds
    );
    if (persisted == null) return; // replay: already had this messageId

    // Ack so the sender can mark its copy delivered. The payload IS the
    // original messageId bytes so the sender's markStatus targets the
    // right row.
    await router.sendPacket(
      type: PacketType.delivered,
      recipient: p.senderId,
      payload: p.messageId,
    );
  }

  /// Handles an inbound DELIVERED receipt.
  ///
  /// The receipt's `messageId` payload is copied from the plaintext packet
  /// header the recipient decrypted (see `_onMessage`) — it is NOT itself
  /// authenticated, so a signed packet from ANY TOFU-known contact carries a
  /// valid signature while still lying about which message it's
  /// acknowledging. Trusting `payload` alone would let contact C forge
  /// `{recipient: me, payload: someOtherMessageId}` and flip an arbitrary
  /// message of mine to 'delivered', including one addressed to a different
  /// contact, or an incoming 'received'/'failed' row (`markStatus` is
  /// direction/status-agnostic).
  ///
  /// The fix binds the receipt to the conversation with its actual sender:
  /// a legitimate DELIVERED receipt for one of my outgoing DMs can only
  /// come from the contact that DM was sent to. So before calling
  /// `markStatus`, we look up the target row and require ALL of:
  /// - it exists;
  /// - I authored it (`senderId == my hex id`) — it's one of MY outgoing
  ///   messages, not something I received;
  /// - it lives in the DM conversation with `p.senderId` (the id format is
  ///   `MessageRepository.dmConversationId`, i.e. `'dm:' + contact.hex` —
  ///   the same id `ensureDm`/`sendDm` use), i.e. `p.senderId` really is
  ///   the contact this DM was sent to;
  /// - its status is still `sending` or `sent` — a delivered receipt only
  ///   ever advances a not-yet-delivered outgoing message.
  ///
  /// Any other receipt (spoofed sender, wrong conversation, already-final
  /// status, or an incoming message id colliding with the receipt payload)
  /// is silently ignored, matching the existing "drop, don't surface"
  /// posture for untrusted wire data in this class.
  Future<void> _onReceipt(Packet p) async {
    final selfId = await _self();
    if (p.recipientId != selfId) return;
    if (p.payload.length != 8) return; // malformed receipt, ignore

    final targetId = _hexOf(p.payload);
    final row = await messages.messageById(targetId);
    if (row == null) return;
    if (row.senderId != selfId.hex) return; // not my outgoing message
    if (row.conversationId != MessageRepository.dmConversationId(p.senderId)) {
      return; // not the DM conversation with this receipt's actual sender
    }
    if (row.status != 'sending' && row.status != 'sent') {
      return; // already delivered/failed: nothing to advance
    }

    await messages.markStatus(targetId, 'delivered');
  }

  Future<void> _onBroadcast(Packet p) async {
    final convo = await messages.ensureNearby();
    final String body;
    try {
      body = utf8.decode(p.payload);
    } on FormatException {
      return; // not valid text, ignore
    }
    await messages.appendIncoming(
      messageId: _hexOf(p.messageId),
      conversationId: convo.id,
      senderId: p.senderId.hex,
      kind: 'text',
      body: body,
      createdAt: p.timestamp * 1000,
    );
  }

  /// Handles an inbound `status` (typing/recording) packet (F4).
  ///
  /// Strict receiver-side validation — an attack finding on hostile flag
  /// bits/oversized payload/out-of-range kind from a relay or a malicious
  /// peer — before ever indexing into `PeerActivity.values`: the packet
  /// must be addressed to me (`recipientId == selfId`), carry no flags
  /// (`flags == 0` — a genuine `sendActivityStatus` never sets any), have
  /// exactly a 1-byte payload, and that byte must be `<= 2` (the highest
  /// valid `PeerActivity` index). Anything else is dropped silently, same
  /// posture as the rest of this class's inbound handling. No persistence,
  /// no delivery receipt — this is a pure ephemeral UI signal.
  Future<void> _onStatus(Packet p) async {
    final selfId = await _self();
    if (p.recipientId != selfId) return;
    if (p.flags != 0) return;
    if (p.payload.length != 1) return;
    final kind = p.payload[0];
    if (kind > 2) return;

    _peerActivityController.add(
      PeerActivityEvent(p.senderId, PeerActivity.values[kind]),
    );
  }

  static String _hexOf(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Wire kinds for `PacketType.status` payloads (F4): index == wire byte
/// value (`0` stopped, `1` typing, `2` recording) — see `PacketType.status`'s
/// doc for the packet-level contract.
enum PeerActivity { stopped, typing, recording }

/// A peer's typing/recording indicator, surfaced on `ChatService.peerActivity`.
class PeerActivityEvent {
  final DeviceId peer;
  final PeerActivity activity;

  const PeerActivityEvent(this.peer, this.activity);
}

/// Per-recipient debounce bookkeeping for `ChatService.sendActivityStatus`.
class _LastActivity {
  final PeerActivity activity;
  final int at;

  const _LastActivity(this.activity, this.at);
}
