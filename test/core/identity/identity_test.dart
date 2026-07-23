import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';

void main() {
  test('generates 32-byte public keys and a display name', () async {
    final id = await Identity.generate(displayName: 'Alice');
    expect((await id.ed25519PublicBytes).length, 32);
    expect((await id.x25519PublicBytes).length, 32);
    expect(id.displayName, 'Alice');
  });

  test('fresh identity deviceId is 16 bytes / 32 hex chars (128-bit, P6 '
      'hardening)', () async {
    final id = await Identity.generate(displayName: 'Alice');
    final deviceId = await id.deviceId;
    expect(deviceId.bytes.length, 16);
    expect(deviceId.hex.length, 32);
  });

  test('deviceId is first DeviceId.length (16) bytes of SHA-256 of ed25519 '
      'public key', () async {
    final id = await Identity.generate(displayName: 'Alice');
    final pub = await id.ed25519PublicBytes;
    final hash = await Sha256().hash(pub);
    expect((await id.deviceId).bytes, hash.bytes.sublist(0, DeviceId.length));
    expect(await deviceIdForPublicKey(pub), await id.deviceId);
  });

  test('two identities differ', () async {
    final a = await Identity.generate(displayName: 'A');
    final b = await Identity.generate(displayName: 'B');
    expect(await a.deviceId, isNot(equals(await b.deviceId)));
  });
}
