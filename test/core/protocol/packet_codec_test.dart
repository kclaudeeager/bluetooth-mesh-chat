import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';

Packet samplePacket({int ttl = 7}) => Packet(
      version: 1,
      type: PacketType.message,
      ttl: ttl,
      flags: PacketFlags.encrypted,
      messageId: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
      senderId: DeviceId.fromHex('aabbccddeeff00112233445566778899'),
      recipientId: DeviceId.fromHex('1100ffeeddccbbaa1122334455667788'),
      timestamp: 1750000000,
      payload: Uint8List.fromList([9, 9, 9]),
      signature: Uint8List(64),
    );

void main() {
  const codec = PacketCodec();

  test('encode/decode round-trip preserves every field', () {
    final p = samplePacket();
    final decoded = codec.decode(codec.encode(p));
    expect(decoded.version, 1);
    expect(decoded.type, PacketType.message);
    expect(decoded.ttl, 7);
    expect(decoded.flags, PacketFlags.encrypted);
    expect(decoded.messageId, p.messageId);
    expect(decoded.senderId, p.senderId);
    expect(decoded.recipientId, p.recipientId);
    expect(decoded.timestamp, 1750000000);
    expect(decoded.payload, p.payload);
    expect(decoded.signature, p.signature);
  });

  test('round-trips 16-byte sender/recipient ids (P6: 128-bit DeviceId '
      'hardening)', () {
    final p = Packet(
      version: 1,
      type: PacketType.message,
      ttl: 7,
      flags: 0,
      messageId: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
      senderId: DeviceId.fromHex('aabbccddeeff00112233445566778899'),
      recipientId: DeviceId.fromHex('99887766554433221100ffeeddccbbaa'),
      timestamp: 1750000000,
      payload: Uint8List.fromList([9, 9, 9]),
      signature: Uint8List(64),
    );
    expect(p.senderId.bytes.length, 16);
    expect(p.recipientId.bytes.length, 16);
    final decoded = codec.decode(codec.encode(p));
    expect(decoded.senderId, p.senderId);
    expect(decoded.recipientId, p.recipientId);
  });

  test('encoded length = headerLength (50, 128-bit DeviceId) + payload + 64',
      () {
    expect(codec.encode(samplePacket()).length,
        PacketCodec.headerLength + 3 + PacketCodec.signatureLength);
  });

  test('signingBytes zeroes TTL and excludes signature', () {
    final a = codec.signingBytes(samplePacket(ttl: 7));
    final b = codec.signingBytes(samplePacket(ttl: 2));
    expect(a, equals(b));
    expect(a.length, PacketCodec.headerLength + 3);
    expect(a[2], 0); // ttl byte zeroed
  });

  test('rejects truncated input', () {
    final full = codec.encode(samplePacket());
    expect(() => codec.decode(full.sublist(0, 40)),
        throwsA(isA<PacketFormatException>()));
    expect(() => codec.decode(Uint8List(0)),
        throwsA(isA<PacketFormatException>()));
  });

  test('rejects wrong version, unknown type, bad length field', () {
    final full = codec.encode(samplePacket());
    final badVersion = Uint8List.fromList(full)..[0] = 2;
    expect(() => codec.decode(badVersion),
        throwsA(isA<PacketFormatException>()));

    final badType = Uint8List.fromList(full)..[1] = 0x7f;
    expect(() => codec.decode(badType),
        throwsA(isA<PacketFormatException>()));

    // Payload-length field is the 2 bytes right before the header ends
    // (headerLength - 2); this holds regardless of DeviceId.length.
    final badLen = Uint8List.fromList(full)
      ..[PacketCodec.headerLength - 2] = 200; // claims 200-byte payload
    expect(() => codec.decode(badLen),
        throwsA(isA<PacketFormatException>()));
  });

  test('broadcast recipient detection', () {
    final p = Packet(
      version: 1,
      type: PacketType.broadcast,
      ttl: 7,
      flags: 0,
      messageId: Uint8List(8),
      senderId: DeviceId.fromHex('aabbccddeeff00112233445566778899'),
      recipientId: DeviceId.broadcast,
      timestamp: 0,
      payload: Uint8List(0),
      signature: Uint8List(64),
    );
    expect(codec.decode(codec.encode(p)).isBroadcast, isTrue);
  });

  test('encode rejects payload larger than maxPayload', () {
    final huge = Packet(
      version: 1,
      type: PacketType.message,
      ttl: 7,
      flags: 0,
      messageId: Uint8List(8),
      senderId: DeviceId.fromHex('aabbccddeeff00112233445566778899'),
      recipientId: DeviceId.fromHex('1100ffeeddccbbaa1122334455667788'),
      timestamp: 0,
      payload: Uint8List(PacketCodec.maxPayload + 1),
      signature: Uint8List(64),
    );
    expect(() => codec.encode(huge),
        throwsA(isA<PacketFormatException>()));
  });

  test('constructor defensively copies messageId/payload/signature', () {
    final mid = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
    final pay = Uint8List.fromList([9, 9, 9]);
    final sig = Uint8List(64)..[0] = 1;
    final p = Packet(
      version: 1,
      type: PacketType.message,
      ttl: 7,
      flags: 0,
      messageId: mid,
      senderId: DeviceId.fromHex('aabbccddeeff00112233445566778899'),
      recipientId: DeviceId.fromHex('1100ffeeddccbbaa1122334455667788'),
      timestamp: 0,
      payload: pay,
      signature: sig,
    );
    mid[0] = 99;
    pay[0] = 99;
    sig[0] = 99;
    expect(p.messageId[0], 1);
    expect(p.payload[0], 9);
    expect(p.signature[0], 1);
  });

  test('copyWith sibling does not share buffers with original', () {
    final p = samplePacket();
    final relayed = p.copyWith(ttl: p.ttl - 1);
    relayed.payload[0] = 123;
    expect(p.payload[0], isNot(123)); // original unaffected
  });

  test('status has wire value 0x05 and round-trips fromWire', () {
    expect(PacketType.status.wire, 0x05);
    expect(PacketType.fromWire(0x05), PacketType.status);
  });
}
