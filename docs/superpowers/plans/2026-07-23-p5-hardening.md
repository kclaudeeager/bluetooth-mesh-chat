# Phase 5: Mesh & Transfer Hardening — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development.

**Goal:** Close the concrete robustness/security gaps the P2b/P3/P4 whole-branch reviews deferred to P5 — all pure-Dart, verifiable over the InMemoryNetwork with no hardware.

**Architecture:** Targeted changes to the existing core (`lib/core/file/file_transfer_service.dart`, `lib/core/mesh/mesh_router.dart`) and the drift-backed data layer (`lib/data/`), each behind TDD over the in-memory network + in-memory DB. No new subsystems.

**Tech Stack:** existing (Dart core, drift, InMemoryNetwork test harness).

## Global Constraints
- Dart SDK ^3.11.0; dot-shorthand style; TDD; frequent commits; `flutter analyze` clean; keep the full suite green (baseline 369).
- Do NOT change wire-format field meanings in a way that breaks a peer running the merged `main` build (these are additive/defensive changes; a hardened node must still interoperate with an un-hardened one).
- Every change must have a test that FAILS before the fix and passes after.

---

### Task 1: FileTransferService resource caps + offer-size validation + buffer release

**Files:** Modify `lib/core/file/file_transfer_service.dart`; Test `test/core/file/file_transfer_service_test.dart` (extend).

**Problem (P3 review I1):** `_incoming`/`_outgoing` maps are never evicted — a completed incoming transfer keeps its full decrypted `plaintext` (and outgoing keeps its ciphertext `chunks`) in RAM for the app's lifetime; there's no cap on concurrent incoming transfers; and `_onOffer` derives `totalChunks` from the attacker-controlled `offer.size` with no upper bound (a huge `size` → a huge `Uint8List(totalChunks/8)` bitmap allocation).

**Deliverables:**
- Add a `maxIncomingFileBytes` cap (constructor param, sensible default e.g. 64 MiB) and a `maxConcurrentIncoming` cap (default e.g. 16). In `_onOffer`: if `offer.size > maxIncomingFileBytes`, or accepting would exceed `maxConcurrentIncoming` live incoming transfers, REJECT the offer (send `FILE_CANCEL` with an appropriate reason / a new `FileCancelReason.rejected` or reuse an existing one) and do NOT allocate the bitmap/transfer. 
- Free the large buffers once a transfer is terminal AND its result has been surfaced: after `onFileReceived` fires (incoming) / after `complete`/`cancelled`/`failed` (outgoing), null out / clear the `plaintext`/`chunks`/`chunksBySeq` buffers while keeping a small terminal `TransferProgress`/state entry (so `progressOf` still reports the final state but the bytes are released). `receivedBytes()` may return null after release — document it; the composition root already persists bytes to disk + DB before this, so nothing depends on the in-memory copy afterward.
- Tests: an offer with `size` above the cap is rejected (no delivery, sender sees cancel, no giant allocation); exceeding `maxConcurrentIncoming` rejects further offers; after a completed incoming transfer + onFileReceived, the in-memory plaintext buffer is released (assert `receivedBytes` is null / memory footprint indicator cleared) while `progressOf` still shows `complete`.

### Task 2: Resume robustness — re-send the handshake on reconnect

**Files:** Modify `lib/core/file/file_transfer_service.dart`; Test extend the resume tests.

**Problem (P3 review I2):** On reconnect `_onPeerConnected` only re-sends the receiver's ACK; it never re-sends ACCEPT, and the sender only leaves `offering` via `_onAccept`. If the link drops in the window after OFFER is delivered but before ACCEPT is, the sender is stuck `offering`, the receiver is `accepted` and only nudges an ACK the sender ignores → the transfer never completes.

**Deliverables:**
- In `_onPeerConnected`: a non-terminal receiver in state `accepted` (or still `offering`→already accepted) re-sends its `FILE_ACCEPT` (in addition to the ACK). And/or the sender still in `offering` re-sends the `FILE_OFFER`. Pick the minimal set that guarantees progress from BOTH stuck states.
- Test: using the InMemoryNetwork `dropAfter`/`clearDrop` frame-loss primitive, drop the ACCEPT specifically (link drops after OFFER delivered, before ACCEPT), reconnect, and assert the transfer resumes to completion (bytes identical) — it must NOT hang. Keep the existing mid-stream-resume test green.

### Task 3: Mesh directness anti-spoof

**Files:** Modify `lib/core/mesh/mesh_router.dart`; Test `test/core/mesh/mesh_router_test.dart` (extend).

**Problem (deferred mesh item):** `directPeers` is inferred from the packet's UNSIGNED `ttl` byte (a packet arriving at max ttl is treated as a direct neighbor). An on-path relay can re-inflate the ttl to forge a direct-neighbor relationship and misdirect store-and-forward traffic.

**Deliverables:**
- Bind "direct peer" to the transport-provided peer identity (the `PeerId`/link the frame arrived on via `InboundFrame`/`PeerEvent`), NOT the ttl byte. `directPeers` should be populated from the transport's connected-peer identity ↔ deviceId mapping learned via a verified ANNOUNCE received directly on that link, not from ttl==maxTtl. Preserve existing behavior for the honest case.
- Test: a relayed packet whose ttl was re-inflated to maxTtl by an intermediate node does NOT cause the recipient to record the original sender as a direct peer; a genuinely direct ANNOUNCE still does. Keep existing mesh tests green.

### Task 4: Persistence hygiene — surface DB errors + clamp incoming timestamps

**Files:** Modify `lib/data/drift_contact_store.dart`, `lib/data/drift_forward_queue.dart`, `lib/data/message_repository.dart`; Tests extend the data-layer tests.

**Problem (P2b deferred):** the write-behind stores swallow DB write errors (`.catchError` logs + drops → silent mirror/disk divergence). And `MessageRepository.appendIncoming` trusts the sender-supplied `createdAt`, letting a sender pin their message to the top of the recipient's chat list (ordering is by MAX(createdAt)).

**Deliverables:**
- Write-behind: instead of silently dropping a failed DB write, surface it (an error stream/callback the app can observe, or at minimum a retry + a durable error log with the failed op) so an in-memory-mirror/disk divergence is detectable. Keep the in-memory mirror authoritative for reads but don't pretend the disk write succeeded.
- `appendIncoming`: clamp the stored `createdAt` to `min(senderCreatedAt, localReceiveClock())` (or just use local receive time for ordering while keeping the sender's stamp in a separate display field if needed) so a sender can't pin a message to the top. Add an injectable clock.
- Tests: a failed DB write is observable (not silently dropped); an incoming message with a far-future `createdAt` is clamped so it doesn't sort above genuinely newer local messages.

## Verification
- Here: `flutter analyze` clean; `flutter test` green (369 + new tests, each proving the specific gap is closed over the in-memory network/DB). No device needed.
- Whole-branch review, then merge to main.

## Deferred beyond P5: Nearby UI polish, file-chunk TTL/direct-link fast path (P3 review M2 — needs a direct-link transport primitive), RFCOMM Android fast path. P6: iOS hardening + 128-bit DeviceId fingerprint.
