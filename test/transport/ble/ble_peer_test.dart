import 'package:bluetooth_chat/transport/ble/ble_peer.dart';
import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';
import 'package:flutter_test/flutter_test.dart';

/// A minimal, plugin-free stand-in for a discovered [Peripheral] or a
/// connected [Central] (both are just [BluetoothLowEnergyPeer]s with a
/// [uuid]). Using this instead of a real plugin object keeps this test
/// entirely off the radio/platform channel.
class _FakePeer implements BluetoothLowEnergyPeer {
  _FakePeer(this.uuid);

  @override
  final UUID uuid;
}

void main() {
  group('BlePeer', () {
    final uuidA = UUID.fromString('11111111-1111-1111-1111-111111111111');
    final uuidB = UUID.fromString('22222222-2222-2222-2222-222222222222');

    test('uuidToPeerId is stable across repeated calls', () {
      expect(BlePeer.uuidToPeerId(uuidA), BlePeer.uuidToPeerId(uuidA));
    });

    test('uuidToPeerId produces different ids for different UUIDs', () {
      expect(BlePeer.uuidToPeerId(uuidA), isNot(BlePeer.uuidToPeerId(uuidB)));
    });

    test('uuidToPeerId round-trips through peerIdToUuid', () {
      final peerId = BlePeer.uuidToPeerId(uuidA);
      expect(BlePeer.peerIdToUuid(peerId), uuidA);
    });

    test('peerIdToUuid . uuidToPeerId is the identity on the string', () {
      final peerId = BlePeer.uuidToPeerId(uuidB);
      final roundTripped = BlePeer.uuidToPeerId(BlePeer.peerIdToUuid(peerId));
      expect(roundTripped, peerId);
    });

    test('peerIdToUuid throws FormatException for a malformed id', () {
      expect(
        () => BlePeer.peerIdToUuid('not-a-uuid'),
        throwsFormatException,
      );
    });

    test('idOf derives the same PeerId as uuidToPeerId for a Peripheral-like peer', () {
      final peer = _FakePeer(uuidA);
      expect(BlePeer.idOf(peer), BlePeer.uuidToPeerId(uuidA));
    });

    test('idOf derives the same PeerId as uuidToPeerId for a Central-like peer', () {
      final peer = _FakePeer(uuidB);
      expect(BlePeer.idOf(peer), BlePeer.uuidToPeerId(uuidB));
    });

    test('idOf is stable for two distinct objects with the same uuid', () {
      final peerOne = _FakePeer(uuidA);
      final peerTwo = _FakePeer(UUID.fromString(uuidA.toString()));
      expect(BlePeer.idOf(peerOne), BlePeer.idOf(peerTwo));
    });

    test('idOf distinguishes peers with different uuids', () {
      final peerOne = _FakePeer(uuidA);
      final peerTwo = _FakePeer(uuidB);
      expect(BlePeer.idOf(peerOne), isNot(BlePeer.idOf(peerTwo)));
    });
  });
}
