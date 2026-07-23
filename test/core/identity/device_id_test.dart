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

  test('requires exactly 8 bytes', () {
    expect(() => DeviceId(Uint8List(7)), throwsArgumentError);
    expect(() => DeviceId(Uint8List(9)), throwsArgumentError);
    expect(DeviceId(Uint8List(8)).bytes.length, 8);
  });

  test('value equality and hashCode', () {
    final a = DeviceId(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]));
    final b = DeviceId(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]));
    final c = DeviceId(Uint8List.fromList([9, 2, 3, 4, 5, 6, 7, 8]));
    expect(a, equals(b));
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(equals(c)));
  });

  test('hex round-trip', () {
    final id = DeviceId.fromHex('0102030405060708');
    expect(id.hex, '0102030405060708');
    expect(id.toString(), '0102030405060708');
  });

  test('broadcast is all zeros', () {
    expect(DeviceId.broadcast.hex, '0000000000000000');
    expect(DeviceId.broadcast.isBroadcast, isTrue);
    expect(DeviceId.fromHex('0102030405060708').isBroadcast, isFalse);
  });

  test('is immutable against source mutation', () {
    final src = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
    final id = DeviceId(src);
    src[0] = 99;
    expect(id.hex, '0102030405060708');
  });
}
