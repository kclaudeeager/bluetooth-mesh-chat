import 'dart:async';
import 'dart:typed_data';

import '../identity/device_id.dart';
import '../identity/identity.dart';
import '../protocol/announce_payload.dart';
import '../protocol/fragmenter.dart';
import '../protocol/packet.dart';
import '../protocol/packet_builder.dart';
import '../protocol/packet_codec.dart';
import '../transport/transport.dart';
import 'contact_store.dart';
import 'dedup_cache.dart';
import 'forward_queue.dart';
import 'token_bucket.dart';

/// Flooding mesh router (spec §8): verify → dedup → deliver → relay.
class MeshRouter {
  final Identity identity;
  final Transport transport;
  final ContactStore _contacts;
  final DedupCache _dedup;
  final ForwardQueue _forwardQueue;
  final int maxTtl;
  final Duration timestampWindow;
  final DateTime Function() _clock;

  late final PacketBuilder _builder;
  static const _codec = PacketCodec();
  final LinkFramer _framer = LinkFramer();
  late final Reassembler _reassembler;

  /// Optional gate for the inbound file-transfer rate-limit exemption (F7a):
  /// returns whether we have an active transfer with the given sender. When
  /// null (e.g. in tests, or before `FileTransferService` is wired), the
  /// exemption falls back to "any known contact". Set by the composition root
  /// (see `providers.dart`) to `FileTransferService.hasActiveTransferWith`.
  bool Function(DeviceId sender)? hasActiveFileTransfer;

  final Map<PeerId, DeviceId> _directPeers = {};
  final Map<PeerId, TokenBucket> _buckets = {};
  final _delivered = StreamController<Packet>.broadcast();
  // Additive (Phase 3/Task 3): a precise "this DeviceId is now a direct peer"
  // signal, fired exactly when `_directPeers` learns/reconfirms the mapping
  // (initial connect AND every reconnect — not just first contact). Nothing
  // in Phase 1/2 subscribes to it or gates behavior on it; it exists because
  // `FileTransferService` (which only holds a `MeshRouter`, not the raw
  // `Transport`) needs a reconnect trigger to resume a stalled transfer, and
  // `Transport.peerEvents` alone isn't enough — it fires on the raw link
  // before the ANNOUNCE round-trip resolves *which* DeviceId is on the other
  // end, and app code (see `lib/app/providers.dart`'s `nearbyStateProvider`)
  // already works around that gap by re-sampling `directPeers`, which this
  // stream makes exact instead of best-effort for callers that need it.
  final _peerConnected = StreamController<DeviceId>.broadcast();

  DeviceId? _selfId;
  StreamSubscription<InboundFrame>? _inboundSub;
  StreamSubscription<PeerEvent>? _peerSub;

  MeshRouter({
    required this.identity,
    required this.transport,
    required ContactStore contacts,
    this.maxTtl = 7,
    DedupCache? dedup,
    ForwardQueue? forwardQueue,
    DateTime Function()? clock,
    int Function()? epochClock,
    this.timestampWindow = const Duration(minutes: 15),
  })  : _contacts = contacts,
        // Dedup must outlast the forward queue (24h) so a stored DM, which
        // bypasses the freshness window, still can't be replayed after
        // delivery.
        _dedup = dedup ?? DedupCache(expiry: const Duration(hours: 24)),
        _forwardQueue = forwardQueue ?? InMemoryForwardQueue(),
        _clock = clock ?? DateTime.now {
    _builder = PacketBuilder(identity, maxTtl: maxTtl, clock: epochClock);
    _reassembler = Reassembler(clock: clock);
  }

  Stream<Packet> get delivered => _delivered.stream;
  Map<PeerId, DeviceId> get directPeers => Map.unmodifiable(_directPeers);
  ContactStore get contactsView => _contacts;

  /// Fires the [DeviceId] of a direct peer each time this router learns (or
  /// re-learns, e.g. after a reconnect) that it sits on the other end of a
  /// live link — i.e. every time `_directPeers` is (re)set in
  /// [_handleAnnounce], not just on first contact. See the field doc above.
  Stream<DeviceId> get peerConnected => _peerConnected.stream;

  Future<void> start() async {
    _selfId = await identity.deviceId;
    await transport.start();
    _inboundSub = transport.inbound.listen(_onFrame);
    _peerSub = transport.peerEvents.listen((e) {
      if (e.connected) {
        unawaited(announce(to: e.peer));
      } else {
        _directPeers.remove(e.peer);
        _buckets.remove(e.peer);
      }
    });
  }

  Future<void> stop() async {
    await _inboundSub?.cancel();
    await _peerSub?.cancel();
    await transport.stop();
    await _delivered.close();
    await _peerConnected.close();
  }

  Future<Packet> sendPacket({
    required PacketType type,
    required DeviceId recipient,
    required Uint8List payload,
    int flags = 0,
    // Additive: lets a caller (ChatService) pin the messageId/timestamp it
    // already computed the CryptoBox AAD over, so the packet this method
    // actually builds and sends matches that AAD exactly. Null (the
    // default) preserves Phase 1 behavior — generate both here.
    Uint8List? messageId,
    int? timestamp,
  }) async {
    // DMs are store-and-forward-eligible: mark them so a recipient still
    // accepts them when flushed from a queue long after they were sent (the
    // ±freshness window would otherwise drop them). Set before signing, so a
    // relay cannot forge it. Replay stays bounded by the dedup cache, whose
    // expiry is >= the forward-queue expiry.
    if (type == PacketType.message) {
      flags |= PacketFlags.storedForward;
    }
    final p = await _builder.build(
        type: type,
        recipient: recipient,
        payload: payload,
        flags: flags,
        messageId: messageId,
        timestamp: timestamp);
    _dedup.checkAndAdd(p.messageId); // never re-process own packet
    await _fanOut(_codec.encode(p));
    _maybeStore(p);
    return p;
  }

  /// Ephemeral, fire-and-forget send restricted to the single live direct
  /// link bound to [recipient] (a reverse lookup of `_directPeers`): built
  /// with ttl 1 and flags 0, registered in the dedup cache, and dispatched
  /// via `_sendTo` ONLY — never `_fanOut` (no relaying by us) and never
  /// `_maybeStore` (no store-and-forward queueing). [recipient] not
  /// currently a direct peer -> returns `false` immediately: silent drop,
  /// no queue, no retry.
  ///
  /// All transport errors encountered while sending are swallowed, and this
  /// still returns `true`: the packet was genuinely dispatched, and for an
  /// ephemeral, high-frequency signal (e.g. a typing indicator) losing it
  /// in flight is an acceptable, silent outcome — the return value is
  /// "was this attempted on a live link", not a delivery receipt.
  ///
  /// [type] must not be [PacketType.message]: DMs need [sendPacket]'s
  /// store-and-forward path. That misuse throws [ArgumentError] — a real,
  /// always-on throw (not an `assert`, which compiles out of release
  /// builds) — synchronously, before any async work begins.
  Future<bool> sendDirectEphemeral({
    required PacketType type,
    required DeviceId recipient,
    required Uint8List payload,
  }) {
    if (type == PacketType.message) {
      throw ArgumentError.value(
        type,
        'type',
        'sendDirectEphemeral must not be used for PacketType.message; '
            'use sendPacket for store-and-forward-eligible DMs',
      );
    }
    return _sendDirectEphemeral(
        type: type, recipient: recipient, payload: payload);
  }

  Future<bool> _sendDirectEphemeral({
    required PacketType type,
    required DeviceId recipient,
    required Uint8List payload,
  }) async {
    PeerId? link;
    for (final entry in _directPeers.entries) {
      if (entry.value == recipient) {
        link = entry.key;
        break;
      }
    }
    if (link == null) return false;
    final p = await _builder.build(
      type: type,
      recipient: recipient,
      payload: payload,
      flags: 0,
      ttl: 1,
    );
    _dedup.checkAndAdd(p.messageId); // never re-process own packet
    try {
      await _sendTo(link, _codec.encode(p));
    } catch (_) {
      // Ephemeral: any transport failure in flight is an acceptable, silent
      // loss (see doc comment above) — do not surface it to the caller.
    }
    return true;
  }

  Future<void> announce({PeerId? to}) async {
    final payload = AnnouncePayload(
      ed25519PublicKey: await identity.ed25519PublicBytes,
      x25519PublicKey: await identity.x25519PublicBytes,
      displayName: identity.displayName,
    );
    final p = await _builder.build(
      type: PacketType.announce,
      recipient: DeviceId.broadcast,
      payload: payload.encode(),
    );
    _dedup.checkAndAdd(p.messageId);
    final bytes = _codec.encode(p);
    if (to != null) {
      await _sendTo(to, bytes);
    } else {
      await _fanOut(bytes);
    }
  }

  Future<void> _onFrame(InboundFrame f) async {
    // Reassemble BEFORE rate-limiting: a large payload (e.g. a file chunk)
    // fragments into many link frames, and continuation fragments of a
    // single in-progress packet must not each cost a token — only a
    // completed, reassembled packet is charged (one token per logical
    // packet, whatever it fragmented into). This is what makes fragmented
    // transfers survive the burst limit; DoS protection against a flood of
    // fragments that never complete is instead bounded by the Reassembler's
    // own concurrent-partials / buffered-bytes caps (see fragmenter.dart).
    Uint8List? full;
    try {
      full = _reassembler.accept(f.from, f.bytes);
    } on PacketFormatException {
      return;
    }
    if (full == null) return;

    Packet p;
    try {
      p = _codec.decode(full);
    } on PacketFormatException {
      return;
    }
    if (p.senderId == _selfId) return; // own echo

    // Per-peer inbound rate limit (spec §7 abuse resistance). Exempt
    // file-transfer packets addressed to me from a peer I am actively
    // transferring with: an accepted transfer legitimately bursts many chunks
    // past the per-peer burst budget, and dropping even one chunk stalls the
    // whole transfer (there is no in-session re-request without a reconnect/
    // ACK nudge). This is exactly the F7a bug — a concurrent DM stole a token
    // and knocked a chunk out of an in-flight transfer, so "sending a message
    // stops the media." DoS stays bounded: the exemption requires the packet
    // be addressed to me, the sender be a known contact, AND (when the gate is
    // wired) that we actually have an active transfer with them — so a stranger
    // who merely knows a contact's DeviceId cannot use file-typed packets to
    // force signature verifies. The Ed25519 signature is still verified below
    // before anything is delivered; transfer size/concurrency + reassembly caps
    // bound memory. Unknown senders and relayed traffic get no exemption.
    final forMe = p.recipientId == _selfId;
    final exemptFromRateLimit = forMe &&
        _isFileTransferType(p.type) &&
        _contacts.ed25519For(p.senderId) != null &&
        (hasActiveFileTransfer == null || hasActiveFileTransfer!(p.senderId));
    if (!exemptFromRateLimit) {
      final bucket = _buckets.putIfAbsent(
          f.from, () => TokenBucket(clock: _clock));
      if (!bucket.allow()) return; // drop the whole reassembled packet
    }
    if (_dedup.checkAndAdd(p.messageId)) return; // duplicate
    if (!_timestampSane(p)) return;

    if (p.type == PacketType.announce) {
      final ok = await _handleAnnounce(p, f.from);
      if (ok) await _maybeRelay(p, f.from);
      return;
    }

    final senderKey = _contacts.ed25519For(p.senderId);
    final verified =
        senderKey != null && await _builder.verifyPacket(p, senderKey);
    if (senderKey != null && !verified) return; // known sender, bad sig

    if (verified && (forMe || p.isBroadcast)) {
      _delivered.add(p);
    }
    if (!forMe) {
      await _maybeRelay(p, f.from); // unknown-sender packets relay too (§8)
      _maybeStore(p);
    }
  }

  /// The file-transfer packet types (offer/accept/chunk/ack/complete/cancel).
  /// These are exempt from the inbound per-peer rate limit when addressed to
  /// us by a known contact — see `_onFrame`'s exemption rationale (F7a).
  static bool _isFileTransferType(PacketType t) =>
      t == PacketType.fileOffer ||
      t == PacketType.fileAccept ||
      t == PacketType.fileChunk ||
      t == PacketType.fileAck ||
      t == PacketType.fileComplete ||
      t == PacketType.fileCancel;

  Future<bool> _handleAnnounce(Packet p, PeerId from) async {
    final AnnouncePayload payload;
    try {
      payload = AnnouncePayload.decode(p.payload);
    } on PacketFormatException {
      return false;
    }
    if (!await payload.matchesSender(p.senderId)) return false;
    if (!await _builder.verifyPacket(p, payload.ed25519PublicKey)) {
      return false;
    }
    final isFirstContact = _contacts.byId(p.senderId) == null;
    _contacts.upsertFromAnnounce(p.senderId, payload);

    // Direct-peer binding is keyed to the TRANSPORT link identity (`from`),
    // never `p.ttl`: ttl is unsigned (see `PacketCodec.signingBytes` — relays
    // may decrement it) so any on-path relay can reset it to `maxTtl` before
    // forwarding someone else's announce, forging a "this sender is one hop
    // away" claim. Instead, whichever verified DeviceId FIRST proves itself
    // on a given link (its own announce arriving over that live connection)
    // owns that link's direct-peer slot for the connection's lifetime
    // (`start()`'s peerEvents listener clears it on disconnect, letting a
    // genuine reconnect re-bind cleanly). A later announce on the SAME link
    // claiming a DIFFERENT senderId is necessarily relayed/multi-hop traffic
    // — or a re-inflation attempt — and must not reassign who's on the
    // other end; contacts still learned it above, so signature
    // verification and relaying keep working for it either way.
    // Additive liveness gate: only bind when this announce carries the
    // full maxTtl, i.e. it was built fresh by its own sender (PacketBuilder
    // defaults ttl to maxTtl) rather than having traveled through at least
    // one relay (every relay hop decrements ttl in `_maybeRelay`). A
    // relayed announce can therefore no longer steal an UNBOUND link slot
    // from the true neighbor. This does not weaken the sticky
    // `boundTo == null || boundTo == p.senderId` guard above/below it
    // (unchanged) — it only narrows when that guard is allowed to act.
    final boundTo = _directPeers[from];
    if (p.ttl == maxTtl && (boundTo == null || boundTo == p.senderId)) {
      _directPeers[from] = p.senderId;
      _peerConnected.add(p.senderId);
      for (final bytes in _forwardQueue.takeFor(p.senderId)) {
        unawaited(_sendTo(from, bytes));
      }
      if (isFirstContact) {
        unawaited(announce(to: from)); // let them learn us too
      }
    }
    return true;
  }

  bool _timestampSane(Packet p) {
    if (p.flags & PacketFlags.storedForward != 0) return true;
    final now = _clock().millisecondsSinceEpoch ~/ 1000;
    return (now - p.timestamp).abs() <= timestampWindow.inSeconds;
  }

  /// Store-and-forward (spec §8, deliver-on-encounter): queue a DM when its
  /// recipient is a known contact but not on the other end of any live link.
  void _maybeStore(Packet p) {
    if (p.type != PacketType.message) return;
    if (_contacts.byId(p.recipientId) == null) return;
    if (_directPeers.containsValue(p.recipientId)) return;
    _forwardQueue.enqueue(p.recipientId, _codec.encode(p));
  }

  Future<void> _maybeRelay(Packet p, PeerId arrivedFrom) async {
    // Belt-and-braces: status packets (ttl 1, single-hop only by design —
    // see sendDirectEphemeral) must never be relayed even if one somehow
    // arrives with ttl > 1. ttl is unsigned (see PacketCodec.signingBytes),
    // so an on-path attacker could otherwise re-inflate a status packet's
    // ttl to make us re-flood it; this guard is load-bearing against that,
    // not redundant with the ttl<=1 check below.
    if (p.type == PacketType.status) return;
    if (p.ttl <= 1) return;
    final bytes = _codec.encode(p.copyWith(ttl: p.ttl - 1));
    await _fanOut(bytes, except: arrivedFrom);
  }

  Future<void> _fanOut(Uint8List packetBytes, {PeerId? except}) async {
    for (final peer in transport.connectedPeers) {
      if (peer == except) continue;
      await _sendTo(peer, packetBytes);
    }
  }

  Future<void> _sendTo(PeerId peer, Uint8List packetBytes) async {
    try {
      for (final frame in _framer.frame(packetBytes, transport.mtuFor(peer))) {
        await transport.send(peer, frame);
      }
    } on StateError {
      // peer vanished mid-send; flooding tolerates the loss
    }
  }
}
