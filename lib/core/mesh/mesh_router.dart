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

    final bucket = _buckets.putIfAbsent(
        f.from, () => TokenBucket(clock: _clock));
    if (!bucket.allow()) return; // drop the whole reassembled packet

    Packet p;
    try {
      p = _codec.decode(full);
    } on PacketFormatException {
      return;
    }
    if (p.senderId == _selfId) return; // own echo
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

    final forMe = p.recipientId == _selfId;
    if (verified && (forMe || p.isBroadcast)) {
      _delivered.add(p);
    }
    if (!forMe) {
      await _maybeRelay(p, f.from); // unknown-sender packets relay too (§8)
      _maybeStore(p);
    }
  }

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
    final boundTo = _directPeers[from];
    if (boundTo == null || boundTo == p.senderId) {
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
