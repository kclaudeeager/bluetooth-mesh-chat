import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/forward_queue.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'in_memory_network.dart';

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
    DateTime Function()? clock,
    ForwardQueue? forwardQueue,
  }) async {
    final identity = await Identity.generate(displayName: name);
    final router = MeshRouter(
      identity: identity,
      transport: net.node(name),
      contacts: InMemoryContactStore(),
      maxTtl: maxTtl,
      epochClock: epochClock,
      clock: clock,
      forwardQueue: forwardQueue,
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
