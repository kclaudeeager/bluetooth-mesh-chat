import 'dart:typed_data';

/// 16-byte (128-bit) device identifier: first 16 bytes of SHA-256(Ed25519
/// public key). All-zero id addresses a broadcast (spec §6).
///
/// Widened from 64 bits (P6 hardening): a 64-bit routing id is grindable
/// (an attacker can brute-force a colliding fingerprint in feasible time),
/// so this is bound into the wire `senderId`/`recipientId` and the crypto
/// AAD at 128 bits instead. This is a wire-format change, not
/// backward-compatible with an 8-byte build.
class DeviceId {
  static const int length = 16;

  final Uint8List _bytes;

  DeviceId(Uint8List bytes)
      : _bytes = Uint8List.fromList(bytes) {
    if (bytes.length != length) {
      throw ArgumentError.value(bytes, 'bytes', 'DeviceId must be $length bytes');
    }
  }

  factory DeviceId.fromHex(String hex) {
    if (hex.length != length * 2) {
      throw ArgumentError.value(hex, 'hex', 'expected ${length * 2} hex chars');
    }
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return DeviceId(out);
  }

  static final DeviceId broadcast = DeviceId(Uint8List(length));

  Uint8List get bytes => Uint8List.fromList(_bytes);

  bool get isBroadcast => _bytes.every((b) => b == 0);

  String get hex =>
      _bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  @override
  bool operator ==(Object other) =>
      other is DeviceId && hex == other.hex;

  @override
  int get hashCode => Object.hashAll(_bytes);

  @override
  String toString() => hex;
}
