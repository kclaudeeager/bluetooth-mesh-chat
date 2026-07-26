import 'dart:typed_data';

import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/core/file/http_file_transfer.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'package:bluetooth_chat/web_share/network_address.dart';
import 'package:bluetooth_chat/web_share/web_share_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/in_memory_network.dart';
import '../../support/test_nodes.dart' show settle;

final _loopback = NetworkAddress(ip: '127.0.0.1', kind: NetworkKind.wifi);

class _TestNode {
  final Identity identity;
  final MeshRouter router;
  final ContactStore contacts;
  final FileTransferService fts;
  final WebShareService webShare;
  final HttpFileTransfer httpTransfer;

  _TestNode._(
    this.identity,
    this.router,
    this.contacts,
    this.fts,
    this.webShare,
    this.httpTransfer,
  );

  Future<DeviceId> get id => identity.deviceId;
}

Future<_TestNode> _createNode(
  InMemoryNetwork net,
  String name, {
  void Function(ReceivedFile)? onFileReceived,
  NetworkAddress? address,
  Duration ackWaitTimeout = const Duration(seconds: 2),
  Duration fetchTimeout = const Duration(seconds: 2),
  http.Client? httpClient,
}) async {
  final identity = await Identity.generate(displayName: name);
  final contacts = InMemoryContactStore();
  final router = MeshRouter(
    identity: identity,
    transport: net.node(name),
    contacts: contacts,
  );
  await router.start();
  final fts = FileTransferService(
    identity: identity,
    router: router,
    contacts: contacts,
    onFileReceived: onFileReceived,
  );
  await fts.start();

  final webShare = WebShareService();
  final networkAddr =
      address != null ? _FixedNetworkAddress(address) : _NullNetworkAddress();
  final httpTransfer = HttpFileTransfer(
    router: router,
    fileTransfer: fts,
    webShare: webShare,
    networkAddress: networkAddr,
    contacts: contacts,
    ackWaitTimeout: ackWaitTimeout,
    fetchTimeout: fetchTimeout,
    httpClient: httpClient,
  );
  await httpTransfer.start();

  return _TestNode._(identity, router, contacts, fts, webShare, httpTransfer);
}

class _FixedNetworkAddress implements NetworkAddressProvider {
  final NetworkAddress _address;
  _FixedNetworkAddress(this._address);
  @override
  Future<NetworkAddress?> currentIpv4() async => _address;
}

class _NullNetworkAddress implements NetworkAddressProvider {
  @override
  Future<NetworkAddress?> currentIpv4() async => null;
}

/// An http client whose every request throws — used to simulate a receiver
/// whose HTTP GET of the sealed blob fails (Wi-Fi dropped, wrong subnet, etc.).
class _FailingClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw const SocketExceptionLike('simulated fetch failure');
  }
}

class SocketExceptionLike implements Exception {
  final String message;
  const SocketExceptionLike(this.message);
  @override
  String toString() => 'SocketExceptionLike: $message';
}

Uint8List _bytesOf(int length, {int seed = 0}) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) % 256));

/// True if the ASCII bytes of [needle] appear contiguously in [haystack].
bool _containsAscii(Uint8List haystack, String needle) {
  final n = needle.codeUnits;
  for (var i = 0; i + n.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < n.length; j++) {
      if (haystack[i + j] != n[j]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

void main() {
  group('HttpFileTransfer', () {
    test('ack path: receiver fetches blob, decrypts, delivers via onFileReceived',
        () async {
      final net = InMemoryNetwork();
      ReceivedFile? receivedB;
      final b = await _createNode(net, 'B',
          address: _loopback, onFileReceived: (f) => receivedB = f);

      final a = await _createNode(net, 'A', address: _loopback);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(200, seed: 42);

      final result = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'test.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
        viewOnce: false,
      );

      expect(result, isNotNull);
      await settle(20);

      expect(receivedB, isNotNull);
      expect(receivedB!.name, 'test.bin');
      expect(receivedB!.mime, 'application/octet-stream');
      expect(receivedB!.bytes, bytes);
      expect(receivedB!.viewOnce, isFalse);
    });

    test('no IP: returns null (caller falls back to BLE)', () async {
      final net = InMemoryNetwork();
      final b = await _createNode(net, 'B');
      final a = await _createNode(net, 'A');
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final result = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'test.bin',
        mime: 'application/octet-stream',
        bytes: _bytesOf(100),
        viewOnce: false,
      );

      expect(result, isNull);
    });

    test('unknown recipient key: returns null', () async {
      final net = InMemoryNetwork();
      final a = await _createNode(net, 'A', address: _loopback);
      final b = await _createNode(net, 'B');
      // Not linked — A has no ANNOUNCE from B, so no x25519 key.

      final bId = await b.id;
      final result = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'test.bin',
        mime: 'application/octet-stream',
        bytes: _bytesOf(100),
        viewOnce: false,
      );

      expect(result, isNull);
    });

    test('timeout: sender ack-wait expires, returns null', () async {
      final net = InMemoryNetwork();
      // B exists but is NOT linked — the offer never reaches B,
      // so no ack/nack comes back. A times out.
      final a = await _createNode(
        net,
        'A',
        address: _loopback,
        ackWaitTimeout: const Duration(milliseconds: 200),
      );
      final b = await _createNode(net, 'B');

      final bId = await b.id;
      final result = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'test.bin',
        mime: 'application/octet-stream',
        bytes: _bytesOf(100),
        viewOnce: false,
      );

      expect(result, isNull);
    });

    test('view-once: receiver delivers with viewOnce flag', () async {
      final net = InMemoryNetwork();
      ReceivedFile? receivedB;
      final b = await _createNode(net, 'B',
          address: _loopback, onFileReceived: (f) => receivedB = f);
      final a = await _createNode(net, 'A', address: _loopback);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(50, seed: 7);

      final result = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'secret.pdf',
        mime: 'application/pdf',
        bytes: bytes,
        viewOnce: true,
      );

      expect(result, isNotNull);
      await settle(20);

      expect(receivedB, isNotNull);
      expect(receivedB!.viewOnce, isTrue);
      expect(receivedB!.bytes, bytes);
    });

    test('ciphertext round-trip: decryption succeeds, confirming '
        'CryptoBox-sealed blob was served over HTTP', () async {
      final net = InMemoryNetwork();
      ReceivedFile? receivedB;
      final b = await _createNode(net, 'B',
          address: _loopback, onFileReceived: (f) => receivedB = f);
      final a = await _createNode(net, 'A', address: _loopback);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(100, seed: 99);

      final result = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'test.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
        viewOnce: false,
      );

      expect(result, isNotNull);
      await settle(20);
      expect(receivedB, isNotNull);
      expect(receivedB!.bytes, bytes);
    });

    test('double send: two distinct transfers both succeed', () async {
      final net = InMemoryNetwork();
      final received = <ReceivedFile>[];
      final b = await _createNode(net, 'B',
          address: _loopback, onFileReceived: (f) => received.add(f));
      final a = await _createNode(net, 'A', address: _loopback);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = _bytesOf(50, seed: 3);

      // First send.
      final result1 = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'file1.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
        viewOnce: false,
      );
      expect(result1, isNotNull);
      await settle(20);

      // Second send with different name (different fileId).
      final result2 = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'file2.bin',
        mime: 'application/octet-stream',
        bytes: bytes,
        viewOnce: false,
      );
      expect(result2, isNotNull);
      await settle(20);

      expect(received, hasLength(2));
      expect(received[0].name, 'file1.bin');
      expect(received[1].name, 'file2.bin');
    });

    test('nack path: receiver fetch fails → it NACKs and the sender falls '
        'back to BLE (returns null), delivering nothing over Wi-Fi', () async {
      final net = InMemoryNetwork();
      ReceivedFile? receivedB;
      // B's HTTP client always throws, so its GET of the sealed blob fails →
      // B sends a fetchFailed NACK back to A.
      final b = await _createNode(net, 'B',
          address: _loopback,
          onFileReceived: (f) => receivedB = f,
          httpClient: _FailingClient());
      final a = await _createNode(net, 'A', address: _loopback);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final result = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'test.bin',
        mime: 'application/octet-stream',
        bytes: _bytesOf(120, seed: 5),
        viewOnce: false,
      );
      await settle(20);

      // A got a NACK → returns null so the caller uses BLE instead.
      expect(result, isNull);
      // Nothing was delivered over the Wi-Fi path.
      expect(receivedB, isNull);
    });

    test('only one Wi-Fi transfer at a time: a send started while another is '
        'in flight returns null (BLE fallback), not stomping the first',
        () async {
      final net = InMemoryNetwork();
      final received = <ReceivedFile>[];
      final b = await _createNode(net, 'B',
          address: _loopback, onFileReceived: (f) => received.add(f));
      final a = await _createNode(net, 'A', address: _loopback);
      net.link('A', 'B');
      await settle();

      final bId = await b.id;

      // Start the first send but DON'T await it — `trySendViaWifi` runs
      // synchronously up to its first await, setting the in-flight guard
      // before it yields.
      final first = a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'first.bin',
        mime: 'application/octet-stream',
        bytes: _bytesOf(80, seed: 1),
        viewOnce: false,
      );

      // A concurrent send while the first is in flight is refused immediately
      // (falls back to BLE) rather than tearing down the shared server.
      final second = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'second.bin',
        mime: 'application/octet-stream',
        bytes: _bytesOf(80, seed: 2),
        viewOnce: false,
      );
      expect(second, isNull);

      // The first send still completes cleanly.
      final firstResult = await first;
      await settle(20);
      expect(firstResult, isNotNull);
      expect(received, hasLength(1));
      expect(received.single.name, 'first.bin');
    });

    test('the fileHttpOffer travels end-to-end encrypted: the wire packet is '
        'flagged encrypted and the cleartext ip/token do not appear in its '
        'payload', () async {
      final net = InMemoryNetwork();
      final b = await _createNode(net, 'B', address: _loopback);
      final a = await _createNode(net, 'A', address: _loopback);
      net.link('A', 'B');
      await settle();

      // Capture the raw offer packet as it is delivered to B (before B's
      // HttpFileTransfer decrypts it).
      Packet? offerPkt;
      final sub = b.router.delivered.listen((p) {
        if (p.type == PacketType.fileHttpOffer) offerPkt = p;
      });

      final bId = await b.id;
      final result = await a.httpTransfer.trySendViaWifi(
        to: bId,
        name: 'x.bin',
        mime: 'application/octet-stream',
        bytes: _bytesOf(64, seed: 8),
        viewOnce: false,
      );
      await settle(20);
      await sub.cancel();

      // It still round-trips (B decrypted, fetched, ack'd).
      expect(result, isNotNull);

      expect(offerPkt, isNotNull);
      // The packet is flagged encrypted...
      expect(offerPkt!.flags & PacketFlags.encrypted, isNot(0));
      // ...and the sender's loopback ip does NOT appear in cleartext in the
      // sealed payload (it would, were the offer sent unencrypted).
      expect(_containsAscii(offerPkt!.payload, '127.0.0.1'), isFalse);
    });
  });
}
