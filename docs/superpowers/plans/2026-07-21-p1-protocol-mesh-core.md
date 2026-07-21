# Phase 1: Protocol + Crypto + Mesh Core — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the pure-Dart core of the Bluetooth mesh chat app — packet codec, identity + E2E crypto, dedup, fragmentation, flooding mesh router with store-and-forward — fully proven by unit + multi-node simulation tests, no Bluetooth hardware involved.

**Architecture:** Layered library under `lib/core/` with a `Transport` interface at the bottom; all Phase 1 tests drive the stack through an in-memory transport that simulates a multi-device network. Spec: `docs/superpowers/specs/2026-07-21-bluetooth-mesh-chat-design.md` (§4–§8, §14).

**Tech Stack:** Flutter/Dart (SDK ^3.11.0), `cryptography` (Ed25519, X25519, HKDF, ChaCha20-Poly1305, SHA-256), `flutter_test`.

## Global Constraints

- Project root: `/Users/mac/Documents/Organizations/urutare/mobile-apps/Bluetooth_chat` — run all commands from there
- Pure Dart only in `lib/core/` — no Flutter/plugin imports (`dart:` + `package:cryptography` + `package:meta` only), so it runs in plain unit tests
- Packet layout is spec §6 verbatim: header 34 bytes, Ed25519 signature 64 bytes, little-endian integers, version `0x01`, TTL zeroed during sign/verify
- Initial TTL = 7; dedup cache capacity 10 000, 12 h expiry; forward queue 24 h expiry (spec §8)
- DM crypto is spec §7 verbatim: ephemeral X25519 → ECDH → HKDF-SHA256 (info `btchat-dm-v1`, 32-byte key) → ChaCha20-Poly1305; payload `ephPub(32) ‖ nonce(12) ‖ ciphertext ‖ mac(16)`; AAD = `messageId(8) ‖ senderId(8) ‖ recipientId(8) ‖ timestampLE(4)`
- TDD for every task: write the failing test first, watch it fail, implement, watch it pass, commit
- Run tests with `flutter test <file>` ; full suite + `flutter analyze` must be green before every commit
- Commit messages end with `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>`

## File Structure (locked in)

```
lib/core/
  core.dart                        # barrel export (Task 14)
  identity/device_id.dart          # DeviceId value type
  identity/identity.dart           # keypairs + fingerprint
  crypto/signer.dart               # Ed25519 detached sign/verify
  crypto/crypto_box.dart           # E2E encrypt/decrypt
  crypto/random_bytes.dart         # secure random helper
  protocol/packet.dart             # Packet model + PacketType
  protocol/packet_codec.dart       # binary encode/decode/signingBytes
  protocol/packet_builder.dart     # build + sign + verify packets
  protocol/announce_payload.dart   # ANNOUNCE payload codec (self-verifying)
  protocol/fragmenter.dart         # fragmentation / reassembly
  mesh/dedup_cache.dart            # LRU + TTL seen-cache
  mesh/contact_store.dart          # known peers' keys (in-memory for P1)
  mesh/forward_queue.dart          # store-and-forward queue (in-memory for P1)
  mesh/mesh_router.dart            # flooding router
  transport/transport.dart         # Transport interface + events
test/core/                         # one test file per unit, mirrored paths
test/support/in_memory_network.dart# simulated multi-node network (implements Transport)
```

---

### Task 1: Dependency + skeleton setup

**Files:**
- Modify: `pubspec.yaml`
- Create: `lib/core/crypto/random_bytes.dart`
- Test: `test/core/crypto/random_bytes_test.dart`

**Interfaces:**
- Produces: `Uint8List randomBytes(int length)` — cryptographically secure random bytes, used by every later crypto/protocol task.

- [ ] **Step 1: Add the cryptography dependency**

In `pubspec.yaml`, under `dependencies:` (after `cupertino_icons`), add:

```yaml
  cryptography: ^2.7.0
  meta: ^1.11.0
```

Run: `flutter pub get`
Expected: `Got dependencies!`

- [ ] **Step 2: Write the failing test**

Create `test/core/crypto/random_bytes_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/crypto/random_bytes.dart';

void main() {
  test('returns requested length', () {
    expect(randomBytes(8).length, 8);
    expect(randomBytes(32).length, 32);
  });

  test('two calls differ (overwhelmingly likely)', () {
    expect(randomBytes(16), isNot(equals(randomBytes(16))));
  });
}
```

- [ ] **Step 3: Run test to verify it fails**

Run: `flutter test test/core/crypto/random_bytes_test.dart`
Expected: FAIL — `Error: Couldn't resolve the package 'bluetooth_chat/core/crypto/random_bytes.dart'` (file missing)

- [ ] **Step 4: Implement**

Create `lib/core/crypto/random_bytes.dart`:

```dart
import 'dart:math';
import 'dart:typed_data';

final Random _secure = Random.secure();

/// Cryptographically secure random bytes.
Uint8List randomBytes(int length) {
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = _secure.nextInt(256);
  }
  return out;
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `flutter test test/core/crypto/random_bytes_test.dart`
Expected: `All tests passed!`

- [ ] **Step 6: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/core test/core
git commit -m "feat(core): add cryptography dep and secure random helper

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: DeviceId value type

**Files:**
- Create: `lib/core/identity/device_id.dart`
- Test: `test/core/identity/device_id_test.dart`

**Interfaces:**
- Produces: `class DeviceId` — immutable 8-byte id. Members: `DeviceId(Uint8List bytes)` (throws `ArgumentError` unless length == 8), `DeviceId.fromHex(String)`, `static final DeviceId broadcast` (all zeros), `Uint8List get bytes`, `String get hex`, `bool get isBroadcast`, value equality + `hashCode`, `toString()` → hex.

- [ ] **Step 1: Write the failing test**

Create `test/core/identity/device_id_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';

void main() {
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/identity/device_id_test.dart`
Expected: FAIL — package path unresolved (file missing)

- [ ] **Step 3: Implement**

Create `lib/core/identity/device_id.dart`:

```dart
import 'dart:typed_data';

/// 8-byte device identifier: first 8 bytes of SHA-256(Ed25519 public key).
/// All-zero id addresses a broadcast (spec §6).
class DeviceId {
  static const int length = 8;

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
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/identity/device_id_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git add lib/core/identity/device_id.dart test/core/identity/device_id_test.dart
git commit -m "feat(core): DeviceId value type

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: Identity (keypairs + fingerprint)

**Files:**
- Create: `lib/core/identity/identity.dart`
- Test: `test/core/identity/identity_test.dart`

**Interfaces:**
- Consumes: `DeviceId` (Task 2).
- Produces: `class Identity` with `static Future<Identity> generate({required String displayName})`; fields `SimpleKeyPair ed25519KeyPair`, `SimpleKeyPair x25519KeyPair`, `String displayName`; getters `Future<Uint8List> ed25519PublicBytes`, `Future<Uint8List> x25519PublicBytes`, `Future<DeviceId> deviceId`. Also top-level `Future<DeviceId> deviceIdForPublicKey(Uint8List ed25519PublicBytes)` — first 8 bytes of SHA-256 of the key (spec §5); used by ANNOUNCE self-verification (Task 9).

- [ ] **Step 1: Write the failing test**

Create `test/core/identity/identity_test.dart`:

```dart
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';

void main() {
  test('generates 32-byte public keys and a display name', () async {
    final id = await Identity.generate(displayName: 'Alice');
    expect((await id.ed25519PublicBytes).length, 32);
    expect((await id.x25519PublicBytes).length, 32);
    expect(id.displayName, 'Alice');
  });

  test('deviceId is first 8 bytes of SHA-256 of ed25519 public key', () async {
    final id = await Identity.generate(displayName: 'Alice');
    final pub = await id.ed25519PublicBytes;
    final hash = await Sha256().hash(pub);
    expect((await id.deviceId).bytes, hash.bytes.sublist(0, 8));
    expect(await deviceIdForPublicKey(pub), await id.deviceId);
  });

  test('two identities differ', () async {
    final a = await Identity.generate(displayName: 'A');
    final b = await Identity.generate(displayName: 'B');
    expect(await a.deviceId, isNot(equals(await b.deviceId)));
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/identity/identity_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement**

Create `lib/core/identity/identity.dart`:

```dart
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
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/identity/identity_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git add lib/core/identity/identity.dart test/core/identity/identity_test.dart
git commit -m "feat(core): Identity with Ed25519/X25519 keypairs and fingerprint DeviceId

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: Ed25519 signer

**Files:**
- Create: `lib/core/crypto/signer.dart`
- Test: `test/core/crypto/signer_test.dart`

**Interfaces:**
- Consumes: `Identity.ed25519KeyPair` (Task 3).
- Produces: `class Signer` — `Future<Uint8List> sign(Uint8List bytes, SimpleKeyPair keyPair)` (64-byte detached signature) and `Future<bool> verify(Uint8List bytes, {required Uint8List signature, required Uint8List publicKey})`. Used by PacketBuilder (Task 6) and MeshRouter (Task 12).

- [ ] **Step 1: Write the failing test**

Create `test/core/crypto/signer_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/crypto/signer.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';

void main() {
  test('sign/verify round-trip; 64-byte signature', () async {
    final id = await Identity.generate(displayName: 'A');
    final msg = Uint8List.fromList(List.generate(100, (i) => i));
    final sig = await const Signer().sign(msg, id.ed25519KeyPair);
    expect(sig.length, 64);
    expect(
      await const Signer().verify(msg,
          signature: sig, publicKey: await id.ed25519PublicBytes),
      isTrue,
    );
  });

  test('rejects tampered message and wrong key', () async {
    final a = await Identity.generate(displayName: 'A');
    final b = await Identity.generate(displayName: 'B');
    final msg = Uint8List.fromList([1, 2, 3]);
    final sig = await const Signer().sign(msg, a.ed25519KeyPair);

    final tampered = Uint8List.fromList([1, 2, 4]);
    expect(
      await const Signer().verify(tampered,
          signature: sig, publicKey: await a.ed25519PublicBytes),
      isFalse,
    );
    expect(
      await const Signer().verify(msg,
          signature: sig, publicKey: await b.ed25519PublicBytes),
      isFalse,
    );
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/crypto/signer_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement**

Create `lib/core/crypto/signer.dart`:

```dart
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Detached Ed25519 signatures (spec §6: 64-byte trailer on every packet).
class Signer {
  const Signer();

  Future<Uint8List> sign(Uint8List bytes, SimpleKeyPair keyPair) async {
    final sig = await Ed25519().sign(bytes, keyPair: keyPair);
    return Uint8List.fromList(sig.bytes);
  }

  Future<bool> verify(
    Uint8List bytes, {
    required Uint8List signature,
    required Uint8List publicKey,
  }) {
    return Ed25519().verify(
      bytes,
      signature: Signature(
        signature,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/crypto/signer_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git add lib/core/crypto/signer.dart test/core/crypto/signer_test.dart
git commit -m "feat(core): Ed25519 detached signer

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: Packet model + binary codec

**Files:**
- Create: `lib/core/protocol/packet.dart`
- Create: `lib/core/protocol/packet_codec.dart`
- Test: `test/core/protocol/packet_codec_test.dart`

**Interfaces:**
- Consumes: `DeviceId` (Task 2).
- Produces:
  - `enum PacketType { announce(0x01), message(0x02), broadcast(0x03), delivered(0x04), fileOffer(0x10), fileAccept(0x11), fileChunk(0x12), fileAck(0x13), fileComplete(0x14), fileCancel(0x15), fragment(0x20) }` with `int get wire` and `static PacketType fromWire(int)`.
  - `class Packet` — immutable fields: `int version, PacketType type, int ttl, int flags, Uint8List messageId (8), DeviceId senderId, DeviceId recipientId, int timestamp, Uint8List payload, Uint8List signature (64)`; `Packet copyWith({int? ttl, Uint8List? signature})`; `bool get isBroadcast`. Flag constants: `class PacketFlags { static const encrypted = 0x01; static const fragment = 0x02; static const storedForward = 0x04; }`
  - `class PacketCodec` — `Uint8List encode(Packet)`, `Packet decode(Uint8List)` (throws `PacketFormatException` on malformed input), `Uint8List signingBytes(Packet)` (header+payload, no signature, TTL byte zeroed), `static const int headerLength = 34; static const int signatureLength = 64; static const int maxPayload = 65535;`
  - `class PacketFormatException implements Exception { final String message; }`

- [ ] **Step 1: Write the failing test**

Create `test/core/protocol/packet_codec_test.dart`:

```dart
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
      senderId: DeviceId.fromHex('aabbccddeeff0011'),
      recipientId: DeviceId.fromHex('1100ffeeddccbbaa'),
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

  test('encoded length = 34 + payload + 64', () {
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

    final badLen = Uint8List.fromList(full)..[32] = 200; // claims 200-byte payload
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
      senderId: DeviceId.fromHex('aabbccddeeff0011'),
      recipientId: DeviceId.broadcast,
      timestamp: 0,
      payload: Uint8List(0),
      signature: Uint8List(64),
    );
    expect(codec.decode(codec.encode(p)).isBroadcast, isTrue);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/protocol/packet_codec_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement the model**

Create `lib/core/protocol/packet.dart`:

```dart
import 'dart:typed_data';

import '../identity/device_id.dart';

/// Wire packet types (spec §6).
enum PacketType {
  announce(0x01),
  message(0x02),
  broadcast(0x03),
  delivered(0x04),
  fileOffer(0x10),
  fileAccept(0x11),
  fileChunk(0x12),
  fileAck(0x13),
  fileComplete(0x14),
  fileCancel(0x15),
  fragment(0x20);

  const PacketType(this.wire);
  final int wire;

  static PacketType? fromWire(int value) {
    for (final t in PacketType.values) {
      if (t.wire == value) return t;
    }
    return null;
  }
}

/// Packet flag bits (spec §6).
class PacketFlags {
  static const int encrypted = 0x01;
  static const int fragment = 0x02;
  static const int storedForward = 0x04;
}

/// Immutable wire packet (spec §6 layout).
class Packet {
  final int version;
  final PacketType type;
  final int ttl;
  final int flags;
  final Uint8List messageId; // 8 bytes, random, dedup key
  final DeviceId senderId;
  final DeviceId recipientId;
  final int timestamp; // unix seconds
  final Uint8List payload;
  final Uint8List signature; // 64 bytes

  Packet({
    required this.version,
    required this.type,
    required this.ttl,
    required this.flags,
    required this.messageId,
    required this.senderId,
    required this.recipientId,
    required this.timestamp,
    required this.payload,
    required this.signature,
  }) {
    if (messageId.length != 8) {
      throw ArgumentError('messageId must be 8 bytes');
    }
    if (signature.length != 64) {
      throw ArgumentError('signature must be 64 bytes');
    }
  }

  bool get isBroadcast => recipientId.isBroadcast;

  Packet copyWith({int? ttl, Uint8List? signature}) => Packet(
        version: version,
        type: type,
        ttl: ttl ?? this.ttl,
        flags: flags,
        messageId: messageId,
        senderId: senderId,
        recipientId: recipientId,
        timestamp: timestamp,
        payload: payload,
        signature: signature ?? this.signature,
      );
}
```

- [ ] **Step 4: Implement the codec**

Create `lib/core/protocol/packet_codec.dart`:

```dart
import 'dart:typed_data';

import '../identity/device_id.dart';
import 'packet.dart';

class PacketFormatException implements Exception {
  final String message;
  PacketFormatException(this.message);
  @override
  String toString() => 'PacketFormatException: $message';
}

/// Binary codec for the spec §6 layout (little-endian).
class PacketCodec {
  static const int headerLength = 34;
  static const int signatureLength = 64;
  static const int maxPayload = 65535;
  static const int version = 1;

  const PacketCodec();

  Uint8List encode(Packet p) {
    final out = Uint8List(headerLength + p.payload.length + signatureLength);
    final bd = ByteData.view(out.buffer);
    out[0] = p.version;
    out[1] = p.type.wire;
    out[2] = p.ttl;
    out[3] = p.flags;
    out.setRange(4, 12, p.messageId);
    out.setRange(12, 20, p.senderId.bytes);
    out.setRange(20, 28, p.recipientId.bytes);
    bd.setUint32(28, p.timestamp, Endian.little);
    bd.setUint16(32, p.payload.length, Endian.little);
    out.setRange(headerLength, headerLength + p.payload.length, p.payload);
    out.setRange(headerLength + p.payload.length, out.length, p.signature);
    return out;
  }

  Packet decode(Uint8List bytes) {
    if (bytes.length < headerLength + signatureLength) {
      throw PacketFormatException('too short: ${bytes.length}');
    }
    if (bytes[0] != version) {
      throw PacketFormatException('unsupported version ${bytes[0]}');
    }
    final type = PacketType.fromWire(bytes[1]);
    if (type == null) {
      throw PacketFormatException('unknown type 0x${bytes[1].toRadixString(16)}');
    }
    final bd = ByteData.sublistView(bytes);
    final payloadLength = bd.getUint16(32, Endian.little);
    if (bytes.length != headerLength + payloadLength + signatureLength) {
      throw PacketFormatException(
          'length mismatch: field says $payloadLength, have ${bytes.length}');
    }
    return Packet(
      version: bytes[0],
      type: type,
      ttl: bytes[2],
      flags: bytes[3],
      messageId: Uint8List.fromList(bytes.sublist(4, 12)),
      senderId: DeviceId(Uint8List.fromList(bytes.sublist(12, 20))),
      recipientId: DeviceId(Uint8List.fromList(bytes.sublist(20, 28))),
      timestamp: bd.getUint32(28, Endian.little),
      payload: Uint8List.fromList(
          bytes.sublist(headerLength, headerLength + payloadLength)),
      signature: Uint8List.fromList(
          bytes.sublist(headerLength + payloadLength)),
    );
  }

  /// Bytes covered by the signature: header+payload with TTL zeroed,
  /// signature excluded (spec §6 — relays may decrement TTL).
  Uint8List signingBytes(Packet p) {
    final encoded = encode(p);
    final view =
        Uint8List.fromList(encoded.sublist(0, headerLength + p.payload.length));
    view[2] = 0;
    return view;
  }
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `flutter test test/core/protocol/packet_codec_test.dart`
Expected: `All tests passed!`

- [ ] **Step 6: Commit**

```bash
git add lib/core/protocol test/core/protocol
git commit -m "feat(core): Packet model and binary codec with malformed-input rejection

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 6: PacketBuilder (build + sign + verify)

**Files:**
- Create: `lib/core/protocol/packet_builder.dart`
- Test: `test/core/protocol/packet_builder_test.dart`

**Interfaces:**
- Consumes: `Identity` (Task 3), `Signer` (Task 4), `Packet`/`PacketCodec` (Task 5), `randomBytes` (Task 1).
- Produces: `class PacketBuilder` —
  - `PacketBuilder(this.identity, {this.maxTtl = 7, int Function()? clock})` (`clock` returns unix seconds; defaults to wall clock — inject a fake in tests)
  - `Future<Packet> build({required PacketType type, required DeviceId recipient, required Uint8List payload, int flags = 0})` — fills version/ttl/messageId(random)/senderId/timestamp, signs.
  - `Future<bool> verifyPacket(Packet p, Uint8List senderEd25519PublicKey)` — verifies signature over `signingBytes`.

- [ ] **Step 1: Write the failing test**

Create `test/core/protocol/packet_builder_test.dart`:

```dart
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
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/protocol/packet_builder_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement**

Create `lib/core/protocol/packet_builder.dart`:

```dart
import 'dart:typed_data';

import '../crypto/random_bytes.dart';
import '../crypto/signer.dart';
import '../identity/device_id.dart';
import '../identity/identity.dart';
import 'packet.dart';
import 'packet_codec.dart';

/// Builds signed outbound packets and verifies inbound ones (spec §6).
class PacketBuilder {
  final Identity identity;
  final int maxTtl;
  final int Function() _clock;

  static const _codec = PacketCodec();
  static const _signer = Signer();

  PacketBuilder(this.identity, {this.maxTtl = 7, int Function()? clock})
      : _clock = clock ??
            (() => DateTime.now().millisecondsSinceEpoch ~/ 1000);

  Future<Packet> build({
    required PacketType type,
    required DeviceId recipient,
    required Uint8List payload,
    int flags = 0,
  }) async {
    final unsigned = Packet(
      version: PacketCodec.version,
      type: type,
      ttl: maxTtl,
      flags: flags,
      messageId: randomBytes(8),
      senderId: await identity.deviceId,
      recipientId: recipient,
      timestamp: _clock(),
      payload: payload,
      signature: Uint8List(PacketCodec.signatureLength),
    );
    final signature = await _signer.sign(
        _codec.signingBytes(unsigned), identity.ed25519KeyPair);
    return unsigned.copyWith(signature: signature);
  }

  Future<bool> verifyPacket(
      Packet p, Uint8List senderEd25519PublicKey) {
    return _signer.verify(
      _codec.signingBytes(p),
      signature: p.signature,
      publicKey: senderEd25519PublicKey,
    );
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/protocol/packet_builder_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git add lib/core/protocol/packet_builder.dart test/core/protocol/packet_builder_test.dart
git commit -m "feat(core): PacketBuilder signing and verification with TTL-safe signatures

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 7: CryptoBox (E2E DM encryption)

**Files:**
- Create: `lib/core/crypto/crypto_box.dart`
- Test: `test/core/crypto/crypto_box_test.dart`

**Interfaces:**
- Consumes: `Identity.x25519KeyPair` (Task 3), `randomBytes` (Task 1).
- Produces: `class CryptoBox` —
  - `Future<Uint8List> encryptFor({required Uint8List recipientX25519PublicKey, required Uint8List plaintext, required Uint8List aad})` → `ephPub(32) ‖ nonce(12) ‖ ciphertext ‖ mac(16)` (spec §7)
  - `Future<Uint8List> decrypt({required SimpleKeyPair myX25519KeyPair, required Uint8List box, required Uint8List aad})` — throws `SecretBoxAuthenticationError` (from `cryptography`) on tamper/wrong key/wrong AAD, `ArgumentError` if `box` is shorter than 60 bytes.
  - `static Uint8List aadFor(Packet p)` — `messageId(8) ‖ senderId(8) ‖ recipientId(8) ‖ timestampLE(4)`; used by MeshRouter/ChatService when sealing/opening DM payloads.

- [ ] **Step 1: Write the failing test**

Create `test/core/crypto/crypto_box_test.dart`:

```dart
import 'dart:convert';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/crypto/crypto_box.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';

void main() {
  late Identity alice;
  late Identity bob;
  late Identity eve;
  final box = CryptoBox();
  final aad = Uint8List.fromList(List.generate(28, (i) => i));

  setUp(() async {
    alice = await Identity.generate(displayName: 'Alice');
    bob = await Identity.generate(displayName: 'Bob');
    eve = await Identity.generate(displayName: 'Eve');
  });

  test('encrypt/decrypt round-trip', () async {
    final sealed = await box.encryptFor(
      recipientX25519PublicKey: await bob.x25519PublicBytes,
      plaintext: Uint8List.fromList(utf8.encode('hello bob')),
      aad: aad,
    );
    final opened = await box.decrypt(
      myX25519KeyPair: bob.x25519KeyPair,
      box: sealed,
      aad: aad,
    );
    expect(utf8.decode(opened), 'hello bob');
  });

  test('layout: ephPub(32) + nonce(12) + ct + mac(16)', () async {
    final sealed = await box.encryptFor(
      recipientX25519PublicKey: await bob.x25519PublicBytes,
      plaintext: Uint8List.fromList([1, 2, 3, 4, 5]),
      aad: aad,
    );
    expect(sealed.length, 32 + 12 + 5 + 16);
  });

  test('two encryptions of same plaintext differ (fresh eph key + nonce)',
      () async {
    final pt = Uint8List.fromList([7, 7, 7]);
    final a = await box.encryptFor(
        recipientX25519PublicKey: await bob.x25519PublicBytes,
        plaintext: pt,
        aad: aad);
    final b = await box.encryptFor(
        recipientX25519PublicKey: await bob.x25519PublicBytes,
        plaintext: pt,
        aad: aad);
    expect(a, isNot(equals(b)));
  });

  test('wrong recipient cannot decrypt', () async {
    final sealed = await box.encryptFor(
      recipientX25519PublicKey: await bob.x25519PublicBytes,
      plaintext: Uint8List.fromList([1]),
      aad: aad,
    );
    expect(
      () => box.decrypt(
          myX25519KeyPair: eve.x25519KeyPair, box: sealed, aad: aad),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test('tampered ciphertext and wrong AAD are rejected', () async {
    final sealed = await box.encryptFor(
      recipientX25519PublicKey: await bob.x25519PublicBytes,
      plaintext: Uint8List.fromList([1, 2, 3]),
      aad: aad,
    );
    final tampered = Uint8List.fromList(sealed);
    tampered[50] ^= 0xff;
    expect(
      () => box.decrypt(
          myX25519KeyPair: bob.x25519KeyPair, box: tampered, aad: aad),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
    final wrongAad = Uint8List.fromList(List.generate(28, (i) => i + 1));
    expect(
      () => box.decrypt(
          myX25519KeyPair: bob.x25519KeyPair, box: sealed, aad: wrongAad),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });

  test('rejects boxes shorter than minimum', () async {
    expect(
      () => box.decrypt(
          myX25519KeyPair: bob.x25519KeyPair,
          box: Uint8List(59),
          aad: aad),
      throwsArgumentError,
    );
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/crypto/crypto_box_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement**

Create `lib/core/crypto/crypto_box.dart`:

```dart
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../protocol/packet.dart';
import 'random_bytes.dart';

/// E2E DM encryption (spec §7): per-message ephemeral X25519 → ECDH with the
/// recipient's static X25519 key → HKDF-SHA256 → ChaCha20-Poly1305.
/// Box layout: ephPub(32) ‖ nonce(12) ‖ ciphertext ‖ mac(16).
class CryptoBox {
  static const int _ephLen = 32;
  static const int _nonceLen = 12;
  static const int _macLen = 16;
  static const int minBoxLength = _ephLen + _nonceLen + _macLen;

  final _x25519 = X25519();
  final _aead = Chacha20.poly1305Aead();
  final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  static final Uint8List _hkdfInfo =
      Uint8List.fromList('btchat-dm-v1'.codeUnits);

  /// AAD binding a DM box to its packet envelope (spec §7).
  static Uint8List aadFor(Packet p) {
    final out = BytesBuilder()
      ..add(p.messageId)
      ..add(p.senderId.bytes)
      ..add(p.recipientId.bytes)
      ..add(Uint8List(4)
        ..buffer.asByteData().setUint32(0, p.timestamp, Endian.little));
    return out.toBytes();
  }

  Future<SecretKey> _deriveKey(
      SimpleKeyPair local, SimplePublicKey remote) async {
    final shared =
        await _x25519.sharedSecretKey(keyPair: local, remotePublicKey: remote);
    return _hkdf.deriveKey(secretKey: shared, info: _hkdfInfo);
  }

  Future<Uint8List> encryptFor({
    required Uint8List recipientX25519PublicKey,
    required Uint8List plaintext,
    required Uint8List aad,
  }) async {
    final ephemeral = await _x25519.newKeyPair();
    final key = await _deriveKey(
      ephemeral,
      SimplePublicKey(recipientX25519PublicKey, type: KeyPairType.x25519),
    );
    final nonce = randomBytes(_nonceLen);
    final sb = await _aead.encrypt(plaintext,
        secretKey: key, nonce: nonce, aad: aad);
    final ephPub = (await ephemeral.extractPublicKey()).bytes;
    return (BytesBuilder()
          ..add(ephPub)
          ..add(nonce)
          ..add(sb.cipherText)
          ..add(sb.mac.bytes))
        .toBytes();
  }

  Future<Uint8List> decrypt({
    required SimpleKeyPair myX25519KeyPair,
    required Uint8List box,
    required Uint8List aad,
  }) async {
    if (box.length < minBoxLength) {
      throw ArgumentError.value(
          box.length, 'box', 'shorter than $minBoxLength bytes');
    }
    final ephPub = box.sublist(0, _ephLen);
    final nonce = box.sublist(_ephLen, _ephLen + _nonceLen);
    final cipherText = box.sublist(_ephLen + _nonceLen, box.length - _macLen);
    final mac = box.sublist(box.length - _macLen);
    final key = await _deriveKey(
      myX25519KeyPair,
      SimplePublicKey(ephPub, type: KeyPairType.x25519),
    );
    final clear = await _aead.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      secretKey: key,
      aad: aad,
    );
    return Uint8List.fromList(clear);
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/crypto/crypto_box_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git add lib/core/crypto/crypto_box.dart test/core/crypto/crypto_box_test.dart
git commit -m "feat(core): CryptoBox E2E encryption (ephemeral X25519 + HKDF + ChaCha20-Poly1305)

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 8: DedupCache

**Files:**
- Create: `lib/core/mesh/dedup_cache.dart`
- Test: `test/core/mesh/dedup_cache_test.dart`

**Interfaces:**
- Consumes: nothing from earlier tasks (keys are raw 8-byte `Uint8List` message ids).
- Produces: `class DedupCache` — `DedupCache({int capacity = 10000, Duration expiry = const Duration(hours: 12), DateTime Function()? clock})`; `bool checkAndAdd(Uint8List messageId)` returns **true if the id was already present (duplicate)**, false if newly added; `int get length`. LRU eviction at capacity; entries older than `expiry` count as absent.

- [ ] **Step 1: Write the failing test**

Create `test/core/mesh/dedup_cache_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/mesh/dedup_cache.dart';

Uint8List id(int n) {
  final b = Uint8List(8);
  b.buffer.asByteData().setUint64(0, n, Endian.little);
  return b;
}

void main() {
  test('first sight is not a duplicate, second is', () {
    final cache = DedupCache();
    expect(cache.checkAndAdd(id(1)), isFalse);
    expect(cache.checkAndAdd(id(1)), isTrue);
    expect(cache.checkAndAdd(id(2)), isFalse);
  });

  test('evicts oldest beyond capacity', () {
    final cache = DedupCache(capacity: 3);
    cache.checkAndAdd(id(1));
    cache.checkAndAdd(id(2));
    cache.checkAndAdd(id(3));
    cache.checkAndAdd(id(4)); // evicts 1
    expect(cache.length, 3);
    expect(cache.checkAndAdd(id(1)), isFalse); // forgotten → re-added
    expect(cache.checkAndAdd(id(4)), isTrue); // still known
  });

  test('entries expire', () {
    var now = DateTime.utc(2026, 1, 1);
    final cache = DedupCache(
        expiry: const Duration(hours: 12), clock: () => now);
    cache.checkAndAdd(id(1));
    now = now.add(const Duration(hours: 11));
    expect(cache.checkAndAdd(id(1)), isTrue); // still fresh
    now = now.add(const Duration(hours: 2)); // 13h after insert… but
    // checkAndAdd above refreshed nothing: expiry counts from insertion.
    expect(cache.checkAndAdd(id(1)), isFalse); // expired → treated as new
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/mesh/dedup_cache_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement**

Create `lib/core/mesh/dedup_cache.dart`:

```dart
import 'dart:collection';
import 'dart:typed_data';

/// Seen-message cache for flood dedup (spec §8): LRU, capacity 10 000,
/// 12 h expiry. Keys are 8-byte message ids.
class DedupCache {
  final int capacity;
  final Duration expiry;
  final DateTime Function() _clock;

  // hex key → insertion time; LinkedHashMap preserves insertion order (LRU).
  final LinkedHashMap<String, DateTime> _entries = LinkedHashMap();

  DedupCache({
    this.capacity = 10000,
    this.expiry = const Duration(hours: 12),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static String _key(Uint8List messageId) =>
      messageId.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Returns true if [messageId] was already seen (fresh), false if new.
  /// New and expired ids are (re)inserted with the current time.
  bool checkAndAdd(Uint8List messageId) {
    final key = _key(messageId);
    final now = _clock();
    final seenAt = _entries[key];
    if (seenAt != null && now.difference(seenAt) < expiry) {
      return true;
    }
    _entries.remove(key); // drop expired entry (if any) before re-insert
    _entries[key] = now;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
    return false;
  }

  int get length => _entries.length;
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/mesh/dedup_cache_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
git add lib/core/mesh/dedup_cache.dart test/core/mesh/dedup_cache_test.dart
git commit -m "feat(core): LRU+TTL dedup cache for flood suppression

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 9: ANNOUNCE payload codec + ContactStore

**Files:**
- Create: `lib/core/protocol/announce_payload.dart`
- Create: `lib/core/mesh/contact_store.dart`
- Test: `test/core/protocol/announce_payload_test.dart`
- Test: `test/core/mesh/contact_store_test.dart`

**Interfaces:**
- Consumes: `DeviceId`, `deviceIdForPublicKey` (Tasks 2–3).
- Produces:
  - `class AnnouncePayload` — fields `Uint8List ed25519PublicKey (32)`, `Uint8List x25519PublicKey (32)`, `String displayName`; `Uint8List encode()` → `edPub(32) ‖ xPub(32) ‖ utf8(name)`; `static AnnouncePayload decode(Uint8List)` (throws `PacketFormatException` if < 64 bytes or name not valid UTF-8); `Future<bool> matchesSender(DeviceId senderId)` — self-verification: senderId must equal `deviceIdForPublicKey(ed25519PublicKey)` (spec §8).
  - `class Contact` — `DeviceId id`, `Uint8List ed25519PublicKey`, `Uint8List x25519PublicKey`, `String displayName`, `DateTime lastSeenAt`.
  - `class ContactStore` — `ContactStore({DateTime Function()? clock})`; `void upsertFromAnnounce(DeviceId id, AnnouncePayload payload)` (updates lastSeenAt); `Contact? byId(DeviceId id)`; `Uint8List? ed25519For(DeviceId id)`; `Uint8List? x25519For(DeviceId id)`; `List<Contact> get all`; `DateTime? lastSeen(DeviceId id)`. In-memory for P1; P2 swaps in a drift-backed implementation behind the same API.

- [ ] **Step 1: Write the failing AnnouncePayload test**

Create `test/core/protocol/announce_payload_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';

void main() {
  test('encode/decode round-trip', () async {
    final id = await Identity.generate(displayName: 'Alice ✨');
    final payload = AnnouncePayload(
      ed25519PublicKey: await id.ed25519PublicBytes,
      x25519PublicKey: await id.x25519PublicBytes,
      displayName: 'Alice ✨',
    );
    final decoded = AnnouncePayload.decode(payload.encode());
    expect(decoded.ed25519PublicKey, payload.ed25519PublicKey);
    expect(decoded.x25519PublicKey, payload.x25519PublicKey);
    expect(decoded.displayName, 'Alice ✨');
  });

  test('rejects short payloads', () {
    expect(() => AnnouncePayload.decode(Uint8List(63)),
        throwsA(isA<PacketFormatException>()));
  });

  test('matchesSender: true for own id, false for someone else', () async {
    final alice = await Identity.generate(displayName: 'Alice');
    final payload = AnnouncePayload(
      ed25519PublicKey: await alice.ed25519PublicBytes,
      x25519PublicKey: await alice.x25519PublicBytes,
      displayName: 'Alice',
    );
    expect(await payload.matchesSender(await alice.deviceId), isTrue);
    expect(
        await payload.matchesSender(DeviceId.fromHex('0102030405060708')),
        isFalse);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/protocol/announce_payload_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement AnnouncePayload**

Create `lib/core/protocol/announce_payload.dart`:

```dart
import 'dart:convert';
import 'dart:typed_data';

import '../identity/device_id.dart';
import '../identity/identity.dart';
import 'packet_codec.dart';

/// ANNOUNCE payload (spec §5/§8): edPub(32) ‖ xPub(32) ‖ utf8(displayName).
/// Self-verifying: the packet's senderId must be the fingerprint of edPub.
class AnnouncePayload {
  final Uint8List ed25519PublicKey;
  final Uint8List x25519PublicKey;
  final String displayName;

  AnnouncePayload({
    required this.ed25519PublicKey,
    required this.x25519PublicKey,
    required this.displayName,
  }) {
    if (ed25519PublicKey.length != 32 || x25519PublicKey.length != 32) {
      throw ArgumentError('public keys must be 32 bytes');
    }
  }

  Uint8List encode() => (BytesBuilder()
        ..add(ed25519PublicKey)
        ..add(x25519PublicKey)
        ..add(utf8.encode(displayName)))
      .toBytes();

  static AnnouncePayload decode(Uint8List bytes) {
    if (bytes.length < 64) {
      throw PacketFormatException('announce too short: ${bytes.length}');
    }
    final String name;
    try {
      name = utf8.decode(bytes.sublist(64));
    } on FormatException {
      throw PacketFormatException('announce name is not valid UTF-8');
    }
    return AnnouncePayload(
      ed25519PublicKey: Uint8List.fromList(bytes.sublist(0, 32)),
      x25519PublicKey: Uint8List.fromList(bytes.sublist(32, 64)),
      displayName: name,
    );
  }

  Future<bool> matchesSender(DeviceId senderId) async =>
      await deviceIdForPublicKey(ed25519PublicKey) == senderId;
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/protocol/announce_payload_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Write the failing ContactStore test**

Create `test/core/mesh/contact_store_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';

Future<AnnouncePayload> payloadFor(Identity id) async => AnnouncePayload(
      ed25519PublicKey: await id.ed25519PublicBytes,
      x25519PublicKey: await id.x25519PublicBytes,
      displayName: id.displayName,
    );

void main() {
  test('upsert stores keys, name and lastSeen; byId/ed25519For/x25519For',
      () async {
    var now = DateTime.utc(2026, 1, 1);
    final store = ContactStore(clock: () => now);
    final alice = await Identity.generate(displayName: 'Alice');
    final aliceId = await alice.deviceId;

    store.upsertFromAnnounce(aliceId, await payloadFor(alice));
    expect(store.byId(aliceId)!.displayName, 'Alice');
    expect(store.ed25519For(aliceId), await alice.ed25519PublicBytes);
    expect(store.x25519For(aliceId), await alice.x25519PublicBytes);
    expect(store.lastSeen(aliceId), DateTime.utc(2026, 1, 1));
    expect(store.all.length, 1);

    now = DateTime.utc(2026, 1, 2);
    store.upsertFromAnnounce(aliceId, await payloadFor(alice));
    expect(store.lastSeen(aliceId), DateTime.utc(2026, 1, 2));
    expect(store.all.length, 1); // updated, not duplicated
  });

  test('unknown id returns nulls', () async {
    final store = ContactStore();
    final ghost = await (await Identity.generate(displayName: 'G')).deviceId;
    expect(store.byId(ghost), isNull);
    expect(store.ed25519For(ghost), isNull);
    expect(store.x25519For(ghost), isNull);
    expect(store.lastSeen(ghost), isNull);
  });
}
```

- [ ] **Step 6: Run test to verify it fails**

Run: `flutter test test/core/mesh/contact_store_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 7: Implement ContactStore**

Create `lib/core/mesh/contact_store.dart`:

```dart
import 'dart:typed_data';

import '../identity/device_id.dart';
import '../protocol/announce_payload.dart';

class Contact {
  final DeviceId id;
  final Uint8List ed25519PublicKey;
  final Uint8List x25519PublicKey;
  final String displayName;
  final DateTime lastSeenAt;

  Contact({
    required this.id,
    required this.ed25519PublicKey,
    required this.x25519PublicKey,
    required this.displayName,
    required this.lastSeenAt,
  });
}

/// Known peers' public keys, learned from verified ANNOUNCEs (spec §5).
/// In-memory for Phase 1; Phase 2 adds a drift-backed store with this API.
class ContactStore {
  final DateTime Function() _clock;
  final Map<String, Contact> _byHex = {};

  ContactStore({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  void upsertFromAnnounce(DeviceId id, AnnouncePayload payload) {
    _byHex[id.hex] = Contact(
      id: id,
      ed25519PublicKey: payload.ed25519PublicKey,
      x25519PublicKey: payload.x25519PublicKey,
      displayName: payload.displayName,
      lastSeenAt: _clock(),
    );
  }

  Contact? byId(DeviceId id) => _byHex[id.hex];
  Uint8List? ed25519For(DeviceId id) => _byHex[id.hex]?.ed25519PublicKey;
  Uint8List? x25519For(DeviceId id) => _byHex[id.hex]?.x25519PublicKey;
  DateTime? lastSeen(DeviceId id) => _byHex[id.hex]?.lastSeenAt;
  List<Contact> get all => List.unmodifiable(_byHex.values);
}
```

- [ ] **Step 8: Run test to verify it passes**

Run: `flutter test test/core/mesh/contact_store_test.dart`
Expected: `All tests passed!`

- [ ] **Step 9: Commit**

```bash
git add lib/core/protocol/announce_payload.dart lib/core/mesh/contact_store.dart \
  test/core/protocol/announce_payload_test.dart test/core/mesh/contact_store_test.dart
git commit -m "feat(core): self-verifying ANNOUNCE payload and ContactStore

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 10: Transport interface + in-memory simulated network

**Files:**
- Create: `lib/core/transport/transport.dart`
- Create: `test/support/in_memory_network.dart`
- Test: `test/support/in_memory_network_test.dart`

**Interfaces:**
- Consumes: nothing from earlier tasks (frames are opaque bytes at this layer).
- Produces:
  - `typedef PeerId = String;` (a transport-level address — BLE MAC later; node name in tests)
  - `class PeerEvent { final PeerId peer; final bool connected; }`
  - `class InboundFrame { final PeerId from; final Uint8List bytes; }`
  - `abstract class Transport` — `Stream<PeerEvent> get peerEvents; Stream<InboundFrame> get inbound; Set<PeerId> get connectedPeers; Future<void> send(PeerId peer, Uint8List frame); int mtuFor(PeerId peer); Future<void> start(); Future<void> stop();` `send` to a non-connected peer throws `StateError`. (Spec §4.)
  - `class InMemoryNetwork` (test support) — `InMemoryTransport node(String name)` creates/returns a node; `void link(String a, String b)` / `void unlink(String a, String b)` connect/disconnect two nodes (emitting PeerEvents both sides); `int mtu` (default 512) returned by every `mtuFor`. Frames are delivered asynchronously (microtask) to the peer's `inbound` stream.
  - `class InMemoryTransport implements Transport` — one per node, created only via `InMemoryNetwork.node`.

- [ ] **Step 1: Write the failing test**

Create `test/support/in_memory_network_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'in_memory_network.dart';

void main() {
  test('linked nodes exchange frames and see connect events', () async {
    final net = InMemoryNetwork();
    final a = net.node('A');
    final b = net.node('B');

    final aEvents = <String>[];
    a.peerEvents.listen((e) => aEvents.add('${e.peer}:${e.connected}'));
    final bInbound = <InboundFrame>[];
    b.inbound.listen(bInbound.add);

    net.link('A', 'B');
    await pumpEventQueue();
    expect(aEvents, ['B:true']);
    expect(a.connectedPeers, {'B'});

    await a.send('B', Uint8List.fromList([1, 2, 3]));
    await pumpEventQueue();
    expect(bInbound.single.from, 'A');
    expect(bInbound.single.bytes, [1, 2, 3]);
  });

  test('unlink emits disconnect and blocks send', () async {
    final net = InMemoryNetwork();
    final a = net.node('A');
    net.node('B');
    net.link('A', 'B');
    await pumpEventQueue();

    net.unlink('A', 'B');
    await pumpEventQueue();
    expect(a.connectedPeers, isEmpty);
    expect(() => a.send('B', Uint8List(1)), throwsStateError);
  });

  test('mtuFor returns network mtu', () {
    final net = InMemoryNetwork()..mtu = 200;
    final a = net.node('A');
    net.node('B');
    net.link('A', 'B');
    expect(a.mtuFor('B'), 200);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/support/in_memory_network_test.dart`
Expected: FAIL — `in_memory_network.dart` missing

- [ ] **Step 3: Implement the Transport interface**

Create `lib/core/transport/transport.dart`:

```dart
import 'dart:typed_data';

/// Transport-level peer address (BLE address, RFCOMM MAC, node name in tests).
typedef PeerId = String;

class PeerEvent {
  final PeerId peer;
  final bool connected;
  const PeerEvent(this.peer, {required this.connected});
}

class InboundFrame {
  final PeerId from;
  final Uint8List bytes;
  const InboundFrame(this.from, this.bytes);
}

/// A duplex frame pipe to directly connected peers (spec §4).
/// Implementations: InMemoryNetwork (tests, P1), BLE (P2), RFCOMM (P3).
abstract class Transport {
  Stream<PeerEvent> get peerEvents;
  Stream<InboundFrame> get inbound;
  Set<PeerId> get connectedPeers;

  /// Throws [StateError] if [peer] is not currently connected.
  Future<void> send(PeerId peer, Uint8List frame);

  int mtuFor(PeerId peer);
  Future<void> start();
  Future<void> stop();
}
```

- [ ] **Step 4: Implement the in-memory network**

Create `test/support/in_memory_network.dart`:

```dart
import 'dart:async';
import 'dart:typed_data';

import 'package:bluetooth_chat/core/transport/transport.dart';

export 'package:bluetooth_chat/core/transport/transport.dart';

/// Simulated multi-node network for mesh tests (spec §14.2).
/// Topology is explicit: only linked nodes can exchange frames.
class InMemoryNetwork {
  final Map<String, InMemoryTransport> _nodes = {};
  int mtu = 512;

  InMemoryTransport node(String name) =>
      _nodes.putIfAbsent(name, () => InMemoryTransport._(name, this));

  void link(String a, String b) {
    _nodes[a]!._connect(b);
    _nodes[b]!._connect(a);
  }

  void unlink(String a, String b) {
    _nodes[a]!._disconnect(b);
    _nodes[b]!._disconnect(a);
  }

  void _deliver(String from, String to, Uint8List frame) {
    final target = _nodes[to];
    if (target == null || !target._peers.contains(from)) return;
    scheduleMicrotask(
        () => target._inbound.add(InboundFrame(from, frame)));
  }
}

class InMemoryTransport implements Transport {
  final String name;
  final InMemoryNetwork _net;
  final Set<PeerId> _peers = {};
  final _events = StreamController<PeerEvent>.broadcast(sync: false);
  final _inbound = StreamController<InboundFrame>.broadcast(sync: false);

  InMemoryTransport._(this.name, this._net);

  void _connect(String peer) {
    if (_peers.add(peer)) {
      _events.add(PeerEvent(peer, connected: true));
    }
  }

  void _disconnect(String peer) {
    if (_peers.remove(peer)) {
      _events.add(PeerEvent(peer, connected: false));
    }
  }

  @override
  Stream<PeerEvent> get peerEvents => _events.stream;

  @override
  Stream<InboundFrame> get inbound => _inbound.stream;

  @override
  Set<PeerId> get connectedPeers => Set.unmodifiable(_peers);

  @override
  Future<void> send(PeerId peer, Uint8List frame) async {
    if (!_peers.contains(peer)) {
      throw StateError('$name is not connected to $peer');
    }
    _net._deliver(name, peer, frame);
  }

  @override
  int mtuFor(PeerId peer) => _net.mtu;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {
    for (final p in List.of(_peers)) {
      _disconnect(p);
    }
  }
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `flutter test test/support/in_memory_network_test.dart`
Expected: `All tests passed!`

- [ ] **Step 6: Commit**

```bash
git add lib/core/transport/transport.dart test/support
git commit -m "feat(core): Transport interface and in-memory simulated network

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 11: Link framing + fragmentation

**Design note (spec refinement):** spec §6 listed `FRAGMENT` as a packet type. Implementing fragments as routed packets would force every hop to re-sign them. Instead, fragmentation lives at the **link layer**, below the packet codec: every frame on the wire gets a 1-byte kind prefix (`0x00` whole packet, `0x01` fragment), and the receiving hop reassembles before decoding — which is exactly the spec's "reassembled above the transport". `PacketType.fragment` stays reserved but unused. This task includes the one-line spec amendment.

**Files:**
- Create: `lib/core/protocol/fragmenter.dart`
- Modify: `docs/superpowers/specs/2026-07-21-bluetooth-mesh-chat-design.md` (fragmentation sentence in §6)
- Test: `test/core/protocol/fragmenter_test.dart`

**Interfaces:**
- Consumes: `PacketFormatException` (Task 5), `randomBytes` (Task 1), `PeerId` (Task 10).
- Produces:
  - `class LinkFramer` — `static const int kindPacket = 0x00; static const int kindFragment = 0x01; static const int fragmentHeaderLength = 13; static const int maxFragments = 1024;` and `List<Uint8List> frame(Uint8List packetBytes, int mtu)`. Whole-packet frame: `0x00 ‖ packetBytes` when it fits `mtu`; otherwise fragments `0x01 ‖ fragId(8) ‖ index(2,LE) ‖ count(2,LE) ‖ chunk`, each ≤ `mtu`. Throws `ArgumentError` if `mtu` too small (< 32) or fragment count would exceed `maxFragments`.
  - `class Reassembler` — `Reassembler({Duration timeout = const Duration(seconds: 30), DateTime Function()? clock})`; `Uint8List? accept(PeerId from, Uint8List frame)` → returns complete packet bytes (immediately for kind `0x00`, after last fragment otherwise), `null` while incomplete; throws `PacketFormatException` on malformed frames. Partial buffers are per `(from, fragId)` and are dropped after `timeout`.

- [ ] **Step 1: Write the failing test**

Create `test/core/protocol/fragmenter_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/protocol/fragmenter.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';

Uint8List bytesOf(int length) =>
    Uint8List.fromList(List.generate(length, (i) => i % 256));

void main() {
  final framer = LinkFramer();

  test('small payload → single whole-packet frame', () {
    final frames = framer.frame(bytesOf(100), 512);
    expect(frames.length, 1);
    expect(frames.single[0], LinkFramer.kindPacket);
    expect(frames.single.sublist(1), bytesOf(100));
  });

  test('large payload → fragments within mtu, reassembles in order', () {
    final original = bytesOf(1500);
    final frames = framer.frame(original, 512);
    expect(frames.length, greaterThan(1));
    for (final f in frames) {
      expect(f.length, lessThanOrEqualTo(512));
      expect(f[0], LinkFramer.kindFragment);
    }
    final re = Reassembler();
    Uint8List? out;
    for (final f in frames) {
      out = re.accept('peerA', f);
    }
    expect(out, original);
  });

  test('reassembles out of order', () {
    final original = bytesOf(1200);
    final frames = framer.frame(original, 200);
    final shuffled = [...frames.sublist(1), frames.first];
    final re = Reassembler();
    Uint8List? out;
    for (final f in shuffled) {
      out = re.accept('peerA', f);
    }
    expect(out, original);
  });

  test('fragments from different peers do not mix', () {
    final frames = framer.frame(bytesOf(1200), 200);
    final re = Reassembler();
    for (final f in frames.sublist(0, frames.length - 1)) {
      expect(re.accept('peerA', f), isNull);
    }
    // last fragment arrives from a different peer → no completion
    expect(re.accept('peerB', frames.last), isNull);
  });

  test('stale partial is dropped after timeout', () {
    var now = DateTime.utc(2026, 1, 1);
    final re = Reassembler(
        timeout: const Duration(seconds: 30), clock: () => now);
    final frames = framer.frame(bytesOf(1200), 200);
    expect(re.accept('peerA', frames.first), isNull);
    now = now.add(const Duration(seconds: 31));
    // remaining fragments complete nothing: partial expired
    Uint8List? out;
    for (final f in frames.sublist(1)) {
      out = re.accept('peerA', f);
    }
    expect(out, isNull);
  });

  test('malformed frames throw', () {
    final re = Reassembler();
    expect(() => re.accept('p', Uint8List(0)),
        throwsA(isA<PacketFormatException>()));
    expect(() => re.accept('p', Uint8List.fromList([0x07, 1, 2])),
        throwsA(isA<PacketFormatException>()));
    // fragment header truncated
    expect(() => re.accept('p', Uint8List.fromList([0x01, 1, 2, 3])),
        throwsA(isA<PacketFormatException>()));
  });

  test('mtu too small and oversize inputs are rejected', () {
    expect(() => framer.frame(bytesOf(100), 16), throwsArgumentError);
    // 40000 bytes at mtu 46 (chunk 33) needs ~1213 fragments > maxFragments
    expect(() => framer.frame(bytesOf(40000), 46), throwsArgumentError);
    // just under the cap is fine: 1024 * 33 = 33792 bytes max at mtu 46
    expect(() => framer.frame(bytesOf(33792), 46), returnsNormally);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/protocol/fragmenter_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement**

Create `lib/core/protocol/fragmenter.dart`:

```dart
import 'dart:typed_data';

import '../crypto/random_bytes.dart';
import '../transport/transport.dart' show PeerId;
import 'packet_codec.dart';

/// Link-layer framing (spec §6 refinement): frames larger than the link MTU
/// are split into fragments and reassembled by the receiving hop.
/// Frame layouts:
///   whole packet: 0x00 ‖ packetBytes
///   fragment:     0x01 ‖ fragId(8) ‖ index(2,LE) ‖ count(2,LE) ‖ chunk
class LinkFramer {
  static const int kindPacket = 0x00;
  static const int kindFragment = 0x01;
  static const int fragmentHeaderLength = 1 + 8 + 2 + 2;
  static const int maxFragments = 1024;

  List<Uint8List> frame(Uint8List packetBytes, int mtu) {
    if (mtu < 32) {
      throw ArgumentError.value(mtu, 'mtu', 'too small to frame');
    }
    if (packetBytes.length + 1 <= mtu) {
      return [
        (BytesBuilder()
              ..addByte(kindPacket)
              ..add(packetBytes))
            .toBytes()
      ];
    }
    final chunkSize = mtu - fragmentHeaderLength;
    final count = (packetBytes.length + chunkSize - 1) ~/ chunkSize;
    if (count > maxFragments) {
      throw ArgumentError('would need $count fragments (max $maxFragments)');
    }
    final fragId = randomBytes(8);
    final frames = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      final start = i * chunkSize;
      final end = (start + chunkSize < packetBytes.length)
          ? start + chunkSize
          : packetBytes.length;
      final header = Uint8List(fragmentHeaderLength);
      header[0] = kindFragment;
      header.setRange(1, 9, fragId);
      ByteData.view(header.buffer)
        ..setUint16(9, i, Endian.little)
        ..setUint16(11, count, Endian.little);
      frames.add((BytesBuilder()
            ..add(header)
            ..add(packetBytes.sublist(start, end)))
          .toBytes());
    }
    return frames;
  }
}

class _Partial {
  final int count;
  final Map<int, Uint8List> chunks = {};
  final DateTime startedAt;
  _Partial(this.count, this.startedAt);
}

/// Per-peer fragment reassembly with timeout for stale partials.
class Reassembler {
  final Duration timeout;
  final DateTime Function() _clock;
  final Map<String, _Partial> _partials = {};

  Reassembler({
    this.timeout = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  Uint8List? accept(PeerId from, Uint8List frame) {
    if (frame.isEmpty) {
      throw PacketFormatException('empty frame');
    }
    switch (frame[0]) {
      case LinkFramer.kindPacket:
        return Uint8List.fromList(frame.sublist(1));
      case LinkFramer.kindFragment:
        return _acceptFragment(from, frame);
      default:
        throw PacketFormatException('unknown frame kind ${frame[0]}');
    }
  }

  Uint8List? _acceptFragment(PeerId from, Uint8List frame) {
    if (frame.length <= LinkFramer.fragmentHeaderLength) {
      throw PacketFormatException('fragment too short: ${frame.length}');
    }
    final bd = ByteData.sublistView(frame);
    final fragIdHex = frame
        .sublist(1, 9)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final index = bd.getUint16(9, Endian.little);
    final count = bd.getUint16(11, Endian.little);
    if (count == 0 || count > LinkFramer.maxFragments || index >= count) {
      throw PacketFormatException('bad fragment index $index/$count');
    }
    final now = _clock();
    _partials.removeWhere(
        (_, p) => now.difference(p.startedAt) > timeout);

    final key = '$from/$fragIdHex';
    final partial = _partials.putIfAbsent(key, () => _Partial(count, now));
    if (partial.count != count) {
      _partials.remove(key);
      throw PacketFormatException('fragment count mismatch');
    }
    partial.chunks[index] =
        Uint8List.fromList(frame.sublist(LinkFramer.fragmentHeaderLength));
    if (partial.chunks.length < count) return null;

    _partials.remove(key);
    final out = BytesBuilder();
    for (var i = 0; i < count; i++) {
      out.add(partial.chunks[i]!);
    }
    return out.toBytes();
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/protocol/fragmenter_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Amend the spec fragmentation sentence**

In `docs/superpowers/specs/2026-07-21-bluetooth-mesh-chat-design.md`, replace:

```
**Fragmentation:** payloads larger than the link MTU are split into `FRAGMENT` packets (fragmentId, index, count) and reassembled above the transport; fragments of a message share its messageId lineage but carry their own ids for dedup.
```

with:

```
**Fragmentation:** handled at the link layer, below the packet codec: every frame carries a 1-byte kind prefix (whole packet │ fragment); oversized frames are split into fragments (fragmentId, index, count) and reassembled by the receiving hop before decoding. `FRAGMENT` stays reserved as a packet type but is unused.
```

- [ ] **Step 6: Commit**

```bash
git add lib/core/protocol/fragmenter.dart test/core/protocol/fragmenter_test.dart \
  docs/superpowers/specs/2026-07-21-bluetooth-mesh-chat-design.md
git commit -m "feat(core): link-layer fragmentation and reassembly

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 12: MeshRouter (flooding, verification, rate limiting)

**Files:**
- Create: `lib/core/mesh/token_bucket.dart`
- Create: `lib/core/mesh/mesh_router.dart`
- Test: `test/core/mesh/token_bucket_test.dart`
- Test: `test/core/mesh/mesh_router_test.dart`

**Interfaces:**
- Consumes: everything from Tasks 2–11 (`Identity`, `PacketBuilder`, `PacketCodec`, `AnnouncePayload`, `ContactStore`, `DedupCache`, `LinkFramer`/`Reassembler`, `Transport`).
- Produces:
  - `class TokenBucket` — `TokenBucket({double ratePerSecond = 20, double burst = 40, DateTime Function()? clock})`; `bool allow()` consumes one token if available.
  - `class MeshRouter` —
    ```dart
    MeshRouter({
      required Identity identity,
      required Transport transport,
      required ContactStore contacts,
      int maxTtl = 7,
      DedupCache? dedup,
      DateTime Function()? clock,           // for timestamp window checks
      int Function()? epochClock,           // unix seconds, for PacketBuilder
      Duration timestampWindow = const Duration(minutes: 15),
    });
    Stream<Packet> get delivered;           // verified packets for me / broadcast
    Map<PeerId, DeviceId> get directPeers;  // peers whose own ANNOUNCE arrived unrelayed
    Future<void> start();                   // announces to peers as they connect
    Future<void> stop();
    Future<Packet> sendPacket({required PacketType type, required DeviceId recipient, required Uint8List payload, int flags = 0});
    Future<void> announce({PeerId? to});    // broadcast own AnnouncePayload
    ```
    Inbound pipeline (spec §8): rate-limit per peer → reassemble → decode → drop own echoes → dedup → timestamp window → ANNOUNCE: self-verify + signature-verify, learn contact, mark direct peer if `ttl == maxTtl`, relay; other types: verify when sender key known (known + bad sig → drop, no relay); deliver to `delivered` only if verified and addressed to me or broadcast; relay with `ttl - 1` to all connected peers except the arrival peer when `ttl > 1` and not addressed to me.

- [ ] **Step 1: Write the failing TokenBucket test**

Create `test/core/mesh/token_bucket_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/mesh/token_bucket.dart';

void main() {
  test('allows burst then blocks, refills over time', () {
    var now = DateTime.utc(2026, 1, 1);
    final bucket = TokenBucket(
        ratePerSecond: 10, burst: 3, clock: () => now);
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isFalse); // burst exhausted
    now = now.add(const Duration(milliseconds: 100)); // +1 token
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isFalse);
  });

  test('refill caps at burst', () {
    var now = DateTime.utc(2026, 1, 1);
    final bucket = TokenBucket(
        ratePerSecond: 10, burst: 2, clock: () => now);
    now = now.add(const Duration(minutes: 5));
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isTrue);
    expect(bucket.allow(), isFalse);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/mesh/token_bucket_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement TokenBucket**

Create `lib/core/mesh/token_bucket.dart`:

```dart
/// Per-peer inbound rate limit (spec §7 abuse resistance).
class TokenBucket {
  final double ratePerSecond;
  final double burst;
  final DateTime Function() _clock;

  double _tokens;
  DateTime _lastRefill;

  TokenBucket({
    this.ratePerSecond = 20,
    this.burst = 40,
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _tokens = burst,
        _lastRefill = (clock ?? DateTime.now)();

  bool allow() {
    final now = _clock();
    final elapsed =
        now.difference(_lastRefill).inMicroseconds / 1e6;
    _lastRefill = now;
    _tokens = (_tokens + elapsed * ratePerSecond).clamp(0, burst);
    if (_tokens >= 1) {
      _tokens -= 1;
      return true;
    }
    return false;
  }
}
```

- [ ] **Step 4: Run TokenBucket test to verify it passes**

Run: `flutter test test/core/mesh/token_bucket_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Write the failing MeshRouter test**

Create `test/core/mesh/mesh_router_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'package:bluetooth_chat/core/protocol/packet_builder.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';
import 'package:bluetooth_chat/core/protocol/fragmenter.dart';
import '../../support/in_memory_network.dart';

/// One app node: identity + router wired to an InMemoryNetwork transport.
class Node {
  final Identity identity;
  final MeshRouter router;
  final List<Packet> delivered = [];
  Node(this.identity, this.router) {
    router.delivered.listen(delivered.add);
  }

  static Future<Node> create(
    InMemoryNetwork net,
    String name, {
    int maxTtl = 7,
    int Function()? epochClock,
  }) async {
    final identity = await Identity.generate(displayName: name);
    final router = MeshRouter(
      identity: identity,
      transport: net.node(name),
      contacts: ContactStore(),
      maxTtl: maxTtl,
      epochClock: epochClock,
    );
    await router.start();
    return Node(identity, router);
  }
}

Future<void> settle([int rounds = 12]) async {
  for (var i = 0; i < rounds; i++) {
    await pumpEventQueue();
  }
}

void main() {
  test('link → announces exchanged → contacts learned, direct peers mapped',
      () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    final aId = await a.identity.deviceId;
    final bId = await b.identity.deviceId;
    expect(a.router.directPeers['B'], bId);
    expect(b.router.directPeers['A'], aId);
    expect(a.router.contactsView.byId(bId)!.displayName, 'B');
  });

  test('direct packet delivery A→B', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await b.identity.deviceId,
      payload: Uint8List.fromList([42]),
    );
    await settle();
    expect(b.delivered.single.payload, [42]);
    expect(a.delivered, isEmpty);
  });

  test('multi-hop relay A→B→C for a DM addressed to C', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    final c = await Node.create(net, 'C');
    net.link('A', 'B');
    net.link('B', 'C');
    await settle();

    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await c.identity.deviceId,
      payload: Uint8List.fromList([7]),
    );
    await settle();
    expect(c.delivered.single.payload, [7]);
    expect(b.delivered, isEmpty); // relay ≠ deliver
  });

  test('broadcast floods a triangle exactly once per node (loop safety)',
      () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    final c = await Node.create(net, 'C');
    net.link('A', 'B');
    net.link('B', 'C');
    net.link('C', 'A');
    await settle();

    await a.router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([1]),
    );
    await settle();
    expect(b.delivered.where((p) => p.type == PacketType.broadcast).length, 1);
    expect(c.delivered.where((p) => p.type == PacketType.broadcast).length, 1);
  });

  test('TTL limits reach', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A', maxTtl: 2);
    final b = await Node.create(net, 'B', maxTtl: 2);
    final c = await Node.create(net, 'C', maxTtl: 2);
    final d = await Node.create(net, 'D', maxTtl: 2);
    net.link('A', 'B');
    net.link('B', 'C');
    net.link('C', 'D');
    await settle(24);

    await a.router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([9]),
    );
    await settle(24);
    // ttl 2: B delivers (ttl 2), relays ttl 1 → C delivers, no further relay
    expect(b.delivered.any((p) => p.payload.isNotEmpty && p.payload[0] == 9),
        isTrue);
    expect(c.delivered.any((p) => p.payload.isNotEmpty && p.payload[0] == 9),
        isTrue);
    expect(d.delivered.any((p) => p.payload.isNotEmpty && p.payload[0] == 9),
        isFalse);
  });

  test('forged sender is dropped, not delivered', () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    // Mallory signs a packet claiming to be A
    final mallory = await Identity.generate(displayName: 'M');
    final forgedBuilder = PacketBuilder(mallory);
    final forged = await forgedBuilder.build(
      type: PacketType.message,
      recipient: await b.identity.deviceId,
      payload: Uint8List.fromList([6, 6, 6]),
    );
    final impersonating = Packet(
      version: forged.version,
      type: forged.type,
      ttl: forged.ttl,
      flags: forged.flags,
      messageId: forged.messageId,
      senderId: await a.identity.deviceId, // lie
      recipientId: forged.recipientId,
      timestamp: forged.timestamp,
      payload: forged.payload,
      signature: forged.signature,
    );
    final raw = net.node('RAW');
    net.link('RAW', 'B');
    await settle();
    final frame =
        LinkFramer().frame(const PacketCodec().encode(impersonating), 512);
    await raw.send('B', frame.single);
    await settle();
    expect(b.delivered, isEmpty);
  });

  test('unknown sender: relayed onward but not delivered locally', () async {
    final net = InMemoryNetwork();
    final b = await Node.create(net, 'B');
    net.node('RAW'); // no router, no announce → unknown identity
    final tap = net.node('TAP'); // raw observer of B's relays
    final tapFrames = <InboundFrame>[];
    tap.inbound.listen(tapFrames.add);
    net.link('RAW', 'B');
    net.link('B', 'TAP');
    await settle();

    final stranger = await Identity.generate(displayName: 'S');
    final p = await PacketBuilder(stranger).build(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([5]),
    );
    final frame = LinkFramer().frame(const PacketCodec().encode(p), 512);
    await net.node('RAW').send('B', frame.single);
    await settle();

    expect(b.delivered, isEmpty); // can't verify → no local delivery
    // but B relayed it toward TAP (dedup/TTL applied)
    expect(
      tapFrames.any((f) {
        final decoded = const PacketCodec()
            .decode(Reassembler().accept('B', f.bytes)!);
        return decoded.payload.isNotEmpty &&
            decoded.payload[0] == 5 &&
            decoded.ttl == p.ttl - 1;
      }),
      isTrue,
    );
  });

  test('stale timestamp is dropped', () async {
    final net = InMemoryNetwork();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final a = await Node.create(net, 'A', epochClock: () => now - 3600);
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();
    // announces from A are also stale → B never learns A; send directly
    await a.router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([3]),
    );
    await settle();
    expect(b.delivered, isEmpty);
  });

  test('oversized packet still travels via link fragmentation', () async {
    final net = InMemoryNetwork()..mtu = 128;
    final a = await Node.create(net, 'A');
    final b = await Node.create(net, 'B');
    net.link('A', 'B');
    await settle();

    final big = Uint8List.fromList(List.generate(1000, (i) => i % 256));
    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await b.identity.deviceId,
      payload: big,
    );
    await settle();
    expect(b.delivered.single.payload, big);
  });
}
```

- [ ] **Step 6: Run test to verify it fails**

Run: `flutter test test/core/mesh/mesh_router_test.dart`
Expected: FAIL — `mesh_router.dart` missing (`contactsView` and `MeshRouter` unresolved)

- [ ] **Step 7: Implement MeshRouter**

Create `lib/core/mesh/mesh_router.dart`:

```dart
import 'dart:async';
import 'dart:typed_data';

import '../identity/device_id.dart';
import '../identity/identity.dart';
import '../protocol/announce_payload.dart';
import '../protocol/fragmenter.dart';
import '../protocol/packet.dart';
import '../protocol/packet_builder.dart';
import '../protocol/packet_codec.dart';
import '../transport/transport.dart';
import 'contact_store.dart';
import 'dedup_cache.dart';
import 'token_bucket.dart';

/// Flooding mesh router (spec §8): verify → dedup → deliver → relay.
class MeshRouter {
  final Identity identity;
  final Transport transport;
  final ContactStore _contacts;
  final DedupCache _dedup;
  final int maxTtl;
  final Duration timestampWindow;
  final DateTime Function() _clock;

  late final PacketBuilder _builder;
  static const _codec = PacketCodec();
  final LinkFramer _framer = LinkFramer();
  late final Reassembler _reassembler;

  final Map<PeerId, DeviceId> _directPeers = {};
  final Map<PeerId, TokenBucket> _buckets = {};
  final _delivered = StreamController<Packet>.broadcast();

  DeviceId? _selfId;
  StreamSubscription<InboundFrame>? _inboundSub;
  StreamSubscription<PeerEvent>? _peerSub;

  MeshRouter({
    required this.identity,
    required this.transport,
    required ContactStore contacts,
    this.maxTtl = 7,
    DedupCache? dedup,
    DateTime Function()? clock,
    int Function()? epochClock,
    this.timestampWindow = const Duration(minutes: 15),
  })  : _contacts = contacts,
        _dedup = dedup ?? DedupCache(),
        _clock = clock ?? DateTime.now {
    _builder = PacketBuilder(identity, maxTtl: maxTtl, clock: epochClock);
    _reassembler = Reassembler(clock: clock);
  }

  Stream<Packet> get delivered => _delivered.stream;
  Map<PeerId, DeviceId> get directPeers => Map.unmodifiable(_directPeers);
  ContactStore get contactsView => _contacts;

  Future<void> start() async {
    _selfId = await identity.deviceId;
    await transport.start();
    _inboundSub = transport.inbound.listen(_onFrame);
    _peerSub = transport.peerEvents.listen((e) {
      if (e.connected) {
        unawaited(announce(to: e.peer));
      } else {
        _directPeers.remove(e.peer);
        _buckets.remove(e.peer);
      }
    });
  }

  Future<void> stop() async {
    await _inboundSub?.cancel();
    await _peerSub?.cancel();
    await transport.stop();
    await _delivered.close();
  }

  Future<Packet> sendPacket({
    required PacketType type,
    required DeviceId recipient,
    required Uint8List payload,
    int flags = 0,
  }) async {
    final p = await _builder.build(
        type: type, recipient: recipient, payload: payload, flags: flags);
    _dedup.checkAndAdd(p.messageId); // never re-process own packet
    await _fanOut(_codec.encode(p));
    return p;
  }

  Future<void> announce({PeerId? to}) async {
    final payload = AnnouncePayload(
      ed25519PublicKey: await identity.ed25519PublicBytes,
      x25519PublicKey: await identity.x25519PublicBytes,
      displayName: identity.displayName,
    );
    final p = await _builder.build(
      type: PacketType.announce,
      recipient: DeviceId.broadcast,
      payload: payload.encode(),
    );
    _dedup.checkAndAdd(p.messageId);
    final bytes = _codec.encode(p);
    if (to != null) {
      await _sendTo(to, bytes);
    } else {
      await _fanOut(bytes);
    }
  }

  Future<void> _onFrame(InboundFrame f) async {
    final bucket = _buckets.putIfAbsent(
        f.from, () => TokenBucket(clock: _clock));
    if (!bucket.allow()) return;

    Uint8List? full;
    try {
      full = _reassembler.accept(f.from, f.bytes);
    } on PacketFormatException {
      return;
    }
    if (full == null) return;

    Packet p;
    try {
      p = _codec.decode(full);
    } on PacketFormatException {
      return;
    }
    if (p.senderId == _selfId) return; // own echo
    if (_dedup.checkAndAdd(p.messageId)) return; // duplicate
    if (!_timestampSane(p)) return;

    if (p.type == PacketType.announce) {
      final ok = await _handleAnnounce(p, f.from);
      if (ok) await _maybeRelay(p, f.from);
      return;
    }

    final senderKey = _contacts.ed25519For(p.senderId);
    final verified =
        senderKey != null && await _builder.verifyPacket(p, senderKey);
    if (senderKey != null && !verified) return; // known sender, bad sig

    final forMe = p.recipientId == _selfId;
    if (verified && (forMe || p.isBroadcast)) {
      _delivered.add(p);
    }
    if (!forMe) {
      await _maybeRelay(p, f.from); // unknown-sender packets relay too (§8)
    }
  }

  Future<bool> _handleAnnounce(Packet p, PeerId from) async {
    final AnnouncePayload payload;
    try {
      payload = AnnouncePayload.decode(p.payload);
    } on PacketFormatException {
      return false;
    }
    if (!await payload.matchesSender(p.senderId)) return false;
    if (!await _builder.verifyPacket(p, payload.ed25519PublicKey)) {
      return false;
    }
    final isFirstContact = _contacts.byId(p.senderId) == null;
    _contacts.upsertFromAnnounce(p.senderId, payload);
    if (p.ttl == maxTtl) {
      // Unrelayed → the announcing device is on the other end of this link.
      _directPeers[from] = p.senderId;
      if (isFirstContact) {
        unawaited(announce(to: from)); // let them learn us too
      }
    }
    return true;
  }

  bool _timestampSane(Packet p) {
    if (p.flags & PacketFlags.storedForward != 0) return true;
    final now = _clock().millisecondsSinceEpoch ~/ 1000;
    return (now - p.timestamp).abs() <= timestampWindow.inSeconds;
  }

  Future<void> _maybeRelay(Packet p, PeerId arrivedFrom) async {
    if (p.ttl <= 1) return;
    final bytes = _codec.encode(p.copyWith(ttl: p.ttl - 1));
    await _fanOut(bytes, except: arrivedFrom);
  }

  Future<void> _fanOut(Uint8List packetBytes, {PeerId? except}) async {
    for (final peer in transport.connectedPeers) {
      if (peer == except) continue;
      await _sendTo(peer, packetBytes);
    }
  }

  Future<void> _sendTo(PeerId peer, Uint8List packetBytes) async {
    try {
      for (final frame in _framer.frame(packetBytes, transport.mtuFor(peer))) {
        await transport.send(peer, frame);
      }
    } on StateError {
      // peer vanished mid-send; flooding tolerates the loss
    }
  }
}
```

- [ ] **Step 8: Run test to verify it passes**

Run: `flutter test test/core/mesh/mesh_router_test.dart`
Expected: `All tests passed!`
Note: the announce handshake is async — if the direct-peer test flakes, raise `settle()` rounds before debugging code.

- [ ] **Step 9: Commit**

```bash
git add lib/core/mesh/token_bucket.dart lib/core/mesh/mesh_router.dart \
  test/core/mesh/token_bucket_test.dart test/core/mesh/mesh_router_test.dart
git commit -m "feat(core): flooding MeshRouter with verification, dedup, TTL and rate limiting

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 13: ForwardQueue + store-and-forward

**Design note (spec refinement):** spec §8 said relays set flag bit2 when delivering stored packets — but flags are signature-covered (only TTL is zeroed), so relays can't mutate them. Store-and-forward therefore works **deliver-on-encounter** (BitChat model): any node that knows the recipient as a contact queues their unreachable DMs and hands them over unchanged when the recipient connects *directly* and announces. `PacketFlags.storedForward` stays reserved for sender-side use only. This task includes the spec amendment.

**Files:**
- Create: `lib/core/mesh/forward_queue.dart`
- Create: `test/support/test_nodes.dart` (Node/settle helpers moved out of mesh_router_test)
- Modify: `lib/core/mesh/mesh_router.dart` (queue integration)
- Modify: `test/core/mesh/mesh_router_test.dart` (import helpers instead of defining them)
- Modify: `docs/superpowers/specs/2026-07-21-bluetooth-mesh-chat-design.md` (§8 store-and-forward wording)
- Test: `test/core/mesh/forward_queue_test.dart`, `test/core/mesh/store_and_forward_test.dart`

**Interfaces:**
- Consumes: `DeviceId` (Task 2), `MeshRouter` internals (Task 12).
- Produces:
  - `class ForwardQueue` — `ForwardQueue({Duration expiry = const Duration(hours: 24), int maxBytes = 50 * 1024 * 1024, DateTime Function()? clock})`; `void enqueue(DeviceId recipient, Uint8List packetBytes)`; `List<Uint8List> takeFor(DeviceId recipient)` (removes + returns non-expired entries, FIFO); `int get totalBytes` (evicts oldest entries when the cap is exceeded).
  - `MeshRouter` gains constructor param `ForwardQueue? forwardQueue` and queues/flushes as described above.
  - Test helpers `Node` and `settle` in `test/support/test_nodes.dart` (same API as defined in Task 12's test, plus `ForwardQueue? forwardQueue` on `Node.create`).

- [ ] **Step 1: Write the failing ForwardQueue unit test**

Create `test/core/mesh/forward_queue_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/mesh/forward_queue.dart';

Uint8List blob(int size, int fill) =>
    Uint8List.fromList(List.filled(size, fill));

void main() {
  final carol = DeviceId.fromHex('0102030405060708');
  final dave = DeviceId.fromHex('1112131415161718');

  test('takeFor returns FIFO entries for that recipient only, and removes them',
      () {
    final q = ForwardQueue();
    q.enqueue(carol, blob(3, 1));
    q.enqueue(dave, blob(3, 2));
    q.enqueue(carol, blob(3, 3));

    final got = q.takeFor(carol);
    expect(got.length, 2);
    expect(got[0][0], 1);
    expect(got[1][0], 3);
    expect(q.takeFor(carol), isEmpty); // drained
    expect(q.takeFor(dave).single[0], 2);
  });

  test('expired entries are not delivered', () {
    var now = DateTime.utc(2026, 1, 1);
    final q = ForwardQueue(
        expiry: const Duration(hours: 24), clock: () => now);
    q.enqueue(carol, blob(3, 1));
    now = now.add(const Duration(hours: 25));
    expect(q.takeFor(carol), isEmpty);
  });

  test('byte cap evicts oldest first', () {
    final q = ForwardQueue(maxBytes: 250);
    q.enqueue(carol, blob(100, 1));
    q.enqueue(carol, blob(100, 2));
    q.enqueue(carol, blob(100, 3)); // 300 > 250 → evict oldest
    expect(q.totalBytes, lessThanOrEqualTo(250));
    final got = q.takeFor(carol);
    expect(got.length, 2);
    expect(got[0][0], 2);
    expect(got[1][0], 3);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/mesh/forward_queue_test.dart`
Expected: FAIL — package path unresolved

- [ ] **Step 3: Implement ForwardQueue**

Create `lib/core/mesh/forward_queue.dart`:

```dart
import 'dart:typed_data';

import '../identity/device_id.dart';

class _Entry {
  final DeviceId recipient;
  final Uint8List packetBytes;
  final DateTime queuedAt;
  _Entry(this.recipient, this.packetBytes, this.queuedAt);
}

/// Store-and-forward queue (spec §8): hold DMs for known-but-unreachable
/// contacts; 24 h expiry, 50 MB cap, oldest evicted first.
/// In-memory for Phase 1; Phase 2 adds a drift-backed implementation.
class ForwardQueue {
  final Duration expiry;
  final int maxBytes;
  final DateTime Function() _clock;
  final List<_Entry> _entries = [];

  ForwardQueue({
    this.expiry = const Duration(hours: 24),
    this.maxBytes = 50 * 1024 * 1024,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  void _prune() {
    final now = _clock();
    _entries.removeWhere((e) => now.difference(e.queuedAt) > expiry);
    while (totalBytes > maxBytes && _entries.isNotEmpty) {
      _entries.removeAt(0);
    }
  }

  void enqueue(DeviceId recipient, Uint8List packetBytes) {
    _entries.add(_Entry(recipient, packetBytes, _clock()));
    _prune();
  }

  List<Uint8List> takeFor(DeviceId recipient) {
    _prune();
    final taken = _entries
        .where((e) => e.recipient == recipient)
        .map((e) => e.packetBytes)
        .toList();
    _entries.removeWhere((e) => e.recipient == recipient);
    return taken;
  }

  int get totalBytes =>
      _entries.fold(0, (sum, e) => sum + e.packetBytes.length);
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/mesh/forward_queue_test.dart`
Expected: `All tests passed!`

- [ ] **Step 5: Extract shared test helpers**

Create `test/support/test_nodes.dart` (this is the `Node`/`settle` pair from `mesh_router_test.dart`, extended with a `forwardQueue` parameter):

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/forward_queue.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'in_memory_network.dart';

/// One app node: identity + router wired to an InMemoryNetwork transport.
class Node {
  final Identity identity;
  final MeshRouter router;
  final List<Packet> delivered = [];
  Node(this.identity, this.router) {
    router.delivered.listen(delivered.add);
  }

  static Future<Node> create(
    InMemoryNetwork net,
    String name, {
    int maxTtl = 7,
    int Function()? epochClock,
    ForwardQueue? forwardQueue,
  }) async {
    final identity = await Identity.generate(displayName: name);
    final router = MeshRouter(
      identity: identity,
      transport: net.node(name),
      contacts: ContactStore(),
      maxTtl: maxTtl,
      epochClock: epochClock,
      forwardQueue: forwardQueue,
    );
    await router.start();
    return Node(identity, router);
  }
}

Future<void> settle([int rounds = 12]) async {
  for (var i = 0; i < rounds; i++) {
    await pumpEventQueue();
  }
}
```

In `test/core/mesh/mesh_router_test.dart`: delete the local `Node` class and `settle` function and their now-unused imports (`Identity`, `ContactStore`, `MeshRouter` imports stay only if still referenced), and add:

```dart
import '../../support/test_nodes.dart';
```

Run: `flutter test test/core/mesh/mesh_router_test.dart`
Expected: `All tests passed!` (pure refactor)

- [ ] **Step 6: Write the failing store-and-forward scenario test**

Create `test/core/mesh/store_and_forward_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/mesh/forward_queue.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import '../../support/in_memory_network.dart';
import '../../support/test_nodes.dart';

void main() {
  test('relay stores DM for offline contact and delivers on reconnect',
      () async {
    final net = InMemoryNetwork();
    final a = await Node.create(net, 'A', forwardQueue: ForwardQueue());
    final bQueue = ForwardQueue();
    final b = await Node.create(net, 'B', forwardQueue: bQueue);
    final c = await Node.create(net, 'C', forwardQueue: ForwardQueue());

    // Everyone meets everyone (announces flood the line A-B-C).
    net.link('A', 'B');
    net.link('B', 'C');
    await settle(24);

    // C drops off the mesh.
    net.unlink('B', 'C');
    await settle();

    // A DMs C: flood reaches B; B knows C but can't reach it → queue.
    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await c.identity.deviceId,
      payload: Uint8List.fromList([77]),
    );
    await settle();
    expect(c.delivered, isEmpty);
    expect(bQueue.totalBytes, greaterThan(0));

    // C reconnects to B → announces → B flushes the queue.
    net.link('B', 'C');
    await settle(24);
    expect(c.delivered.single.payload, [77]);
    expect(bQueue.totalBytes, 0);
  });

  test('sender itself queues when it has no path at send time', () async {
    final net = InMemoryNetwork();
    final aQueue = ForwardQueue();
    final a = await Node.create(net, 'A', forwardQueue: aQueue);
    final b = await Node.create(net, 'B', forwardQueue: ForwardQueue());

    net.link('A', 'B');
    await settle(24); // A and B know each other
    net.unlink('A', 'B');
    await settle();

    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await b.identity.deviceId,
      payload: Uint8List.fromList([88]),
    );
    await settle();
    expect(b.delivered, isEmpty);
    expect(aQueue.totalBytes, greaterThan(0));

    net.link('A', 'B');
    await settle(24);
    expect(b.delivered.single.payload, [88]);
  });
}
```

- [ ] **Step 7: Run test to verify it fails**

Run: `flutter test test/core/mesh/store_and_forward_test.dart`
Expected: FAIL — `MeshRouter` has no `forwardQueue` parameter yet

- [ ] **Step 8: Integrate the queue into MeshRouter**

In `lib/core/mesh/mesh_router.dart`:

1. Add the import:

```dart
import 'forward_queue.dart';
```

2. Add the field and constructor parameter (after `DedupCache? dedup,` add `ForwardQueue? forwardQueue,`; after `_dedup = dedup ?? DedupCache(),` add `_forwardQueue = forwardQueue ?? ForwardQueue(),`):

```dart
  final ForwardQueue _forwardQueue;
```

3. In `sendPacket`, after `await _fanOut(_codec.encode(p));` insert:

```dart
    _maybeStore(p);
```

4. At the end of `_onFrame` (inside the `if (!forMe)` branch, after `await _maybeRelay(p, f.from);`) insert:

```dart
      _maybeStore(p);
```

5. Add the helper method (queue only DMs for known contacts that no directly connected peer identifies as):

```dart
  /// Store-and-forward (spec §8, deliver-on-encounter): queue a DM when its
  /// recipient is a known contact but not on the other end of any live link.
  void _maybeStore(Packet p) {
    if (p.type != PacketType.message) return;
    if (_contacts.byId(p.recipientId) == null) return;
    if (_directPeers.containsValue(p.recipientId)) return;
    _forwardQueue.enqueue(p.recipientId, _codec.encode(p));
  }
```

6. In `_handleAnnounce`, inside the `if (p.ttl == maxTtl) {` block, after `_directPeers[from] = p.senderId;` insert:

```dart
      for (final bytes in _forwardQueue.takeFor(p.senderId)) {
        unawaited(_sendTo(from, bytes));
      }
```

- [ ] **Step 9: Run tests to verify they pass**

Run: `flutter test test/core/mesh/`
Expected: `All tests passed!` — including the pre-existing router tests (the queue must not break direct delivery: `_maybeStore` never fires for direct peers)

- [ ] **Step 10: Amend the spec store-and-forward wording**

In `docs/superpowers/specs/2026-07-21-bluetooth-mesh-chat-design.md` §8, replace:

```
- **Store-and-forward:** DM packets for a *known contact* who is currently unreachable are queued (`forward_queue` table, 24 h expiry, 50 MB cap, oldest-first eviction). When any node sees the recipient's ANNOUNCE, it delivers queued packets (flag bit2 set). End-to-end `DELIVERED` receipts let the sender show sent → relayed → delivered states.
```

with:

```
- **Store-and-forward (deliver-on-encounter):** DM packets for a *known contact* who is not on the other end of any live link are queued (`forward_queue`, 24 h expiry, 50 MB cap, oldest-first eviction). When the recipient later connects **directly** to a holding node and announces, that node hands the queued packets over unchanged — flags are signature-covered, so relays never mutate them; flag bit2 is reserved for sender-side use. End-to-end `DELIVERED` receipts let the sender show sent → relayed → delivered states.
```

- [ ] **Step 11: Commit**

```bash
git add lib/core/mesh test/core/mesh test/support/test_nodes.dart \
  docs/superpowers/specs/2026-07-21-bluetooth-mesh-chat-design.md
git commit -m "feat(core): store-and-forward queue with deliver-on-encounter flushing

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 14: End-to-end mesh simulation suite + barrel + final green

**Files:**
- Create: `lib/core/core.dart`
- Create: `test/core/mesh/mesh_scenarios_test.dart`
- Modify: `README.md`

**Interfaces:**
- Consumes: everything.
- Produces: `package:bluetooth_chat/core/core.dart` barrel that later phases (UI, BLE transport) import.

- [ ] **Step 1: Write the failing scenario test**

Create `test/core/mesh/mesh_scenarios_test.dart`:

```dart
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import '../../support/in_memory_network.dart';
import '../../support/test_nodes.dart';

void main() {
  test('DM crosses a 6-node line (5 hops, within TTL 7)', () async {
    final net = InMemoryNetwork();
    final names = ['A', 'B', 'C', 'D', 'E', 'F'];
    final nodes = <String, Node>{};
    for (final n in names) {
      nodes[n] = await Node.create(net, n);
    }
    for (var i = 0; i < names.length - 1; i++) {
      net.link(names[i], names[i + 1]);
    }
    await settle(60); // announces flood the whole line

    await nodes['A']!.router.sendPacket(
      type: PacketType.message,
      recipient: await nodes['F']!.identity.deviceId,
      payload: Uint8List.fromList([123]),
    );
    await settle(60);
    expect(nodes['F']!.delivered.single.payload, [123]);
    // no one else delivered it
    for (final n in ['B', 'C', 'D', 'E']) {
      expect(nodes[n]!.delivered, isEmpty, reason: '$n must only relay');
    }
  });

  test('broadcast reaches every node exactly once in a dense 6-node mesh',
      () async {
    final net = InMemoryNetwork();
    final names = ['A', 'B', 'C', 'D', 'E', 'F'];
    final nodes = <String, Node>{};
    for (final n in names) {
      nodes[n] = await Node.create(net, n);
    }
    // dense, loop-heavy topology
    net.link('A', 'B');
    net.link('A', 'C');
    net.link('B', 'C');
    net.link('B', 'D');
    net.link('C', 'E');
    net.link('D', 'E');
    net.link('D', 'F');
    net.link('E', 'F');
    await settle(60);

    await nodes['A']!.router.sendPacket(
      type: PacketType.broadcast,
      recipient: DeviceId.broadcast,
      payload: Uint8List.fromList([55]),
    );
    await settle(60);
    for (final n in ['B', 'C', 'D', 'E', 'F']) {
      final hits = nodes[n]!
          .delivered
          .where((p) =>
              p.type == PacketType.broadcast &&
              p.payload.isNotEmpty &&
              p.payload[0] == 55)
          .length;
      expect(hits, 1, reason: '$n must deliver exactly once');
    }
  });

  test('redundant path survives a mid-mesh link failure', () async {
    final net = InMemoryNetwork();
    // diamond: A—B—D and A—C—D
    final a = await Node.create(net, 'A');
    await Node.create(net, 'B');
    await Node.create(net, 'C');
    final d = await Node.create(net, 'D');
    net.link('A', 'B');
    net.link('B', 'D');
    net.link('A', 'C');
    net.link('C', 'D');
    await settle(60);

    net.unlink('A', 'B'); // kill one path
    await settle();

    await a.router.sendPacket(
      type: PacketType.message,
      recipient: await d.identity.deviceId,
      payload: Uint8List.fromList([200]),
    );
    await settle(60);
    expect(d.delivered.single.payload, [200]); // arrived via C
  });
}
```

- [ ] **Step 2: Run the scenario test**

Run: `flutter test test/core/mesh/mesh_scenarios_test.dart`
Expected: `All tests passed!` — these scenarios exercise code from Tasks 10–13; if any fail, debug with the superpowers:systematic-debugging skill before proceeding (likely causes: not enough `settle` rounds, or a relay/dedup regression).

- [ ] **Step 3: Create the barrel export**

Create `lib/core/core.dart`:

```dart
/// Pure-Dart core of the Bluetooth mesh chat app (spec §4).
/// Later phases (UI, BLE/RFCOMM transports, persistence) import this barrel.
library;

export 'crypto/crypto_box.dart';
export 'crypto/random_bytes.dart';
export 'crypto/signer.dart';
export 'identity/device_id.dart';
export 'identity/identity.dart';
export 'mesh/contact_store.dart';
export 'mesh/dedup_cache.dart';
export 'mesh/forward_queue.dart';
export 'mesh/mesh_router.dart';
export 'mesh/token_bucket.dart';
export 'protocol/announce_payload.dart';
export 'protocol/fragmenter.dart';
export 'protocol/packet.dart';
export 'protocol/packet_builder.dart';
export 'protocol/packet_codec.dart';
export 'transport/transport.dart';
```

- [ ] **Step 4: Replace the template README**

Replace the entire content of `README.md` with:

````markdown
# bluetooth_chat

Bluetooth mesh chat: a Flutter app for encrypted messaging and file sharing
over Bluetooth, with multi-hop relaying between devices.

- **Design spec:** `docs/superpowers/specs/2026-07-21-bluetooth-mesh-chat-design.md`
- **Plans:** `docs/superpowers/plans/`

## Status

Phase 1 (this code): pure-Dart protocol/crypto/mesh core under `lib/core/`,
fully covered by unit + simulated-network tests — no Bluetooth hardware needed.

- Identity: Ed25519 + X25519 keypairs; device id = key fingerprint
- Wire protocol: signed binary packets, link-layer fragmentation
- E2E encryption: ephemeral X25519 → HKDF → ChaCha20-Poly1305
- Mesh: TTL-7 flooding, dedup, per-peer rate limiting, store-and-forward

Run the suite:

```
flutter test
```

Upcoming phases: BLE transport + chat UI (P2), file transfer (P3),
Wi-Fi QR sharing (P4), mesh on real devices (P5), iOS (P6).
````

- [ ] **Step 5: Full verification**

Run: `flutter analyze`
Expected: `No issues found!`

Run: `flutter test`
Expected: `All tests passed!` (every task's suite together)

- [ ] **Step 6: Commit**

```bash
git add lib/core/core.dart test/core/mesh/mesh_scenarios_test.dart README.md
git commit -m "feat(core): mesh scenario suite, core barrel export, README

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

## Out of scope for this plan (next plans)

- **P2:** BLE transport (Android) via `bluetooth_low_energy`, drift persistence (swap-in for `ContactStore`/`ForwardQueue`), Riverpod app services (`ChatService` with DELIVERED receipts), onboarding + chat UI
- **P3:** file transfer service (`FILE_*` packets, resume bitmap), RFCOMM platform channel
- **P4:** `WebShareService` (shelf + QR)
- **P5:** mesh field-testing on 3+ devices, Nearby channel UI
- **P6:** iOS bring-up, hardening

The default Flutter template test `test/widget_test.dart` still passes and is left alone until P2 replaces the placeholder UI.

