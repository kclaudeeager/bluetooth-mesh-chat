# Phase 2: Persistence + Encrypted Chat Service + Providers — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Build the fully-verifiable core of Phase 2 — on-disk persistence (drift), secure identity storage, and a `ChatService` that finally wires `CryptoBox` E2E encryption into the message flow over the existing `MeshRouter` — all covered by Dart tests with no Bluetooth hardware. BLE transport + UI are a separate device-checkpoint sub-phase (see §Deferred).

**Architecture:** New `lib/data/` (drift database, DAOs, drift-backed stores) and `lib/services/` (IdentityStore, ChatService) layers sit on top of the Phase 1 `lib/core/`. Riverpod providers compose them. The Phase 1 `ContactStore`/`ForwardQueue` in-memory interfaces get drift-backed implementations swapped in behind the SAME API, so `MeshRouter` is untouched.

**Tech Stack:** drift + drift_flutter (SQLite), flutter_secure_storage, flutter_riverpod, the `cryptography` package (via Phase 1 CryptoBox), build_runner (codegen — CONFIRMED working in this env).

## Global Constraints

- Project root: `/Users/mac/Documents/Organizations/urutare/mobile-apps/Bluetooth_chat` — run all commands from there
- Phase 1 `lib/core/` is pure-Dart and MUST stay importable in plain unit tests — do NOT add Flutter/plugin imports to `lib/core/`. New Flutter-dependent code goes in `lib/data/` and `lib/services/`.
- Persistence uses drift; run codegen with `dart run build_runner build --delete-conflicting-outputs` after changing any `@DriftDatabase`/`Table`. Generated `*.g.dart` files ARE committed.
- Drift-backed stores MUST implement the exact Phase 1 interfaces so `MeshRouter` needs no change: `ContactStore` (`upsertFromAnnounce`, `byId`, `ed25519For`, `x25519For`, `lastSeen`, `all`) and `ForwardQueue` (`enqueue`, `takeFor`, `totalBytes`). Since these Phase 1 classes are concrete (not abstract), extract an interface OR make the drift versions drop-in subclasses — Task 2 decides and documents.
- E2E crypto is spec §7 verbatim (reuse Phase 1 `CryptoBox`): DMs encrypted with `encryptFor`/`decrypt`, AAD = `CryptoBox.aadFor(packet)`. DMs carry `PacketFlags.encrypted` and (from Phase 1) `PacketFlags.storedForward`.
- Durable replay defense (final-review requirement): the message store dedups by `messageId` in the DB — an inbound DM whose messageId already exists is not re-delivered/re-persisted, closing the in-memory-dedup replay gap.
- TDD for every task: write the failing test first, watch it fail, implement, watch it pass, commit. Drift tests use an in-memory `NativeDatabase.memory()` executor — no real device.
- Run tests with `flutter test`; `flutter analyze` + full suite green before every commit.
- Commit messages end with `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>`

## File Structure (locked in)

```
lib/data/
  app_database.dart              # @DriftDatabase, tables, opens via drift_flutter
  app_database.g.dart            # generated (committed)
  tables.dart                    # Table definitions (contacts, conversations, messages, files, forward_queue, seen_packets)
  drift_contact_store.dart       # ContactStore backed by the DB (same API as core)
  drift_forward_queue.dart       # ForwardQueue backed by the DB (same API as core)
  message_repository.dart        # persist/query messages + conversations; messageId dedup
lib/services/
  identity_store.dart            # load-or-generate Identity; keys in flutter_secure_storage
  chat_service.dart              # crypto-wire send/receive over MeshRouter; DELIVERED receipts; Nearby channel
lib/app/
  providers.dart                 # Riverpod providers composing the above
test/data/                       # drift store + repository tests (in-memory DB)
test/services/                   # identity + chat service tests (over InMemoryNetwork)
test/support/fake_secure_storage.dart  # in-memory FlutterSecureStorage fake
```

---

### Task 1: Drift database + schema

**Files:** Create `lib/data/tables.dart`, `lib/data/app_database.dart`, generated `lib/data/app_database.g.dart`; Test `test/data/app_database_test.dart`.

**Interfaces produced:**
- Tables (drift `Table` subclasses) matching spec §11: `Contacts` (fingerprint TEXT PK, ed25519Pub BLOB, x25519Pub BLOB, displayName TEXT, verified BOOL, lastSeenAt INT, keyChangedAt INT nullable), `Conversations` (id TEXT PK, kind TEXT, contactId TEXT nullable), `Messages` (id TEXT PK, conversationId TEXT, senderId TEXT, kind TEXT, body TEXT nullable, fileId TEXT nullable, status TEXT, createdAt INT, deliveredAt INT nullable), `Files` (id TEXT PK, name, mime, size INT, sha256 TEXT, localPath TEXT nullable, direction TEXT, state TEXT, bytesTransferred INT), `ForwardQueueRows` (packetId TEXT PK, recipientId TEXT, packetBytes BLOB, queuedAt INT, expiresAt INT), `SeenPackets` (messageId TEXT PK, seenAt INT).
- `class AppDatabase extends _$AppDatabase` with `schemaVersion => 1`; a `AppDatabase(QueryExecutor)` constructor (so tests inject `NativeDatabase.memory()` and the app injects `driftDatabase(name: 'bluetooth_chat')`).

**Steps:** write a test that opens `AppDatabase(NativeDatabase.memory())`, inserts and reads back one row per table, verifies types round-trip (BLOB↔Uint8List, bool, nullable ints) → run (fails, no db) → write tables.dart + app_database.dart → run `dart run build_runner build --delete-conflicting-outputs` → test passes → `flutter analyze` + `flutter test` → commit (include the `.g.dart`).

---

### Task 2: Drift-backed ContactStore + ForwardQueue

**Files:** Create `lib/data/drift_contact_store.dart`, `lib/data/drift_forward_queue.dart`; Test `test/data/drift_contact_store_test.dart`, `test/data/drift_forward_queue_test.dart`.

**Design decision (document in code):** the Phase 1 `ContactStore`/`ForwardQueue` are concrete classes with in-memory maps. To let `MeshRouter` accept either, extract abstract interfaces in `lib/core/` (`abstract class ContactStore` / `ForwardQueue` with the same method signatures) and rename the Phase 1 in-memory versions to `InMemoryContactStore`/`InMemoryForwardQueue` implementing them. Update Phase 1 references + tests accordingly (mechanical rename; the mesh tests keep using the in-memory versions). This is the cleanest seam and keeps `MeshRouter` typed against the interface.

**Interfaces produced:** `DriftContactStore implements ContactStore` and `DriftForwardQueue implements ForwardQueue`, each taking an `AppDatabase`. Same semantics as Phase 1 (verified by porting the Phase 1 store tests to run against the drift versions), but durable. `takeFor` deletes rows; `enqueue` respects 24h expiry + 50MB cap (oldest-first) via SQL.

**Steps:** TDD each store against an in-memory `AppDatabase`. Reuse/adapt the Phase 1 `contact_store_test`/`forward_queue_test` assertions so behavior parity is proven. Confirm the mesh suite still passes after the interface extraction. Commit.

---

### Task 3: IdentityStore (secure storage) + first-launch generation

**Files:** Create `lib/services/identity_store.dart`; Test `test/services/identity_store_test.dart`, `test/support/fake_secure_storage.dart`.

**Interfaces produced:** `class IdentityStore` with `IdentityStore(FlutterSecureStorage storage)`; `Future<Identity> loadOrCreate({required String Function() defaultDisplayName})` — on first launch generates an `Identity` (Phase 1) and persists the Ed25519 + X25519 private keys (extract via `extractPrivateKeyBytes()` where the `cryptography` API allows, else store the seed) under fixed keys; on later launches reconstructs the `Identity` from stored bytes; `Future<void> setDisplayName(String)`; `Future<bool> get exists`. Reconstruction must yield the SAME deviceId across launches (assert in test).

**Steps:** `test/support/fake_secure_storage.dart` is an in-memory `Map`-backed `FlutterSecureStorage` (implement/override read/write/delete). TDD: first `loadOrCreate` generates + persists; a second `loadOrCreate` on the same fake returns an identity with the SAME deviceId and public keys (proves round-trip). Verify keys are actually stored (not regenerated). Commit.

**Note:** confirm the `cryptography` package exposes private-key extraction for Ed25519/X25519 `SimpleKeyPair` (`extractPrivateKeyBytes()`); if a key type resists extraction, store the 32-byte seed and rebuild via `newKeyPairFromSeed`. The implementer verifies the exact API and reports which path was used.

---

### Task 4: MessageRepository (persist + query messages/conversations)

**Files:** Create `lib/data/message_repository.dart`; Test `test/data/message_repository_test.dart`.

**Interfaces produced:** `class MessageRepository(AppDatabase db)` — `Future<Conversation> ensureDm(DeviceId contactId)` (creates/returns the DM conversation), `Future<Conversation> ensureNearby()`, `Future<Message> appendOutgoing({conversationId, senderId, kind, body?, fileId?})` (status `sending`), `Future<Message?> appendIncoming({messageId, conversationId, senderId, kind, body?, createdAt})` returning null if `messageId` already persisted (DEDUP — durable replay defense), `Future<void> markStatus(messageId, status)` (sending→sent→delivered/failed), `Stream<List<Message>> watchConversation(conversationId)` (drift reactive query), `Stream<List<Conversation>> watchConversations()`. Message/Conversation are the drift row types (or thin domain wrappers).

**Steps:** TDD over in-memory DB: append outgoing → status transitions; appendIncoming twice with same messageId → second returns null and no duplicate row (dedup); `watchConversation` emits on insert; conversation ordering by last message time. Commit.

---

### Task 5: ChatService — crypto-wired send/receive over MeshRouter

**Files:** Create `lib/services/chat_service.dart`; Test `test/services/chat_service_test.dart`.

**This is the task that makes DMs actually encrypted.** Interfaces produced: `class ChatService` constructed with `{ Identity identity, MeshRouter router, ContactStore contacts, MessageRepository messages, CryptoBox crypto }`; `start()` subscribes to `router.delivered`. Behavior:
- **Send DM:** `sendDm(DeviceId to, String text)` → persist outgoing (status sending) → build the packet envelope, encrypt the UTF-8 body with `crypto.encryptFor(recipientX25519PublicKey: contacts.x25519For(to)!, plaintext: body, aad: CryptoBox.aadFor(packet))` → `router.sendPacket(type: message, recipient: to, payload: sealedBox, flags: encrypted)` → mark `sent`. If the recipient's x25519 key is unknown, mark `failed` (or queue) — pick and test one.
- **Receive:** on a delivered `message` packet addressed to me with the `encrypted` flag → `crypto.decrypt(myX25519KeyPair, box: payload, aad: CryptoBox.aadFor(packet))` → on success persist incoming (dedup by messageId) and send a `DELIVERED` receipt back (`router.sendPacket(type: delivered, recipient: sender, payload: originalMessageId)`); on `SecretBoxAuthenticationError` drop silently (log).
- **DELIVERED receipt received:** mark the referenced message `delivered`.
- **Nearby broadcast:** `sendNearby(String text)` → `router.sendPacket(type: broadcast, recipient: broadcast, payload: utf8(text))` (signed, NOT encrypted); on delivered `broadcast` → persist into the Nearby conversation.

**AAD subtlety (critical, document + test):** `aadFor` binds to the packet's messageId/sender/recipient/timestamp, which are only final after `router.sendPacket` builds the packet. So the send path must either (a) build the packet first to compute AAD then encrypt then re-sign — OR (b) ChatService computes the sealed box with an AAD it controls independently of the not-yet-known messageId. Simplest correct approach: add a `MeshRouter.sendEncrypted(...)` helper (or expose the builder) so encryption happens with the real header AAD. The implementer must resolve this so encrypt-side and decrypt-side AAD MATCH — the test proves a full round-trip A→B decrypts, and a tampered header fails.

**Steps:** TDD over two `MeshRouter`s on an `InMemoryNetwork` (reuse Phase 1 `test/support/test_nodes.dart` pattern, extended to attach a ChatService per node): A `sendDm` to B → B's repository shows the decrypted plaintext, A's message goes sending→sent→delivered (receipt round-trip); a relay node in the middle can forward but its ChatService cannot decrypt (assert its repo has no plaintext); Nearby broadcast reaches all and is stored; replayed messageId is not double-persisted. Commit.

---

### Task 6: Riverpod providers

**Files:** Create `lib/app/providers.dart`; Test `test/app/providers_test.dart`.

**Interfaces produced:** providers composing everything for the app + overridable in tests: `appDatabaseProvider`, `identityStoreProvider`, `identityProvider` (FutureProvider — loadOrCreate), `contactStoreProvider`/`forwardQueueProvider` (drift-backed), `transportProvider` (a placeholder returning an `InMemoryTransport`/no-op until BLE lands — documented), `meshRouterProvider` (constructs `MeshRouter` from identity+transport+stores), `chatServiceProvider`, `messageRepositoryProvider`, and reactive UI providers (`conversationsProvider = StreamProvider`, `conversationMessagesProvider = StreamProvider.family`). 

**Steps:** TDD with a `ProviderContainer` and overrides (in-memory DB, fake secure storage, InMemoryNetwork transport): resolve `chatServiceProvider` and drive one send/receive to prove the whole graph wires together. Commit.

---

## Verification (end of Phase 2 core)

- `flutter analyze` → No issues found
- `flutter test` → all pass (Phase 1 suite + new data/services/app tests)
- The headline proof: `test/services/chat_service_test.dart` demonstrates two nodes exchanging an **E2E-encrypted** DM that a relay cannot read, persisted on both sides, with delivery receipts — the "two phones chat E2E-encrypted" milestone at the logic level, verified without hardware.

## Deferred to Phase 2b (device-checkpoint sub-phase — needs your Android hardware)

These are planned separately because they cannot be validated in this environment:
- **BleTransport** implementing `Transport` over `bluetooth_low_energy` (dual central+peripheral role, custom GATT service with write+notify characteristics, MTU negotiation, chunked writes). Unit-testable seams where possible; real connection/throughput needs two devices.
- **Permissions + platform config**: Android 12+ `BLUETOOTH_SCAN`/`BLUETOOTH_CONNECT`/`BLUETOOTH_ADVERTISE`, foreground service for relaying, `AndroidManifest.xml`.
- **UI**: onboarding (identity + permission walkthrough), Home (Chats/Nearby tabs), Chat screen (bubbles, delivery ticks, key-change banner), Contact detail (fingerprint + QR verify). Widget-testable; visual/UX validation needs the running app.
- **Device test matrix**: two Android phones — discover, connect, exchange an encrypted DM, verify contact via QR.

Phase 3 (file transfer), Phase 4 (Wi-Fi QR share), Phase 5 (mesh field-testing + Nearby UI), Phase 6 (iOS + hardening) follow as their own plans; each has a verifiable-logic portion (file-transfer state machine, the shelf web-share server, the Nearby channel) plus device/UI checkpoints.
