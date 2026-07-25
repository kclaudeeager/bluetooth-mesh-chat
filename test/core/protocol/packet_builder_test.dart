import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'package:bluetooth_chat/core/protocol/packet_builder.dart';

void main() {
  late Identity alice;
  late Identity mallory;
  late PacketBuilder builder;

  setUp(() async {
    alice = await Identity.generate(displayName: 'Alice');
    mallory = await Identity.generate(displayName: 'Mallory');
    builder = PacketBuilder(alice, clock: () => 1750000000);
  });

  test('build fills header fields and signs', () async {
    final p = await builder.build(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([1, 2, 3]),
    );
    expect(p.version, 1);
    expect(p.ttl, 7);
    expect(p.timestamp, 1750000000);
    expect(p.senderId, await alice.deviceId);
    expect(
      await builder.verifyPacket(p, await alice.ed25519PublicBytes),
      isTrue,
    );
  });

  test('signature survives TTL decrement (relay case)', () async {
    final p = await builder.build(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([1]),
    );
    final relayed = p.copyWith(ttl: p.ttl - 3);
    expect(
      await builder.verifyPacket(relayed, await alice.ed25519PublicBytes),
      isTrue,
    );
  });

  test('rejects wrong key and tampered payload', () async {
    final p = await builder.build(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([1, 2, 3]),
    );
    expect(
      await builder.verifyPacket(p, await mallory.ed25519PublicBytes),
      isFalse,
    );
    final forged = Packet(
      version: p.version,
      type: p.type,
      ttl: p.ttl,
      flags: p.flags,
      messageId: p.messageId,
      senderId: p.senderId,
      recipientId: p.recipientId,
      timestamp: p.timestamp,
      payload: Uint8List.fromList([9, 9, 9]),
      signature: p.signature,
    );
    expect(
      await builder.verifyPacket(forged, await alice.ed25519PublicBytes),
      isFalse,
    );
  });

  test('messageIds are unique per build', () async {
    final a = await builder.build(
        type: PacketType.broadcast,
        recipient: DeviceId.broadcast,
        payload: Uint8List(0));
    final b = await builder.build(
        type: PacketType.broadcast,
        recipient: DeviceId.broadcast,
        payload: Uint8List(0));
    expect(a.messageId, isNot(equals(b.messageId)));
  });

  test('build honors an explicit ttl and rejects out-of-range', () async {
    final peer = await mallory.deviceId;
    final p = await builder.build(
      type: PacketType.status,
      recipient: peer,
      payload: Uint8List.fromList([1]),
      ttl: 1,
    );
    expect(p.ttl, 1);

    final def = await builder.build(
      type: PacketType.status,
      recipient: peer,
      payload: Uint8List.fromList([1]),
    );
    expect(def.ttl, builder.maxTtl);

    expect(
      () => builder.build(
        type: PacketType.status,
        recipient: peer,
        payload: Uint8List.fromList([1]),
        ttl: 0,
      ),
      throwsArgumentError,
    );

    expect(
      () => builder.build(
        type: PacketType.status,
        recipient: peer,
        payload: Uint8List.fromList([1]),
        ttl: 256,
      ),
      throwsArgumentError,
    );
  });
}
