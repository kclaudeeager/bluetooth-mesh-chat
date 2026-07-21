import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'in_memory_network.dart';

void main() {
  test('linked nodes exchange frames and see connect events', () async {
    final net = InMemoryNetwork();
    final a = net.node('A');
    final b = net.node('B');

    final aEvents = <String>[];
    a.peerEvents.listen((e) => aEvents.add('${e.peer}:${e.connected}'));
    final bInbound = <InboundFrame>[];
    b.inbound.listen(bInbound.add);

    net.link('A', 'B');
    await pumpEventQueue();
    expect(aEvents, ['B:true']);
    expect(a.connectedPeers, {'B'});

    await a.send('B', Uint8List.fromList([1, 2, 3]));
    await pumpEventQueue();
    expect(bInbound.single.from, 'A');
    expect(bInbound.single.bytes, [1, 2, 3]);
  });

  test('unlink emits disconnect and blocks send', () async {
    final net = InMemoryNetwork();
    final a = net.node('A');
    net.node('B');
    net.link('A', 'B');
    await pumpEventQueue();

    net.unlink('A', 'B');
    await pumpEventQueue();
    expect(a.connectedPeers, isEmpty);
    expect(() => a.send('B', Uint8List(1)), throwsStateError);
  });

  test('mtuFor returns network mtu', () {
    final net = InMemoryNetwork()..mtu = 200;
    final a = net.node('A');
    net.node('B');
    net.link('A', 'B');
    expect(a.mtuFor('B'), 200);
  });
}
