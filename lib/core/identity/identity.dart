import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'device_id.dart';

/// Derive a DeviceId from an Ed25519 public key (spec §5).
Future<DeviceId> deviceIdForPublicKey(Uint8List ed25519PublicBytes) async {
  final hash = await Sha256().hash(ed25519PublicBytes);
  return DeviceId(Uint8List.fromList(hash.bytes.sublist(0, DeviceId.length)));
}

/// A device's cryptographic identity: Ed25519 (signing) + X25519 (encryption).
class Identity {
  final SimpleKeyPair ed25519KeyPair;
  final SimpleKeyPair x25519KeyPair;
  final String displayName;

  Identity({
    required this.ed25519KeyPair,
    required this.x25519KeyPair,
    required this.displayName,
  });

  static Future<Identity> generate({required String displayName}) async {
    return Identity(
      ed25519KeyPair: await Ed25519().newKeyPair(),
      x25519KeyPair: await X25519().newKeyPair(),
      displayName: displayName,
    );
  }

  Future<Uint8List> get ed25519PublicBytes async =>
      Uint8List.fromList((await ed25519KeyPair.extractPublicKey()).bytes);

  Future<Uint8List> get x25519PublicBytes async =>
      Uint8List.fromList((await x25519KeyPair.extractPublicKey()).bytes);

  Future<DeviceId> get deviceId async =>
      deviceIdForPublicKey(await ed25519PublicBytes);
}
