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
