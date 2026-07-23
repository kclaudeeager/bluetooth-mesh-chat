import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'package:bluetooth_chat/core/protocol/packet_builder.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';
import 'package:bluetooth_chat/core/protocol/fragmenter.dart';
import '../../support/in_memory_network.dart';
import '../../support/test_nodes.dart';

void main() {
  test('link → announces exchanged → contacts learned, direct peers mapped',
      () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    final aId = await a.identity.deviceId;
    final bId = await b.identity.deviceId;
    expect(a.router.directPeers['B'], bId);
    expect(b.router.directPeers['A'], aId);
    expect(a.router.contactsView.byId(bId)!.displayName, 'B');
  });

  test('direct packet delivery A→B', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await b.identity.deviceId,
      payload: Uint8List.fromList([42]),
    );
    await settle();
    expect(b.delivered.single.payload, [42]);
    expect(a.delivered, isEmpty);
  });

  test('multi-hop relay A→B→C for a DM addressed to C', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    final c = await Node.create(net, 'C');
    net.link('A', 'B');
    net.link('B', 'C');
    await settle();

    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await c.identity.deviceId,
      payload: Uint8List.fromList([7]),
    );
    await settle();
    expect(c.delivered.single.payload, [7]);
    expect(b.delivered, isEmpty); // relay ≠ deliver
  });

  test('broadcast floods a triangle exactly once per node (loop safety)',
      () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    final c = await Node.create(net, 'C');
    net.link('A', 'B');
    net.link('B', 'C');
    net.link('C', 'A');
    await settle();

    await a.router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([1]),
    );
    await settle();
    expect(b.delivered.where((p) => p.type == PacketType.broadcast).length, 1);
    expect(c.delivered.where((p) => p.type == PacketType.broadcast).length, 1);
  });

  test('TTL limits reach', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A', maxTtl: 2);
    final b = await Node.create(net, 'B', maxTtl: 2);
    final c = await Node.create(net, 'C', maxTtl: 2);
    final d = await Node.create(net, 'D', maxTtl: 2);
    net.link('A', 'B');
    net.link('B', 'C');
    net.link('C', 'D');
    await settle(24);

    await a.router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([9]),
    );
    await settle(24);
    // ttl 2: B delivers (ttl 2), relays ttl 1 → C delivers, no further relay
    expect(b.delivered.any((p) => p.payload.isNotEmpty && p.payload[0] == 9),
        isTrue);
    expect(c.delivered.any((p) => p.payload.isNotEmpty && p.payload[0] == 9),
        isTrue);
    expect(d.delivered.any((p) => p.payload.isNotEmpty && p.payload[0] == 9),
        isFalse);
  });

  test('forged sender is dropped, not delivered, and not relayed', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    // Raw observer downstream of B: if B ever relays the forged packet, it
    // will show up here.
    final tap2 = net.node('TAP2');
    final tap2Frames = <InboundFrame>[];
    tap2.inbound.listen(tap2Frames.add);
    net.link('B', 'TAP2');
    await settle();

    // Mallory signs a packet claiming to be A
    final mallory = await Identity.generate(displayName: 'M');
    final forgedBuilder = PacketBuilder(mallory);
    final forged = await forgedBuilder.build(
      type: PacketType.message,
      recipient: await b.identity.deviceId,
      payload: Uint8List.fromList([6, 6, 6]),
    );
    final impersonating = Packet(
      version: forged.version,
      type: forged.type,
      ttl: forged.ttl,
      flags: forged.flags,
      messageId: forged.messageId,
      senderId: await a.identity.deviceId, // lie
      recipientId: forged.recipientId,
      timestamp: forged.timestamp,
      payload: forged.payload,
      signature: forged.signature,
    );
    final raw = net.node('RAW');
    net.link('RAW', 'B');
    await settle();
    final frame =
        LinkFramer().frame(const PacketCodec().encode(impersonating), 512);
    await raw.send('B', frame.single);
    await settle();
    expect(b.delivered, isEmpty);

    // B must not relay the forged packet onward either (drop AND don't
    // relay). The only frames TAP2 should see are B's own ANNOUNCE, so
    // filter those out by type before checking the payload never leaks
    // through.
    final relayedForged = tap2Frames.any((f) {
      final full = Reassembler().accept('B', f.bytes);
      if (full == null) return false;
      final decoded = const PacketCodec().decode(full);
      return decoded.type != PacketType.announce &&
          decoded.payload.length == 3 &&
          decoded.payload[0] == 6 &&
          decoded.payload[1] == 6 &&
          decoded.payload[2] == 6;
    });
    expect(relayedForged, isFalse);
  });

  test('unknown sender: relayed onward but not delivered locally', () async {
    final net = InMemoryNetwork();
    final b = await Node.create(net, 'B');
    net.node('RAW'); // no router, no announce → unknown identity
    final tap = net.node('TAP'); // raw observer of B's relays
    final tapFrames = <InboundFrame>[];
    tap.inbound.listen(tapFrames.add);
    net.link('RAW', 'B');
    net.link('B', 'TAP');
    await settle();

    final stranger = await Identity.generate(displayName: 'S');
    final p = await PacketBuilder(stranger).build(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([5]),
    );
    final frame = LinkFramer().frame(const PacketCodec().encode(p), 512);
    await net.node('RAW').send('B', frame.single);
    await settle();

    expect(b.delivered, isEmpty); // can't verify → no local delivery
    // but B relayed it toward TAP (dedup/TTL applied)
    expect(
      tapFrames.any((f) {
        final decoded = const PacketCodec()
            .decode(Reassembler().accept('B', f.bytes)!);
        return decoded.payload.isNotEmpty &&
            decoded.payload[0] == 5 &&
            decoded.ttl == p.ttl - 1;
      }),
      isTrue,
    );
  });

  test('stale timestamp is dropped and not relayed', () async {
    final net = InMemoryNetwork();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final a = await Node.create(net, 'A', epochClock: () => now - 3600);
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    // Raw observer downstream of B: if B ever relays the stale packet, it
    // will show up here.
    final tap2 = net.node('TAP2');
    final tap2Frames = <InboundFrame>[];
    tap2.inbound.listen(tap2Frames.add);
    net.link('B', 'TAP2');
    await settle();

    // announces from A are also stale → B never learns A; send directly
    await a.router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([3]),
    );
    await settle();
    expect(b.delivered, isEmpty);

    // B must drop the stale packet before ever relaying it onward. The only
    // frames TAP2 should see are B's own ANNOUNCE, so filter those out by
    // type before checking the payload never leaks through.
    final relayedStale = tap2Frames.any((f) {
      final full = Reassembler().accept('B', f.bytes);
      if (full == null) return false;
      final decoded = const PacketCodec().decode(full);
      return decoded.type != PacketType.announce &&
          decoded.payload.isNotEmpty &&
          decoded.payload[0] == 3;
    });
    expect(relayedStale, isFalse);
  });

  test('oversized packet still travels via link fragmentation', () async {
    final net = InMemoryNetwork()..mtu = 128;
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    final big = Uint8List.fromList(List.generate(1000, (i) => i % 256));
    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await b.identity.deviceId,
      payload: big,
    );
    await settle();
    expect(b.delivered.single.payload, big);
  });

  test('stop() closes the delivered stream and halts the router', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    var doneFired = false;
    a.router.delivered.listen((_) {}, onDone: () => doneFired = true);

    await a.router.stop(); // must not throw
    await settle();
    expect(doneFired, isTrue); // delivered stream completed on stop

    // After stop, B is disconnected from A via stop()'s symmetric unlink, so
    // B no longer maps any direct peer to A's device id.
    expect(b.router.directPeers.containsValue(await a.identity.deviceId),
        isFalse);
  });

  test(
      'a packet fragmenting into more frames than the rate-limit burst still '
      'delivers (rate-limit is per reassembled packet, not per fragment)',
      () async {
    // At mtu 64 the ~3 KB encoded packet splits into ~60 link frames — well
    // past the TokenBucket burst of 40. Before rate-limiting moved to per-
    // reassembled-packet, the tail frames were token-dropped and the packet
    // never reassembled. It must now deliver end-to-end.
    final net = InMemoryNetwork()..mtu = 64;
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle(40);

    final big = Uint8List.fromList(List.generate(3000, (i) => i % 256));
    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await b.identity.deviceId,
      payload: big,
    );
    await settle(40);
    expect(b.delivered.single.payload, big);
  });

  test(
      'ttl re-inflation forgery: an on-path relay resetting a relayed '
      "announce's ttl to maxTtl does NOT make the recipient believe the "
      'original (multi-hop-away) sender is a direct one-hop peer', () async {
    final net = InMemoryNetwork();
    final s = await Node.create(net, 'S');
    final m = await Node.create(net, 'M');
    final b = await Node.create(net, 'B');
    net.link('S', 'M');
    net.link('M', 'B');
    await settle();

    final sId = await s.identity.deviceId;
    final mId = await m.identity.deviceId;
    // Sanity: the honest exchange already mapped M — not S — as B's real
    // one-hop neighbor on link 'M' (and S as M's one-hop neighbor on 'S').
    expect(b.router.directPeers['M'], mId);
    expect(m.router.directPeers['S'], sId);

    // S's real, validly-signed ANNOUNCE, as it would look after genuinely
    // traveling one hop (M relays it to B with ttl decremented by one, per
    // `_maybeRelay`).
    final genuineFromS = await PacketBuilder(s.identity).build(
      type: PacketType.announce,
      recipient: DeviceId.broadcast,
      payload: AnnouncePayload(
        ed25519PublicKey: await s.identity.ed25519PublicBytes,
        x25519PublicKey: await s.identity.x25519PublicBytes,
        displayName: s.identity.displayName,
      ).encode(),
    );
    final asRelayedByM =
        genuineFromS.copyWith(ttl: genuineFromS.ttl - 1);

    // M — a real, already-established direct peer of B — forges freshness
    // by resetting the ttl back to maxTtl before injecting the packet onto
    // its own live link to B, impersonating a fresh, unrelayed announce
    // straight from S. ttl is NOT covered by the signature (see
    // `PacketCodec.signingBytes`), so the signature stays valid even though
    // the ttl byte was tampered with in transit.
    final forged = asRelayedByM.copyWith(ttl: b.router.maxTtl);
    final frame =
        LinkFramer().frame(const PacketCodec().encode(forged), 512).single;
    await net.node('M').send('B', frame);
    await settle();

    // B must still believe M — never S — is its one-hop neighbor.
    expect(b.router.directPeers['M'], mId);
    expect(b.router.directPeers.containsValue(sId), isFalse);
  });

  test('completed packets are still rate-limited per peer', () async {
    // Freeze B's clock so its per-peer TokenBucket never refills: once the
    // burst is spent, further completed packets from A are dropped — proving
    // rate-limiting still applies to reassembled packets after the move.
    final now = DateTime.now();
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B', clock: () => now);
    net.link('A', 'B');
    await settle();

    final recipient = await b.identity.deviceId;
    for (var i = 0; i < 60; i++) {
      await a.router.sendPacket(
        type: PacketType.message,
        recipient: recipient,
        payload: Uint8List.fromList([i % 256]),
      );
    }
    await settle(40);
    // Burst is 40 and the frozen clock prevents any refill, so B cannot have
    // delivered all 60 — rate-limiting is still active on completed packets.
    expect(b.delivered.length, lessThan(60));
  });
}
