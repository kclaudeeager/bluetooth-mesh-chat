import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'package:bluetooth_chat/core/protocol/packet_builder.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';
import 'package:bluetooth_chat/core/protocol/fragmenter.dart';
import '../../support/in_memory_network.dart';

/// One app node: identity + router wired to an InMemoryNetwork transport.
class Node {
  final Identity identity;
  final MeshRouter router;
  final List<Packet> delivered = [];
  Node(this.identity, this.router) {
    router.delivered.listen(delivered.add);
  }

  static Future<Node> create(
    InMemoryNetwork net,
    String name, {
    int maxTtl = 7,
    int Function()? epochClock,
  }) async {
    final identity = await Identity.generate(displayName: name);
    final router = MeshRouter(
      identity: identity,
      transport: net.node(name),
      contacts: ContactStore(),
      maxTtl: maxTtl,
      epochClock: epochClock,
    );
    await router.start();
    return Node(identity, router);
  }
}

Future<void> settle([int rounds = 12]) async {
  for (var i = 0; i < rounds; i++) {
    await pumpEventQueue();
  }
}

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

  test('forged sender is dropped, not delivered', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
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

  test('stale timestamp is dropped', () async {
    final net = InMemoryNetwork();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final a = await Node.create(net, 'A', epochClock: () => now - 3600);
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();
    // announces from A are also stale → B never learns A; send directly
    await a.router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([3]),
    );
    await settle();
    expect(b.delivered, isEmpty);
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
}
