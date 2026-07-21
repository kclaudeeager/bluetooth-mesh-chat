import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/mesh/forward_queue.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import '../../support/in_memory_network.dart';
import '../../support/test_nodes.dart';

void main() {
  test('relay stores DM for offline contact and delivers on reconnect',
      () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A', forwardQueue: InMemoryForwardQueue());
    final bQueue = InMemoryForwardQueue();
    await Node.create(net, 'B', forwardQueue: bQueue);
    final c = await Node.create(net, 'C', forwardQueue: InMemoryForwardQueue());

    // Everyone meets everyone (announces flood the line A-B-C).
    net.link('A', 'B');
    net.link('B', 'C');
    await settle(24);

    // C drops off the mesh.
    net.unlink('B', 'C');
    await settle();

    // A DMs C: flood reaches B; B knows C but can't reach it → queue.
    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await c.identity.deviceId,
      payload: Uint8List.fromList([77]),
    );
    await settle();
    expect(c.delivered, isEmpty);
    expect(bQueue.totalBytes, greaterThan(0));

    // C reconnects to B → announces → B flushes the queue.
    net.link('B', 'C');
    await settle(24);
    expect(c.delivered.single.payload, [77]);
    expect(bQueue.totalBytes, 0);
  });

  test('sender itself queues when it has no path at send time', () async {
    final net = InMemoryNetwork();
    final aQueue = InMemoryForwardQueue();
    final a = await Node.create(net, 'A', forwardQueue: aQueue);
    final b = await Node.create(net, 'B', forwardQueue: InMemoryForwardQueue());

    net.link('A', 'B');
    await settle(24); // A and B know each other
    net.unlink('A', 'B');
    await settle();

    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await b.identity.deviceId,
      payload: Uint8List.fromList([88]),
    );
    await settle();
    expect(b.delivered, isEmpty);
    expect(aQueue.totalBytes, greaterThan(0));

    net.link('A', 'B');
    await settle(24);
    expect(b.delivered.single.payload, [88]);
  });

  test('aged DM survives store-and-forward across the freshness window', () async {
    final net = InMemoryNetwork();
    final base = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var aTime = base; // sender's clock; fresh during announce, back-dated for the DM
    final a = await Node.create(net, 'A',
        epochClock: () => aTime, forwardQueue: InMemoryForwardQueue());
    final bQueue = InMemoryForwardQueue();
    await Node.create(net, 'B', forwardQueue: bQueue);
    final c = await Node.create(net, 'C', forwardQueue: InMemoryForwardQueue());

    net.link('A', 'B');
    net.link('B', 'C');
    await settle(24); // A announces at `base` (fresh); B and C learn A

    net.unlink('B', 'C'); // C goes offline
    await settle();

    aTime = base - 20 * 60; // A's DM will be 20 minutes old at the recipients' real clocks
    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await c.identity.deviceId,
      payload: Uint8List.fromList([77]),
    );
    await settle();
    expect(bQueue.totalBytes, greaterThan(0)); // B stored the aged DM (not dropped by the window)
    expect(c.delivered, isEmpty);

    net.link('B', 'C'); // C reconnects
    await settle(24);
    expect(c.delivered.single.payload, [77]); // delivered despite being 20 min old
  });
}
