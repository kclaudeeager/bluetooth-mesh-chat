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

  test('link is symmetric: both sides see connect and each other', () async {
    final net = InMemoryNetwork();
    final a = net.node('A');
    final b = net.node('B');
    final aEvents = <String>[];
    final bEvents = <String>[];
    a.peerEvents.listen((e) => aEvents.add('${e.peer}:${e.connected}'));
    b.peerEvents.listen((e) => bEvents.add('${e.peer}:${e.connected}'));
    net.link('A', 'B');
    await pumpEventQueue();
    expect(a.connectedPeers, {'B'});
    expect(b.connectedPeers, {'A'});
    expect(aEvents, ['B:true']);
    expect(bEvents, ['A:true']);
  });

  test('stop disconnects both sides and blocks the peer\'s further sends',
      () async {
    final net = InMemoryNetwork();
    final a = net.node('A');
    final b = net.node('B');
    final bEvents = <String>[];
    b.peerEvents.listen((e) => bEvents.add('${e.peer}:${e.connected}'));
    net.link('A', 'B');
    await pumpEventQueue();

    await a.stop();
    await pumpEventQueue();
    expect(b.connectedPeers, isEmpty);
    expect(bEvents, ['A:true', 'A:false']);
    expect(() => b.send('A', Uint8List(1)), throwsStateError);
  });

  test('frame in flight when the link drops is not delivered', () async {
    final net = InMemoryNetwork();
    final a = net.node('A');
    final b = net.node('B');
    final bInbound = <InboundFrame>[];
    b.inbound.listen(bInbound.add);
    net.link('A', 'B');
    await pumpEventQueue();

    final pending = a.send('B', Uint8List.fromList([1, 2, 3]));
    net.unlink('A', 'B'); // drop link in the same tick, before the delivery microtask runs
    await pending;
    await pumpEventQueue();
    expect(bInbound, isEmpty);
  });
}
