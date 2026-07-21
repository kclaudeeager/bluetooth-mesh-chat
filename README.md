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
