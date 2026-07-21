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
