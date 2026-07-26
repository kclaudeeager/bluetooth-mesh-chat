import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show SecretBoxAuthenticationError;

import '../crypto/crypto_box.dart';
import '../identity/device_id.dart';
import '../identity/identity.dart';
import '../mesh/contact_store.dart';
import '../mesh/mesh_router.dart';
import '../protocol/packet.dart';
import '../protocol/packet_codec.dart';
import 'chunker.dart';
import 'file_transfer_codec.dart';

/// State machine that sends/receives chunked, encrypted files over a
/// [MeshRouter] (spec §6 file-transfer semantics), mirroring how
/// `ChatService` wires DM encryption over the same router: subscribe to
/// `router.delivered`, route by `PacketType`, encrypt with `CryptoBox`.
///
/// ## Wire protocol (per transfer, keyed by a random 16-byte `fileId`)
///
/// Sender: `FILE_OFFER` → (wait) `FILE_ACCEPT` → stream `FILE_CHUNK`s →
/// (on each `FILE_ACK`) resend only what the bitmap says is still missing →
/// once the bitmap shows everything received, send `FILE_COMPLETE` and mark
/// the transfer `complete`.
///
/// Receiver: `FILE_OFFER` → auto-accept → `FILE_ACCEPT` → collect
/// `FILE_CHUNK`s (idempotent by `seq`) → send a cumulative `FILE_ACK`
/// bitmap periodically (every [ackEveryChunks] new chunks, and always once
/// the last chunk arrives) → once every chunk is present, reassemble,
/// decrypt, verify SHA-256 → mark `complete` (integrity mismatch →
/// `FILE_CANCEL` + mark `failed`; see "Integrity" below).
///
/// `FILE_COMPLETE`, on the receiver, is treated as an informational
/// confirmation only — the receiver already determines its own completion
/// from its own verified bitmap + decrypt, never from a bare
/// `FILE_COMPLETE` alone (that would let a signed-but-lying sender fabricate
/// completion without the receiver ever having the real bytes).
///
/// ## Encrypt-then-chunk (not per-chunk encryption)
///
/// The whole plaintext is sealed ONCE via `CryptoBox.encryptFor` into a
/// single box (ephPub‖nonce‖ciphertext‖mac), and THAT box — not the
/// plaintext — is split into wire-sized pieces by `splitIntoChunks`. Chunks
/// carry no per-chunk AEAD framing of their own; they are opaque slices of
/// one sealed box, reassembled by `seq` and decrypted once, whole, on the
/// receiving end. This was chosen over per-chunk encryption because it (a)
/// needs only one ECDH + HKDF per file instead of one per chunk, (b) gives a
/// single, simple end-to-end integrity check (plaintext SHA-256, carried in
/// `FILE_OFFER`) instead of per-chunk MACs plus a separate reassembly-order
/// check, and (c) still leaves each `FILE_CHUNK` *packet* individually
/// signed by `MeshRouter`/`PacketBuilder`, so tampering with a chunk in
/// transit (by anyone other than the original signer) is already caught at
/// the packet layer — the file-level SHA-256 is the backstop for a
/// legitimately-signed-but-wrong chunk (a buggy/malicious sender, or a
/// locally corrupted resend).
///
/// ## AAD
///
/// Per-message DM AAD (`CryptoBox.aadFor`) binds a box to one packet's
/// `messageId`/timestamp — but one file box rides inside many `FILE_CHUNK`
/// packets, each with its own independent `messageId`/timestamp from
/// `MeshRouter.sendPacket`, so there is no single packet envelope to bind
/// to. Instead the AAD is transfer-level and static:
/// `fileId(16) ‖ senderId(DeviceId.length) ‖ recipientId(DeviceId.length)`
/// (48 bytes as of P6, DeviceId widened to 128 bits) — see [_fileAad].
/// `fileId` is fresh random per transfer, so this still binds
/// the box to *this* transfer between *this* sender/recipient pair (a
/// relayed/replayed box can't be relabeled onto a different fileId or
/// sender/recipient without failing AEAD authentication), while being
/// computable identically by both sides without needing to agree on any
/// packet-specific field.
///
/// ## Chunk size / totalChunks derivation
///
/// [chunkSize] (default 400 bytes — conservative BLE-frame headroom once
/// the `FILE_CHUNK` header (20 bytes) and the outer `Packet` header +
/// signature (98 bytes) are added on top) is a constructor param so tests
/// can force many small chunks. `FILE_OFFER` (frozen by Task 2) only
/// carries the PLAINTEXT size/sha256, not the ciphertext length — but
/// `CryptoBox`'s AEAD is a stream cipher with fixed 60-byte overhead
/// (`CryptoBox.minBoxLength` = ephPub 32 + nonce 12 + mac 16, no padding),
/// so the ciphertext length is always EXACTLY `plaintextSize + 60`. The
/// receiver derives `totalChunks` from that (see [_onOffer]) instead of the
/// offer carrying an extra field — this only requires both ends to agree
/// on [chunkSize] (a shared protocol constant in production; tests
/// construct every node with the same override).
///
/// ## Resource caps / buffer release
///
/// `offer.size` (and the derived `totalChunks`/bitmap size) is
/// attacker-controlled, and this service otherwise has no cap on how many
/// transfers, or how much buffered ciphertext/plaintext, it keeps in RAM —
/// so [_onOffer] rejects (via `FILE_CANCEL`, [FileCancelReason.rejected])
/// any offer whose `size` exceeds [maxIncomingFileBytes], or that would push
/// the number of live (non-terminal) incoming transfers past
/// [maxConcurrentIncoming], before ever creating an `_IncomingTransfer` or
/// computing a bitmap for it. Separately, once a transfer goes terminal —
/// incoming: right after [onFileReceived] fires; outgoing: on `complete`,
/// `cancelled`, or `failed` — its large buffer (`plaintext`/`chunksBySeq`
/// for incoming, `chunks` for outgoing) is released, leaving only the small
/// fields `progressOf` needs to keep reporting the final state. See
/// [receivedBytes] for what that means for callers.
///
/// ## Resume
///
/// Resume falls out of the cumulative bitmap: the sender only ever resends
/// chunks NOT in the most recent ACK's received-set, so any gap (dropped
/// packet, or everything sent while a link was down) is naturally covered
/// by the next successful ACK/resend cycle. The one missing piece is a
/// trigger to *retry* after a link drop with no new chunk/ack to react to
/// — this service listens to the additive `MeshRouter.peerConnected` (see
/// that class) and, on reconnect to a transfer's peer, re-sends whatever
/// that transfer is currently waiting on (see [_onPeerConnected]):
/// mid-stream, the sender resends its currently-missing chunks and the
/// receiver re-sends its current cumulative ACK; stuck in the handshake
/// (P5 hardening, P3 review I2) — a sender still `offering` (its OFFER, or
/// the receiver's ACCEPT, was lost) re-sends `FILE_OFFER`, and a receiver
/// still `accepted` (its ACCEPT was lost before any chunk arrived)
/// re-sends `FILE_ACCEPT`. A re-received `FILE_OFFER`/`FILE_ACCEPT` for an
/// already in-progress (or already-terminal) `fileId` never resets its
/// state (see [_onOffer], [_onAccept]).
class FileTransferService {
  final Identity identity;
  final MeshRouter router;
  final ContactStore contacts;
  final CryptoBox crypto;

  /// Ciphertext bytes per `FILE_CHUNK`. Both ends of a transfer must agree
  /// on this value (see class doc, "Chunk size / totalChunks derivation").
  final int chunkSize;

  /// Send a cumulative `FILE_ACK` after this many NEW chunks arrive (also
  /// always sent when the final chunk completes the set).
  final int ackEveryChunks;

  /// Called for every inbound `FILE_OFFER`; return false to reject (sends
  /// `FILE_CANCEL`). Null (default) auto-accepts everything.
  final bool Function(FileOffer offer, DeviceId from)? shouldAccept;

  /// Called once a received file's bytes are decrypted and SHA-256-verified.
  final void Function(ReceivedFile file)? onFileReceived;

  /// Reject an inbound `FILE_OFFER` whose (attacker-controlled) `offer.size`
  /// exceeds this many bytes — see [_onOffer]. Default 64 MiB.
  final int maxIncomingFileBytes;

  /// Reject an inbound `FILE_OFFER` if accepting it would leave more than
  /// this many concurrent, non-terminal incoming transfers live — see
  /// [_onOffer]. Default 16.
  final int maxConcurrentIncoming;

  DeviceId? _selfId;
  StreamSubscription<Packet>? _sub;
  StreamSubscription<DeviceId>? _peerSub;

  final Map<String, _OutgoingTransfer> _outgoing = {};
  final Map<String, _IncomingTransfer> _incoming = {};

  final _events = StreamController<TransferProgress>.broadcast();

  FileTransferService({
    required this.identity,
    required this.router,
    required this.contacts,
    CryptoBox? crypto,
    this.chunkSize = 400,
    this.ackEveryChunks = 4,
    this.shouldAccept,
    this.onFileReceived,
    this.maxIncomingFileBytes = 64 * 1024 * 1024,
    this.maxConcurrentIncoming = 16,
  }) : crypto = crypto ?? CryptoBox();

  /// Every progress/state update, for every transfer (both directions).
  Stream<TransferProgress> get events => _events.stream;

  Future<DeviceId> _self() async => _selfId ??= await identity.deviceId;

  Future<void> start() async {
    await _self();
    _sub = router.delivered.listen((p) {
      unawaited(_onDelivered(p));
    });
    _peerSub = router.peerConnected.listen((peer) {
      unawaited(_onPeerConnected(peer));
    });
  }

  Future<void> stop() async {
    await _sub?.cancel();
    await _peerSub?.cancel();
    _sub = null;
    _peerSub = null;
  }

  /// Current snapshot for [fileId], or null if unknown.
  TransferProgress? progressOf(Uint8List fileId) {
    final key = _hex(fileId);
    return _outgoing[key]?.progress() ?? _incoming[key]?.progress();
  }

  /// Whether there is a non-terminal transfer (either direction) with [peer].
  /// Wired into `MeshRouter` (see `providers.dart`) as the gate for exempting
  /// inbound file-transfer packets from the per-peer rate limit: only a peer
  /// we are actively transferring with earns the exemption, so a stranger who
  /// merely knows a contact's DeviceId cannot use file-typed packets to force
  /// signature verifies (F7a hardening).
  bool hasActiveTransferWith(DeviceId peer) {
    for (final t in _outgoing.values) {
      if (t.to == peer && !_isTerminal(t.state)) return true;
    }
    for (final t in _incoming.values) {
      if (t.from == peer && !_isTerminal(t.state)) return true;
    }
    return false;
  }

  /// The decrypted, SHA-256-verified bytes of a completed INCOMING transfer,
  /// or null if unknown/not yet complete.
  ///
  /// Also null once the transfer's plaintext buffer has been released after
  /// completion (see class doc "Resource caps / buffer release" and
  /// [_finishIncoming]) — by the time [onFileReceived] fires the bytes are
  /// already handed to the caller (and, in production, persisted to disk +
  /// DB by the composition root), so nothing depends on this in-memory copy
  /// surviving past that point. Callers that need the bytes must capture
  /// them from [onFileReceived] (or persist them there); don't rely on this
  /// getter after a transfer has gone terminal.
  Uint8List? receivedBytes(Uint8List fileId) =>
      _incoming[_hex(fileId)]?.plaintext;

  /// Aborts a transfer (either direction) and notifies the peer via
  /// `FILE_CANCEL`. No-op if [fileId] is unknown or already terminal.
  Future<void> cancelTransfer(Uint8List fileId) async {
    final key = _hex(fileId);
    final out = _outgoing[key];
    if (out != null && !_isTerminal(out.state)) {
      out.state = TransferState.cancelled;
      _emit(out.progress());
      await router.sendPacket(
        type: PacketType.fileCancel,
        recipient: out.to,
        payload: encodeCancel(
            FileCancel(fileId: fileId, reason: FileCancelReason.userCancelled)),
      );
      _releaseOutgoing(out);
      return;
    }
    final inc = _incoming[key];
    if (inc != null && !_isTerminal(inc.state)) {
      inc.state = TransferState.cancelled;
      _emit(inc.progress());
      await router.sendPacket(
        type: PacketType.fileCancel,
        recipient: inc.from,
        payload: encodeCancel(
            FileCancel(fileId: fileId, reason: FileCancelReason.userCancelled)),
      );
      _releaseIncoming(inc);
    }
  }

  /// Encrypts [bytes] for [to] (encrypt-then-chunk, see class doc), sends
  /// `FILE_OFFER`, and returns a [TransferHandle] tracking progress.
  ///
  /// If [to]'s X25519 key isn't known (no verified ANNOUNCE seen yet), the
  /// transfer is marked `failed` immediately and nothing is sent — no
  /// plaintext fallback, matching `ChatService.sendDm`'s posture.
  Future<TransferHandle> sendFile({
    required DeviceId to,
    required String name,
    required String mime,
    required Uint8List bytes,
    bool viewOnce = false,
  }) async {
    final selfId = await _self();
    final fileId = newFileId();
    final plainSha = await sha256Of(bytes);

    final recipientX25519 = contacts.x25519For(to);
    if (recipientX25519 == null) {
      final transfer = _OutgoingTransfer(
        fileId: fileId,
        to: to,
        name: name,
        mime: mime,
        totalBytes: bytes.length,
        sha256: plainSha,
        chunks: const [],
        viewOnce: viewOnce,
      )..state = TransferState.failed;
      _releaseOutgoing(transfer); // already terminal; keep the invariant
      _outgoing[_hex(fileId)] = transfer;
      _emit(transfer.progress());
      return _handleFor(fileId);
    }

    final aad = _fileAad(fileId: fileId, senderId: selfId, recipientId: to);
    final sealed = await crypto.encryptFor(
      recipientX25519PublicKey: recipientX25519,
      plaintext: bytes,
      aad: aad,
    );
    final chunks = splitIntoChunks(sealed, chunkSize);
    final transfer = _OutgoingTransfer(
      fileId: fileId,
      to: to,
      name: name,
      mime: mime,
      totalBytes: bytes.length,
      sha256: plainSha,
      chunks: chunks,
      viewOnce: viewOnce,
    );
    _outgoing[_hex(fileId)] = transfer;
    _emit(transfer.progress());

    await _sendOffer(transfer);

    return _handleFor(fileId);
  }

  /// Encrypts [bytes] for [to] and returns the sealed ciphertext without
  /// starting a BLE transfer. Used by the Wi-Fi HTTP path to serve the same
  /// CryptoBox-sealed blob over HTTP.
  ///
  /// Throws if [to]'s X25519 key isn't known.
  Future<SealedFile> sealFile({
    required DeviceId to,
    required Uint8List bytes,
  }) async {
    final selfId = await _self();
    final fileId = newFileId();
    final plainSha = await sha256Of(bytes);

    final recipientX25519 = contacts.x25519For(to);
    if (recipientX25519 == null) {
      throw StateError('X25519 key not known for $to');
    }

    final aad = _fileAad(fileId: fileId, senderId: selfId, recipientId: to);
    final sealed = await crypto.encryptFor(
      recipientX25519PublicKey: recipientX25519,
      plaintext: bytes,
      aad: aad,
    );

    return SealedFile(
      fileId: fileId,
      sealed: sealed,
      plaintextSize: bytes.length,
      sha256: plainSha,
    );
  }

  /// Decrypts and delivers a sealed blob received over HTTP (F6 Wi-Fi path).
  /// Runs the same CryptoBox decrypt → SHA-256 verify → onFileReceived
  /// pipeline as the BLE path's `_finishIncoming`: [expectedSha256] is the
  /// offer's declared plaintext hash and, when it is non-zero, must match the
  /// decrypted bytes. A zeroed hash means the offer carried no sha (view-once
  /// — see `_sendOffer`), so the check is skipped, exactly as the BLE path
  /// does. The AEAD MAC already authenticates that the ciphertext decrypts to
  /// what the sender sealed; this additionally catches a sender that
  /// mis-declared the hash.
  ///
  /// Returns the decrypted plaintext on success, or throws on any failure
  /// (decrypt, integrity mismatch, etc.) so the caller can send a NACK.
  Future<Uint8List> ingestSealedBlob({
    required Uint8List fileId,
    required DeviceId from,
    required String name,
    required String mime,
    required Uint8List sealed,
    required bool viewOnce,
    Uint8List? expectedSha256,
  }) async {
    final selfId = await _self();
    final aad = _fileAad(
      fileId: fileId,
      senderId: from,
      recipientId: selfId,
    );

    final plaintext = await crypto.decrypt(
      myX25519KeyPair: identity.x25519KeyPair,
      box: sealed,
      aad: aad,
    );

    if (expectedSha256 != null && expectedSha256.any((b) => b != 0)) {
      final actualSha = await sha256Of(plaintext);
      if (!_bytesEqual(actualSha, expectedSha256)) {
        throw StateError('sha256 mismatch on HTTP-received file $name');
      }
    }

    onFileReceived?.call(ReceivedFile(
      fileId: fileId,
      from: from,
      name: name,
      mime: mime,
      bytes: plaintext,
      viewOnce: viewOnce,
    ));

    return plaintext;
  }

  TransferHandle _handleFor(Uint8List fileId) => TransferHandle(
        fileId: fileId,
        updates: events.where((p) => _hex(p.fileId) == _hex(fileId)),
        cancel: () => cancelTransfer(fileId),
      );

  Future<void> _onDelivered(Packet p) async {
    try {
      switch (p.type) {
        case PacketType.fileOffer:
          await _onOffer(p);
          break;
        case PacketType.fileAccept:
          await _onAccept(p);
          break;
        case PacketType.fileChunk:
          await _onChunk(p);
          break;
        case PacketType.fileAck:
          await _onAck(p);
          break;
        case PacketType.fileComplete:
          await _onComplete(p);
          break;
        case PacketType.fileCancel:
          await _onCancel(p);
          break;
        default:
          break; // announce/message/broadcast/delivered/fragment: not ours
      }
    } catch (e, st) {
      developer.log('FileTransferService: error handling delivered packet: $e',
          name: 'FileTransferService', error: e, stackTrace: st);
    }
  }

  // Resume relies on `MeshRouter.peerConnected` (see class doc "Resume") to
  // retry whichever side of the handshake/stream is stuck. Three distinct
  // stuck states are possible depending on exactly which frame was lost
  // right before the link dropped (P5 T2, P3 review I2):
  //  - sender still `offering` (its FILE_OFFER was lost, or its OFFER
  //    landed but the receiver's FILE_ACCEPT never came back) -> re-send
  //    FILE_OFFER. `_onOffer` already treats a re-received OFFER for a
  //    known, non-terminal `fileId` as a nudge (re-sends ACCEPT+ACK)
  //    instead of restarting the transfer, so this is safe even if the
  //    receiver already has the transfer and is the one who lost the ACK.
  //  - receiver still `accepted` (it auto-accepted and sent FILE_ACCEPT,
  //    but that ACCEPT was lost and no chunk has arrived yet, so the
  //    sender never left `offering`) -> re-send FILE_ACCEPT, in addition
  //    to the existing ACK nudge. `_onAccept` only acts on a FIRST accept
  //    (it guards on `state == offering`, then flips to `transferring`),
  //    so a redundant ACCEPT arriving after the sender is already
  //    `transferring` is a no-op there — never restarts a live transfer.
  //  - receiver/sender `transferring` (already covered pre-Task-2): resend
  //    missing chunks / current cumulative ACK, unchanged.
  Future<void> _onPeerConnected(DeviceId peer) async {
    for (final t in _outgoing.values) {
      if (t.to != peer) continue;
      if (t.state == TransferState.transferring) {
        unawaited(_sendMissingChunks(t));
      } else if (t.state == TransferState.offering) {
        unawaited(_sendOffer(t));
      }
    }
    for (final t in _incoming.values) {
      if (t.from != peer) continue;
      if (t.state == TransferState.transferring ||
          t.state == TransferState.accepted) {
        unawaited(_sendAck(t));
      }
      if (t.state == TransferState.accepted) {
        unawaited(_sendAccept(t));
      }
    }
  }

  Future<void> _onOffer(Packet p) async {
    final selfId = await _self();
    if (p.recipientId != selfId) return;
    final FileOffer offer;
    try {
      offer = decodeOffer(p.payload);
    } on PacketFormatException {
      return;
    } on ArgumentError {
      // A malformed OFFER — e.g. a `size` field with the top bit set, which
      // decodeOffer's getUint64 reinterprets as a negative int and which
      // trips FileOffer's own size>=0 validation. Drop it cleanly here rather
      // than letting the ArgumentError propagate to `_onDelivered`'s catch-all.
      // We can't send a targeted FILE_CANCEL — decode failed, so there's no
      // fileId to reference — and the cap check below would reject an absurd
      // size anyway once it's decodable.
      return;
    }
    final key = _hex(offer.fileId);
    final existing = _incoming[key];
    if (existing != null) {
      // Already known — never restart an in-progress (or finished) transfer
      // from a re-received OFFER. Just nudge the sender with our current
      // state (harmless if it's a genuine duplicate; helps if our earlier
      // ACCEPT/ACK was lost).
      if (existing.from != p.senderId) return;
      if (_isTerminal(existing.state)) return;
      await _sendAccept(existing);
      await _sendAck(existing);
      return;
    }

    if (shouldAccept != null && !shouldAccept!(offer, p.senderId)) {
      await router.sendPacket(
        type: PacketType.fileCancel,
        recipient: p.senderId,
        payload: encodeCancel(
            FileCancel(fileId: offer.fileId, reason: FileCancelReason.rejected)),
      );
      return;
    }

    // Resource caps (P5 hardening, P3 review I1): reject BEFORE allocating
    // anything for this transfer. `offer.size` is attacker-controlled — an
    // oversized value would otherwise flow straight into `totalChunks` below
    // and, from there, into a huge `FILE_ACK` bitmap allocation the first
    // time one is built. `maxConcurrentIncoming` bounds how many such
    // transfers (each holding a growing ciphertext map) can be live at once,
    // regardless of individual size. Mirrors the `shouldAccept` rejection
    // above: no `_IncomingTransfer` is created, so there is nothing for
    // `progressOf`/`receivedBytes` to ever report for this `fileId`.
    final liveIncoming =
        _incoming.values.where((t) => !_isTerminal(t.state)).length;
    if (offer.size > maxIncomingFileBytes ||
        liveIncoming >= maxConcurrentIncoming) {
      await router.sendPacket(
        type: PacketType.fileCancel,
        recipient: p.senderId,
        payload: encodeCancel(
            FileCancel(fileId: offer.fileId, reason: FileCancelReason.rejected)),
      );
      return;
    }

    // See class doc "Chunk size / totalChunks derivation": ciphertext length
    // is always plaintext size + CryptoBox's fixed 60-byte overhead.
    final cipherLength = offer.size + CryptoBox.minBoxLength;
    final totalChunks = chunkCountFor(cipherLength, chunkSize);
    final transfer = _IncomingTransfer(
      fileId: offer.fileId,
      from: p.senderId,
      name: offer.name,
      mime: offer.mime,
      totalBytes: offer.size,
      sha256: offer.sha256,
      totalChunks: totalChunks,
      viewOnce: offer.viewOnce,
    );
    _incoming[key] = transfer;
    _emit(transfer.progress());
    await _sendAccept(transfer);
  }

  Future<void> _onAccept(Packet p) async {
    final FileAccept accept;
    try {
      accept = decodeAccept(p.payload);
    } on PacketFormatException {
      return;
    }
    final transfer = _outgoing[_hex(accept.fileId)];
    if (transfer == null) return;
    if (transfer.to != p.senderId) return;
    if (transfer.state != TransferState.offering) return; // dup/late accept
    transfer.state = TransferState.transferring;
    _emit(transfer.progress());
    await _sendMissingChunks(transfer);
  }

  // `_onAck` calls this on every incomplete ACK, and B may ack every few
  // chunks (see `ackEveryChunks`) — so a fresh ACK can arrive (and this can
  // be re-entered) while an earlier call's loop is still mid-flight (each
  // `sendPacket` awaits real signing work). Without `_sending`, overlapping
  // calls would each independently re-scan "everything not yet in
  // `ackedSeqs`" and re-send chunks the OTHER in-flight call already has
  // queued, amplifying traffic well past what a modest transfer needs and
  // exhausting MeshRouter's per-peer burst budget. One call in flight per
  // transfer is enough: it re-reads the live `ackedSeqs` on every loop
  // iteration, so newly-acked chunks (from an ack that arrives mid-loop)
  // are naturally skipped without needing a second overlapping pass.
  Future<void> _sendMissingChunks(_OutgoingTransfer transfer) async {
    if (transfer.state != TransferState.transferring) return;
    if (transfer.sendingChunks) return;
    // Invariant: `chunks` is non-null exactly while the transfer is
    // non-terminal (see `_releaseOutgoing`); the state check above already
    // guarantees that here, but guard defensively rather than force-unwrap.
    final chunks = transfer.chunks;
    if (chunks == null) return;
    transfer.sendingChunks = true;
    try {
      for (var seq = 0; seq < chunks.length; seq++) {
        if (transfer.ackedSeqs.contains(seq)) continue;
        if (transfer.state != TransferState.transferring) break;
        await router.sendPacket(
          type: PacketType.fileChunk,
          recipient: transfer.to,
          payload: encodeChunk(
              FileChunk(fileId: transfer.fileId, seq: seq, bytes: chunks[seq])),
        );
      }
    } finally {
      transfer.sendingChunks = false;
    }
  }

  Future<void> _onAck(Packet p) async {
    final FileAck ack;
    try {
      ack = decodeAck(p.payload);
    } on PacketFormatException {
      return;
    }
    final transfer = _outgoing[_hex(ack.fileId)];
    if (transfer == null) return;
    if (transfer.to != p.senderId) return;
    if (_isTerminal(transfer.state)) return;
    // Invariant: non-null while non-terminal (see `_releaseOutgoing`); the
    // `_isTerminal` check above guarantees that here.
    final chunks = transfer.chunks!;
    if (ack.totalChunks != chunks.length) return; // stale/mismatched

    final receivedSeqs = receivedFromBitmap(ack.bitmap, ack.totalChunks);
    transfer.ackedSeqs = receivedSeqs;
    transfer.bytesTransferred = chunks.isEmpty
        ? transfer.totalBytes
        : (transfer.totalBytes * receivedSeqs.length) ~/ chunks.length;
    _emit(transfer.progress());

    if (receivedSeqs.length == chunks.length) {
      transfer.state = TransferState.complete;
      transfer.bytesTransferred = transfer.totalBytes;
      _emit(transfer.progress());
      await router.sendPacket(
        type: PacketType.fileComplete,
        recipient: transfer.to,
        payload: encodeComplete(FileComplete(transfer.fileId)),
      );
      _releaseOutgoing(transfer);
    } else {
      await _sendMissingChunks(transfer);
    }
  }

  Future<void> _onChunk(Packet p) async {
    final FileChunk chunk;
    try {
      chunk = decodeChunk(p.payload);
    } on PacketFormatException {
      return;
    }
    final transfer = _incoming[_hex(chunk.fileId)];
    if (transfer == null) return; // no offer seen (or unknown fileId)
    if (transfer.from != p.senderId) return;
    if (_isTerminal(transfer.state)) return;
    if (chunk.seq < 0 || chunk.seq >= transfer.totalChunks) return;

    final isNew = !transfer.chunksBySeq.containsKey(chunk.seq);
    transfer.chunksBySeq[chunk.seq] = chunk.bytes;
    if (transfer.state == TransferState.accepted) {
      transfer.state = TransferState.transferring;
    }
    if (isNew) transfer.chunksSinceAck++;
    transfer.bytesTransferred = transfer.totalChunks == 0
        ? transfer.totalBytes
        : (transfer.totalBytes * transfer.chunksBySeq.length) ~/
            transfer.totalChunks;
    _emit(transfer.progress());

    final allReceived = transfer.chunksBySeq.length == transfer.totalChunks;
    if (allReceived || transfer.chunksSinceAck >= ackEveryChunks) {
      transfer.chunksSinceAck = 0;
      await _sendAck(transfer);
    }
    if (allReceived) {
      await _finishIncoming(transfer);
    }
  }

  Future<void> _sendAck(_IncomingTransfer transfer) async {
    final bitmap = bitmapFromReceived(
        transfer.chunksBySeq.keys.toSet(), transfer.totalChunks);
    await router.sendPacket(
      type: PacketType.fileAck,
      recipient: transfer.from,
      payload: encodeAck(FileAck(
        fileId: transfer.fileId,
        totalChunks: transfer.totalChunks,
        bitmap: bitmap,
      )),
    );
  }

  /// Sends (or, on reconnect, re-sends — see [_onPeerConnected]) this
  /// transfer's `FILE_OFFER`. A re-received OFFER for an already-known,
  /// non-terminal `fileId` is a no-op restart-wise on the receiving end
  /// (see [_onOffer]'s `existing != null` branch), so calling this again
  /// mid-transfer is safe.
  Future<void> _sendOffer(_OutgoingTransfer transfer) async {
    // View-once offers NEVER carry the plaintext sha256 on the wire: a
    // flooded cleartext content hash is a durable fingerprint that would
    // survive local "deletion" (anyone who saw the OFFER can still recognize
    // the same bytes elsewhere), defeating the entire point of view-once.
    // The receiver doesn't need it either — `CryptoBox`'s AEAD MAC already
    // authenticates the decrypted plaintext (see `_finishIncoming`'s
    // viewOnce skip below), so 32 zero bytes stand in for the real hash.
    await router.sendPacket(
      type: PacketType.fileOffer,
      recipient: transfer.to,
      payload: encodeOffer(FileOffer(
        fileId: transfer.fileId,
        name: transfer.name,
        mime: transfer.mime,
        size: transfer.totalBytes,
        sha256: transfer.viewOnce ? Uint8List(32) : transfer.sha256,
        viewOnce: transfer.viewOnce,
      )),
    );
  }

  Future<void> _sendAccept(_IncomingTransfer transfer) async {
    await router.sendPacket(
      type: PacketType.fileAccept,
      recipient: transfer.from,
      payload: encodeAccept(FileAccept(transfer.fileId)),
    );
  }

  // Duplicate/redundant chunk deliveries (e.g. from a resend that arrives
  // after we'd already collected everything) can each independently observe
  // "all chunks present" before any one of them has finished the (async,
  // real-crypto) decrypt+verify below — guard against running that more
  // than once concurrently for the same transfer.
  Future<void> _finishIncoming(_IncomingTransfer transfer) async {
    if (transfer.finishing) return;
    transfer.finishing = true;
    final selfId = await _self();
    final ciphertext = reassemble(transfer.chunksBySeq, transfer.totalChunks);
    final aad = _fileAad(
      fileId: transfer.fileId,
      senderId: transfer.from,
      recipientId: selfId,
    );

    Uint8List plaintext;
    try {
      plaintext = await crypto.decrypt(
        myX25519KeyPair: identity.x25519KeyPair,
        box: ciphertext,
        aad: aad,
      );
    } on SecretBoxAuthenticationError {
      await _failIntegrity(transfer);
      return;
    } on ArgumentError {
      // Malformed box (e.g. shorter than CryptoBox.minBoxLength) — same
      // "can't trust these bytes" outcome as a failed AEAD tag.
      await _failIntegrity(transfer);
      return;
    }

    // View-once offers carry a zeroed sha256 (see `_sendOffer`), not the
    // real plaintext hash, so there is nothing meaningful to compare here —
    // and nothing needed: `crypto.decrypt` above already authenticated
    // `plaintext` via the AEAD MAC, which is a stronger, tamper-evident
    // guarantee than a sha256 the sender could have gotten wrong anyway.
    if (!transfer.viewOnce) {
      final actualSha = await sha256Of(plaintext);
      if (!_bytesEqual(actualSha, transfer.sha256)) {
        await _failIntegrity(transfer);
        return;
      }
    }

    transfer.plaintext = plaintext;
    transfer.state = TransferState.complete;
    transfer.bytesTransferred = transfer.totalBytes;
    _emit(transfer.progress());
    onFileReceived?.call(ReceivedFile(
      fileId: transfer.fileId,
      from: transfer.from,
      name: transfer.name,
      mime: transfer.mime,
      bytes: plaintext,
      viewOnce: transfer.viewOnce,
    ));
    // Bytes are surfaced (and, in production, persisted to disk + DB by the
    // composition root) via the callback above — release the in-memory
    // copies now rather than holding them for the app's lifetime. See
    // `receivedBytes` doc.
    _releaseIncoming(transfer);
  }

  Future<void> _failIntegrity(_IncomingTransfer transfer) async {
    transfer.state = TransferState.failed;
    _emit(transfer.progress());
    await router.sendPacket(
      type: PacketType.fileCancel,
      recipient: transfer.from,
      payload: encodeCancel(FileCancel(
          fileId: transfer.fileId, reason: FileCancelReason.integrityFailure)),
    );
    _releaseIncoming(transfer);
  }

  Future<void> _onComplete(Packet p) async {
    final FileComplete complete;
    try {
      complete = decodeComplete(p.payload);
    } on PacketFormatException {
      return;
    }
    final inc = _incoming[_hex(complete.fileId)];
    // Informational only: the receiver already determines its own
    // completion from its own verified bitmap + decrypt (see
    // `_finishIncoming`) — a bare FILE_COMPLETE never fabricates completion
    // by itself. Nothing else to do here; kept for protocol symmetry and
    // as a hook for a future "sender confirms" UI affordance.
    if (inc == null || inc.from != p.senderId) return;
  }

  Future<void> _onCancel(Packet p) async {
    final FileCancel cancel;
    try {
      cancel = decodeCancel(p.payload);
    } on PacketFormatException {
      return;
    }
    final key = _hex(cancel.fileId);
    final terminal = (cancel.reason == FileCancelReason.integrityFailure ||
            cancel.reason == FileCancelReason.rejected)
        ? TransferState.failed
        : TransferState.cancelled;

    final out = _outgoing[key];
    if (out != null && out.to == p.senderId && !_isTerminal(out.state)) {
      out.state = terminal;
      _emit(out.progress());
      _releaseOutgoing(out);
    }
    final inc = _incoming[key];
    if (inc != null && inc.from == p.senderId && !_isTerminal(inc.state)) {
      inc.state = terminal;
      _emit(inc.progress());
      _releaseIncoming(inc);
    }
  }

  /// Releases the large ciphertext-chunk buffer of a now-terminal outgoing
  /// transfer, keeping only its small terminal [TransferProgress] fields.
  static void _releaseOutgoing(_OutgoingTransfer t) {
    t.chunks = null;
  }

  /// Releases the large ciphertext-chunk map (and decrypted plaintext, if
  /// any) of a now-terminal incoming transfer, keeping only its small
  /// terminal [TransferProgress] fields.
  static void _releaseIncoming(_IncomingTransfer t) {
    t.chunksBySeq.clear();
    t.plaintext = null;
  }

  void _emit(TransferProgress p) {
    if (!_events.isClosed) _events.add(p);
  }

  /// Transfer-level AAD (see class doc "AAD"):
  /// `fileId(16) ‖ senderId(DeviceId.length) ‖ recipientId(DeviceId.length)`.
  Uint8List _fileAad({
    required Uint8List fileId,
    required DeviceId senderId,
    required DeviceId recipientId,
  }) {
    return (BytesBuilder()
          ..add(fileId)
          ..add(senderId.bytes)
          ..add(recipientId.bytes))
        .toBytes();
  }

  static bool _isTerminal(TransferState s) =>
      s == TransferState.complete ||
      s == TransferState.failed ||
      s == TransferState.cancelled;

  static bool _bytesEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static String _hex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Reason bytes for `FILE_CANCEL.reason` as used by [FileTransferService]
/// (the codec's `reason` field is a generic optional byte; these are just
/// this service's own agreed values so both ends interpret a cancel the
/// same way).
class FileCancelReason {
  static const int userCancelled = 0;
  static const int integrityFailure = 1;
  static const int rejected = 2;
}

enum TransferDirection { outgoing, incoming }

enum TransferState { offering, accepted, transferring, complete, failed, cancelled }

/// A snapshot of one transfer's progress, emitted on [FileTransferService.events].
class TransferProgress {
  final Uint8List fileId;
  final TransferDirection direction;
  final TransferState state;
  final String name;
  final String mime;
  final int totalBytes; // plaintext size
  final int bytesTransferred; // plaintext-equivalent bytes confirmed
  final bool viewOnce;

  const TransferProgress({
    required this.fileId,
    required this.direction,
    required this.state,
    required this.name,
    required this.mime,
    required this.totalBytes,
    required this.bytesTransferred,
    this.viewOnce = false,
  });

  @override
  String toString() =>
      'TransferProgress(${FileTransferService._hex(fileId)}, $direction, '
      '$state, $bytesTransferred/$totalBytes)';
}

/// A fully received, decrypted, SHA-256-verified incoming file.
class ReceivedFile {
  final Uint8List fileId;
  final DeviceId from;
  final String name;
  final String mime;
  final Uint8List bytes;
  final bool viewOnce;

  const ReceivedFile({
    required this.fileId,
    required this.from,
    required this.name,
    required this.mime,
    required this.bytes,
    this.viewOnce = false,
  });
}

/// Returned by [FileTransferService.sendFile]: the transfer's id, a filtered
/// view of [FileTransferService.events] for just this transfer, and a way
/// to cancel it.
class TransferHandle {
  final Uint8List fileId;
  final Stream<TransferProgress> updates;
  final Future<void> Function() _cancel;

  TransferHandle({
    required this.fileId,
    required this.updates,
    required Future<void> Function() cancel,
  }) : _cancel = cancel;

  Future<void> cancel() => _cancel();
}

class _OutgoingTransfer {
  final Uint8List fileId;
  final DeviceId to;
  final String name;
  final String mime;
  final int totalBytes;
  final Uint8List sha256;
  final bool viewOnce;
  // Nulled once terminal (see `FileTransferService._releaseOutgoing`) —
  // non-null iff `state` is non-terminal.
  List<Uint8List>? chunks;

  Set<int> ackedSeqs = {};
  TransferState state = TransferState.offering;
  int bytesTransferred = 0;
  // Guards against overlapping `_sendMissingChunks` calls (see that
  // method's doc) — a fresh ACK can arrive and re-trigger this while an
  // earlier call is still mid-loop.
  bool sendingChunks = false;

  _OutgoingTransfer({
    required this.fileId,
    required this.to,
    required this.name,
    required this.mime,
    required this.totalBytes,
    required this.sha256,
    required this.chunks,
    this.viewOnce = false,
  });

  TransferProgress progress() => TransferProgress(
        fileId: fileId,
        direction: TransferDirection.outgoing,
        state: state,
        name: name,
        mime: mime,
        totalBytes: totalBytes,
        bytesTransferred: bytesTransferred,
        viewOnce: viewOnce,
      );
}

class _IncomingTransfer {
  final Uint8List fileId;
  final DeviceId from;
  final String name;
  final String mime;
  final int totalBytes;
  final Uint8List sha256;
  final int totalChunks;
  final bool viewOnce;

  final Map<int, Uint8List> chunksBySeq = {};
  int chunksSinceAck = 0;
  TransferState state = TransferState.accepted;
  int bytesTransferred = 0;
  Uint8List? plaintext;
  // Guards against overlapping `_finishIncoming` calls (see that method's
  // doc) — duplicate/redundant chunk deliveries can each independently
  // observe "all chunks present".
  bool finishing = false;

  _IncomingTransfer({
    required this.fileId,
    required this.from,
    required this.name,
    required this.mime,
    required this.totalBytes,
    required this.sha256,
    required this.totalChunks,
    this.viewOnce = false,
  });

  TransferProgress progress() => TransferProgress(
        fileId: fileId,
        direction: TransferDirection.incoming,
        state: state,
        name: name,
        mime: mime,
        totalBytes: totalBytes,
        bytesTransferred: bytesTransferred,
        viewOnce: viewOnce,
      );
}

/// The result of [FileTransferService.sealFile]: a CryptoBox-sealed ciphertext
/// blob ready to serve over HTTP, plus its metadata for the HTTP offer signal.
class SealedFile {
  final Uint8List fileId;
  final Uint8List sealed;
  final int plaintextSize;
  final Uint8List sha256;

  const SealedFile({
    required this.fileId,
    required this.sealed,
    required this.plaintextSize,
    required this.sha256,
  });
}
