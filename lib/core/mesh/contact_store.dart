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
///
/// This is the seam `MeshRouter` is typed against, so either the in-memory
/// [InMemoryContactStore] (Phase 1) or a durable, drift-backed
/// implementation (Phase 2, see `lib/data/drift_contact_store.dart`) can be
/// wired in without changing `MeshRouter`.
abstract class ContactStore {
  void upsertFromAnnounce(DeviceId id, AnnouncePayload payload);
  Contact? byId(DeviceId id);
  Uint8List? ed25519For(DeviceId id);
  Uint8List? x25519For(DeviceId id);
  DateTime? lastSeen(DeviceId id);
  List<Contact> get all;
}

/// In-memory [ContactStore]. Used by Phase 1 and by tests; not durable
/// across process restarts.
class InMemoryContactStore implements ContactStore {
  final DateTime Function() _clock;
  final Map<String, Contact> _byHex = {};

  InMemoryContactStore({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  @override
  void upsertFromAnnounce(DeviceId id, AnnouncePayload payload) {
    _byHex[id.hex] = Contact(
      id: id,
      ed25519PublicKey: payload.ed25519PublicKey,
      x25519PublicKey: payload.x25519PublicKey,
      displayName: payload.displayName,
      lastSeenAt: _clock(),
    );
  }

  @override
  Contact? byId(DeviceId id) => _byHex[id.hex];
  @override
  Uint8List? ed25519For(DeviceId id) => _byHex[id.hex]?.ed25519PublicKey;
  @override
  Uint8List? x25519For(DeviceId id) => _byHex[id.hex]?.x25519PublicKey;
  @override
  DateTime? lastSeen(DeviceId id) => _byHex[id.hex]?.lastSeenAt;
  @override
  List<Contact> get all => List.unmodifiable(_byHex.values);
}
