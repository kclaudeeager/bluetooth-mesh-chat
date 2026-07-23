import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';

void main() {
  test('length is 16 bytes (128-bit fingerprint, P6 hardening: an 8-byte/'
      '64-bit routing id is grindable)', () {
    expect(DeviceId.length, 16);
  });

  test('broadcast is 16 bytes (128-bit)', () {
    expect(DeviceId.broadcast.bytes.length, 16);
  });

  test('requires exactly 16 bytes', () {
    expect(() => DeviceId(Uint8List(15)), throwsArgumentError);
    expect(() => DeviceId(Uint8List(17)), throwsArgumentError);
    expect(DeviceId(Uint8List(16)).bytes.length, 16);
  });

  test('value equality and hashCode', () {
    final a = DeviceId(
        Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]));
    final b = DeviceId(
        Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]));
    final c = DeviceId(
        Uint8List.fromList([99, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]));
    expect(a, equals(b));
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(equals(c)));
  });

  test('hex round-trip', () {
    final id = DeviceId.fromHex('0102030405060708090a0b0c0d0e0f10');
    expect(id.hex, '0102030405060708090a0b0c0d0e0f10');
    expect(id.toString(), '0102030405060708090a0b0c0d0e0f10');
  });

  test('broadcast is all zeros', () {
    expect(DeviceId.broadcast.hex, '00000000000000000000000000000000');
    expect(DeviceId.broadcast.isBroadcast, isTrue);
    expect(
        DeviceId.fromHex('0102030405060708090a0b0c0d0e0f10').isBroadcast,
        isFalse);
  });

  test('is immutable against source mutation', () {
    final src = Uint8List.fromList(
        [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]);
    final id = DeviceId(src);
    src[0] = 99;
    expect(id.hex, '0102030405060708090a0b0c0d0e0f10');
  });
}
