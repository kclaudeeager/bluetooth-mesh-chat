# Bluetooth Mesh Chat — Design Spec

**Date:** 2026-07-21
**Project:** `bluetooth_chat` (Flutter, org `com.urutare`)
**Status:** Approved design, pending implementation plan

## 1. Context

The existing app (`Android_Bluetooth_communication`, Java, Android-only) is a 1-to-1 Bluetooth Classic chat with image/document sharing. Its limitations drive this rewrite:

- Android-only; wire protocol is Java object serialization (unusable from any other platform)
- Files sent as a single in-memory byte array — no chunking, no progress, OOMs on large files
- No message persistence, no encryption (deliberately *insecure* RFCOMM sockets), identity by spoofable device name
- Strictly 1-to-1; no relaying

This project rebuilds it as a Flutter multi-platform app with a redesigned UI, end-to-end encryption, chunked file transfer, file sharing to devices **without** the app, and a multi-hop Bluetooth mesh so devices can relay messages to peers out of direct range.

**Decisions made with the user:**

| Question | Decision |
|---|---|
| Platforms | Android first, iOS second; desktop later (scaffold kept, not targeted) |
| Share to non-app devices | Local Wi-Fi HTTP server + QR code (LocalSend-style) |
| Mesh | TTL flooding + dedup + store-and-forward (BitChat/Meshtastic-style) |
| Security | End-to-end encryption with QR fingerprint verification |
| Chat modes | Private 1-to-1 DMs + one public "Nearby" broadcast channel |

## 2. Goals

1. Flutter app, Android-first, with an iOS-compatible transport baseline (BLE)
2. Modern chat UI/UX (Material 3, light/dark, delivery states, transfer progress)
3. E2E-encrypted DMs; signed public Nearby channel
4. Chunked, resumable file transfer with integrity verification
5. File sharing to any browser-capable device via Wi-Fi + QR
6. Multi-hop mesh: flood with TTL, dedup, store-and-forward for offline contacts
7. Full message/file persistence
8. Testable without hardware: protocol, crypto, and mesh logic are pure Dart, exercised against simulated multi-node networks in unit tests

## 3. Non-goals (this project)

- Named/group channels with shared keys (future phase)
- Routed mesh (AODV-style route tables) — flooding only
- Desktop targets (macOS/Windows/Linux) — code stays portable but is not built/tested for them
- Internet bridging, cloud sync, multi-device identity
- Forward secrecy with double-ratchet (we use per-message ephemeral ECDH; see §7)

## 4. Architecture

Layered; every layer below UI is pure Dart except the transport implementations.

```
┌────────────────────────────────────────────────────────┐
│ UI — Flutter widgets, Material 3, Riverpod             │
├────────────────────────────────────────────────────────┤
│ App services                                           │
│  ChatService · FileTransferService · ContactService    │
│  WebShareService · PresenceService                     │
├────────────────────────────────────────────────────────┤
│ MeshRouter — flooding, TTL, dedup, store-and-forward   │
├────────────────────────────────────────────────────────┤
│ Protocol — packet codec · fragmentation · crypto (E2E) │
├────────────────────────────────────────────────────────┤
│ Transport interface                                    │
│  BleTransport │ RfcommTransport │ (HTTP server: §9)    │
└────────────────────────────────────────────────────────┘
```

**Transport interface** (the seam that makes everything testable):

```dart
abstract class Transport {
  Stream<PeerEvent> get peerEvents;          // connected / disconnected / discovered
  Stream<InboundFrame> get inbound;          // raw frames from a peer
  Future<void> send(PeerId peer, Uint8List frame);
  int mtuFor(PeerId peer);                   // max frame size for this link
  Future<void> start();
  Future<void> stop();
}
```

- **BleTransport** — baseline, Android + iOS. Dual role via the `bluetooth_low_energy` package: every device advertises (peripheral, one custom GATT service with a write characteristic and a notify characteristic) *and* scans/connects (central). Dual role is what chains mesh hops.
- **RfcommTransport** — Android-only fast path via a small custom Kotlin platform channel (Bluetooth Classic RFCOMM, ~100–200 KB/s). Used opportunistically for file transfer when both peers are Android and bonded/connectable; messages otherwise stay on BLE.
- **HTTP/Wi-Fi** — not a `Transport`; a separate `WebShareService` (§9) for sharing with devices that don't run the app.

`MeshRouter` treats all transports uniformly: same packets, different pipes.

## 5. Identity & trust

- On first launch the app generates an **Ed25519 signing keypair** and an **X25519 encryption keypair**; private keys live in `flutter_secure_storage` (Keystore/Keychain-backed).
- **Device ID** = first 8 bytes of `SHA-256(Ed25519 public key)` — displayed as a hex fingerprint. Replaces the old app's spoofable device-name identity.
- **ANNOUNCE** packets (periodic + on connect) carry both public keys + display name, signed. Receivers cache them as contacts.
- **Trust:** trust-on-first-use. A contact's key changing triggers a prominent warning and clears "verified". **Verification:** each user shows a QR of their full public keys + fingerprint; scanning the other's QR and matching marks the contact verified.

## 6. Wire protocol

Compact binary packet, little-endian, designed to fit one BLE frame after MTU negotiation (target ≤ 512 B; fragmentation layer for anything larger).

```
Offset Size Field
0      1    version (0x01)
1      1    type
2      1    ttl                (zeroed while signing/verifying so relays can decrement)
3      1    flags              (bit0 encrypted, bit1 fragment, bit2 stored-and-forwarded)
4      8    messageId          (random 64-bit; dedup key)
12     8    senderId
20     8    recipientId        (all-zero = broadcast)
28     4    timestamp          (unix seconds, u32)
32     2    payloadLength (n)
34     n    payload
34+n   64   Ed25519 signature  (over bytes 0..34+n with ttl byte zeroed)
```

**Packet types:** `ANNOUNCE`, `MESSAGE` (encrypted DM), `BROADCAST` (Nearby channel, plaintext+signed), `DELIVERED` (end-to-end receipt), `FILE_OFFER`, `FILE_ACCEPT`, `FILE_CHUNK`, `FILE_ACK`, `FILE_COMPLETE`, `FILE_CANCEL`, `FRAGMENT`.

**Fragmentation:** handled at the link layer, below the packet codec: every frame carries a 1-byte kind prefix (whole packet │ fragment); oversized frames are split into fragments (fragmentId, index, count) and reassembled by the receiving hop before decoding. `FRAGMENT` stays reserved as a packet type but is unused.

**File transfer:** `FILE_OFFER` (fileId, name, mime, size, SHA-256) → `FILE_ACCEPT` → `FILE_CHUNK`(fileId, seq, bytes) stream with periodic cumulative `FILE_ACK` → `FILE_COMPLETE` after receiver verifies SHA-256. Resume: receiver's ACK carries a received-bitmap summary so a reconnect continues where it stopped. Chunk size = `transport.mtuFor(peer)` minus overhead (BLE ≈ 400 B; RFCOMM 32 KB). Direct-link only by default; small files (< 64 KB, e.g. thumbnails) may traverse the mesh.

## 7. Encryption

- **DMs (`MESSAGE`, and `FILE_*` payloads for encrypted transfers):** per-message ephemeral X25519 key → ECDH with recipient's static X25519 key → HKDF-SHA256 → ChaCha20-Poly1305.
  Payload layout: `ephemeralPubKey(32) ‖ nonce(12) ‖ ciphertext+tag`. AAD = packet header (sender, recipient, messageId, timestamp) to bind ciphertext to its envelope.
  Stateless per message → works with store-and-forward and out-of-order delivery; sender-side forward secrecy without ratchet complexity.
- **Nearby channel (`BROADCAST`):** plaintext body, Ed25519-signed like every packet. Public by design.
- **Relays** see headers (needed for routing) but never DM plaintext.
- **Abuse resistance:** signature required on every packet (invalid → drop, don't relay); dedup cache blocks replay; timestamp sanity window (± 15 min) on non-stored packets; per-peer token-bucket rate limit; max payload size enforced before signature check.
- **At rest:** private keys in secure storage; SQLite DB relies on OS full-disk encryption (SQLCipher noted as a future hardening option).

Crypto via the `cryptography` package (pure Dart: Ed25519, X25519, HKDF, ChaCha20-Poly1305, SHA-256) — no native deps, fully unit-testable with published test vectors.

## 8. Mesh routing (MeshRouter)

- **Flooding:** on receiving a packet: verify signature → if `messageId` in seen-cache, drop → add to cache → if `recipientId` is me or broadcast, deliver up → if `ttl > 1`, decrement and re-send to all connected peers except the arrival peer. Initial TTL = 7.
- **Dedup cache:** LRU of messageIds, capacity 10 000, 12 h expiry, persisted periodically so restarts don't cause re-floods.
- **Store-and-forward (deliver-on-encounter):** DM packets for a *known contact* who is not on the other end of any live link are queued (`forward_queue`, 24 h expiry, 50 MB cap, oldest-first eviction). When the recipient later connects **directly** to a holding node and announces, that node hands the queued packets over unchanged — flags are signature-covered, so relays never mutate them; flag bit2 is reserved for sender-side use. End-to-end `DELIVERED` receipts let the sender show sent → relayed → delivered states.
- **Loop safety:** dedup cache is the loop breaker; TTL is the backstop.
- **Unknown senders:** signatures can only be verified once the sender's ANNOUNCE (carrying its public key) has been seen. ANNOUNCEs flood like everything else, so keys normally arrive first. Until then a relay forwards the packet (dedup + TTL still apply) but never delivers it locally — local delivery always requires a verified signature; ANNOUNCE itself is self-verifying (senderId must equal the hash of the embedded key).

## 9. Share to devices without the app (WebShareService)

- User picks file(s) → app starts a `shelf` HTTP server on the device's LAN IP (or its hotspot IP), random high port + random URL token.
- UI shows a QR code (`qr_flutter`) and short URL (e.g. `http://192.168.1.7:53211/s/ab3f`); any browser device opens it → simple mobile-friendly download page (file list, sizes, tap to download).
- Reverse direction: the page also offers a browser-upload form so a non-app device can send files *to* the app.
- Requires both devices on the same Wi-Fi / hotspot. The app detects connectivity (`network_info_plus`) and, when there's no network, walks the user through enabling their personal hotspot (OS restrictions prevent starting it programmatically).
- Server stops on screen exit or after inactivity timeout; token is single-session.

## 10. UI / UX

Material 3, dynamic color, light + dark, Riverpod for state. Screens:

1. **Onboarding** — welcome, display-name pick, identity generation, permission walkthrough (Bluetooth scan/connect/advertise, notifications; location where required)
2. **Home** — tabs: **Chats** (conversation list with unread badges, last message, delivery state) · **Nearby** (live mesh view: reachable devices, direct vs relayed with hop count, tap to chat) 
3. **Chat** — modern bubbles, day dividers, text + attachments (camera/gallery/any file), file cards with progress bars and pause/cancel, delivery ticks (sending → sent → relayed → delivered), contact key-change banners
4. **Nearby channel** — public broadcast feed for everyone on the mesh, clearly labeled "public"
5. **Contact detail** — name, fingerprint, verified badge, "Verify via QR" (show + scan), key-change history
6. **Share to anyone** — file picker → QR + URL screen with live "N downloads" status
7. **Settings** — profile (name), identity fingerprint + QR export, mesh toggles (relay on/off, store-and-forward on/off), storage usage, about

System integration: appear in the OS share sheet as a target (share *into* the app), notifications for messages/completed transfers, foreground service on Android while relaying.

## 11. Persistence (drift / SQLite)

- `contacts` — fingerprint (PK), ed25519Pub, x25519Pub, displayName, verified, lastSeenAt, keyChangedAt
- `conversations` — id, kind (dm │ nearby), contactId?
- `messages` — id, conversationId, senderId, kind (text │ file │ system), body, fileId?, status, createdAt, deliveredAt?
- `files` — id, name, mime, size, sha256, localPath, direction, state, bytesTransferred
- `forward_queue` — packetId, recipientId, packetBytes, expiresAt, attempts
- `seen_packets` — messageId, seenAt (dedup persistence)

Received files land in app documents storage, exposed via `share_plus` / OS viewer intents.

## 12. Key packages

| Concern | Package |
|---|---|
| State management | `flutter_riverpod` |
| Database | `drift` + `drift_flutter` |
| Crypto | `cryptography` |
| Key storage | `flutter_secure_storage` |
| BLE (central + peripheral) | `bluetooth_low_energy` |
| RFCOMM | custom Kotlin platform channel (small, owned by us) |
| HTTP server | `shelf` |
| QR display / scan | `qr_flutter`, `mobile_scanner` |
| Network info | `network_info_plus` |
| Pickers / share | `file_picker`, `image_picker`, `share_plus` |
| Permissions | `permission_handler` |

## 13. Error handling

- Transport drops → exponential-backoff reconnect; in-flight file transfers pause and resume via ACK bitmap
- Bluetooth off / permission denied → dedicated blocking UI states with fix-it actions, never a crash
- Send failures → message status `failed` with tap-to-retry; store-and-forward converts "peer gone" into queued, not failed
- File integrity mismatch → transfer marked failed, auto-retry once, then surfaced
- Web share: port bind failure → retry on new port; no LAN → hotspot guidance screen

## 14. Testing strategy

1. **Unit (pure Dart, no hardware):** packet codec round-trips + fuzz against malformed input; crypto against RFC test vectors; chunker/reassembly; dedup cache; TTL handling; rate limiter
2. **Mesh simulation:** `InMemoryTransport` implementing `Transport` with configurable topology, latency, loss; spin up 5–10 virtual nodes in a test; assert multi-hop delivery, loop-freedom, store-and-forward delivery after a node "reappears", flood containment (TTL)
3. **Widget tests:** chat screen states, delivery ticks, transfer progress, key-change banner
4. **On-device (manual matrix, documented per phase):** 2 Android direct chat + file transfer; 3 Android A→B→C hop test with A/C out of range; Wi-Fi share to an iPhone browser; later Android↔iOS BLE chat
5. CI: `flutter analyze` + `flutter test` on every change

## 15. Phased delivery

| Phase | Deliverable | Testable outcome |
|---|---|---|
| P1 | Protocol + crypto + mesh core (pure Dart) | Full unit + simulation suite green; no hardware |
| P2 | BLE transport + encrypted 1-to-1 chat on Android + persistence + core UI | Two Android phones chat E2E-encrypted |
| P3 | File transfer (BLE + RFCOMM fast path), progress/resume | Multi-MB file Android↔Android with progress + resume |
| P4 | Wi-Fi QR share (WebShareService) | iPhone/laptop browser downloads from the app |
| P5 | Mesh flooding + store-and-forward + Nearby channel | 3-phone hop test; offline delivery test |
| P6 | iOS bring-up (BLE paths), hardening, polish | Android↔iOS chat; security checklist pass |

## 16. Risks & mitigations

- **BLE peripheral (advertising) support varies on old/cheap Android devices** → detect at runtime; scan-only nodes still work as leaf nodes (can't relay), UI shows relay capability
- **iOS BLE background limits** (no local-name advertising in background, throttled scans) → foreground-first UX on iOS; document background behavior; P6 scoped to what iOS allows
- **BLE throughput** (~10–50 KB/s) → RFCOMM fast path on Android↔Android; Wi-Fi share for big files; file-over-mesh restricted to small files
- **Hotspot can't be enabled programmatically** → guided manual flow with connectivity auto-detect
- **`bluetooth_low_energy` package gaps** → transport is behind our `Transport` interface; worst case we write our own platform channel without touching upper layers
