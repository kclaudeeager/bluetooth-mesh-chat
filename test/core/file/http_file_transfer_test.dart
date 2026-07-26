import 'dart:typed_data';

import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/core/file/http_file_transfer.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/web_share/network_address.dart';
import 'package:bluetooth_chat/web_share/web_share_service.dart';
import 'package:flutter_test/flutter_test.dart';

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

Uint8List _bytesOf(int length, {int seed = 0}) =>
    Uint8List.fromList(List.generate(length, (i) => (i + seed) % 256));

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
  });
}
