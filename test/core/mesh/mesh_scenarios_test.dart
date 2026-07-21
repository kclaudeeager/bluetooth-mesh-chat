import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import '../../support/in_memory_network.dart';
import '../../support/test_nodes.dart';

void main() {
  test('DM crosses a 6-node line (5 hops, within TTL 7)', () async {
    final net = InMemoryNetwork();
    final names = ['A', 'B', 'C', 'D', 'E', 'F'];
    final nodes = <String, Node>{};
    for (final n in names) {
      nodes[n] = await Node.create(net, n);
    }
    for (var i = 0; i < names.length - 1; i++) {
      net.link(names[i], names[i + 1]);
    }
    await settle(60); // announces flood the whole line

    await nodes['A']!.router.sendPacket(
      type: PacketType.message,
      recipient: await nodes['F']!.identity.deviceId,
      payload: Uint8List.fromList([123]),
    );
    await settle(60);
    expect(nodes['F']!.delivered.single.payload, [123]);
    // no one else delivered it
    for (final n in ['B', 'C', 'D', 'E']) {
      expect(nodes[n]!.delivered, isEmpty, reason: '$n must only relay');
    }
  });

  test('broadcast reaches every node exactly once in a dense 6-node mesh',
      () async {
    final net = InMemoryNetwork();
    final names = ['A', 'B', 'C', 'D', 'E', 'F'];
    final nodes = <String, Node>{};
    for (final n in names) {
      nodes[n] = await Node.create(net, n);
    }
    // dense, loop-heavy topology
    net.link('A', 'B');
    net.link('A', 'C');
    net.link('B', 'C');
    net.link('B', 'D');
    net.link('C', 'E');
    net.link('D', 'E');
    net.link('D', 'F');
    net.link('E', 'F');
    await settle(60);

    await nodes['A']!.router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([55]),
    );
    await settle(60);
    for (final n in ['B', 'C', 'D', 'E', 'F']) {
      final hits = nodes[n]!
          .delivered
          .where((p) =>
              p.type == PacketType.broadcast &&
              p.payload.isNotEmpty &&
              p.payload[0] == 55)
          .length;
      expect(hits, 1, reason: '$n must deliver exactly once');
    }
  });

  test('redundant path survives a mid-mesh link failure', () async {
    final net = InMemoryNetwork();
    // diamond: A—B—D and A—C—D
    final a = await Node.create(net, 'A');
    await Node.create(net, 'B');
    await Node.create(net, 'C');
    final d = await Node.create(net, 'D');
    net.link('A', 'B');
    net.link('B', 'D');
    net.link('A', 'C');
    net.link('C', 'D');
    await settle(60);

    net.unlink('A', 'B'); // kill one path
    await settle();

    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await d.identity.deviceId,
      payload: Uint8List.fromList([200]),
    );
    await settle(60);
    expect(d.delivered.single.payload, [200]); // arrived via C
  });
}
