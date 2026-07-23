# Phase 3: File Transfer (+ Voice Messages) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:subagent-driven-development. Steps use checkbox syntax.

**Goal:** Chunked, resumable, integrity-verified file transfer over the mesh — the `FILE_*` protocol + a `FileTransferService` (pure-Dart, testable over the in-memory network), the rate-limiter fix it depends on, and the chat UI to send/receive files and record/play voice messages.

**Architecture:** New `lib/core/file/` (pure-Dart transfer protocol + service on top of MeshRouter) and `lib/ui/chat/` additions (attach, file cards, voice). Voice messages are just audio files → they ride the same path.

**Tech Stack:** Phase 1 core (Packet/MeshRouter/CryptoBox), `cryptography` (SHA-256), `file_picker` + `share_plus` (file pick/save), `record` + `just_audio` (voice), drift `files` table (already exists).

## Global Constraints

- Root: `/Users/mac/Documents/Organizations/urutare/mobile-apps/Bluetooth_chat`. Branch `feature/p3-file-transfer`.
- The transfer PROTOCOL + service are PURE DART, tested over `test/support/in_memory_network.dart` + `test_nodes.dart` — no hardware. UI/native (pickers, audio, real BLE speed) are device-checkpoint.
- Reuse spec §6 file-transfer semantics: `FILE_OFFER`(fileId, name, mime, size, sha256) → `FILE_ACCEPT` → `FILE_CHUNK`(fileId, seq, bytes) stream → periodic cumulative `FILE_ACK`(received bitmap) → `FILE_COMPLETE` after receiver verifies sha256; `FILE_CANCEL` aborts. Resume: the ACK bitmap lets a reconnect continue. Chunk size = `transport.mtuFor(peer)` minus overhead. Direct-link only by default; files < 64 KB may traverse the mesh.
- File payloads for a DM contact are ENCRYPTED like DMs (reuse CryptoBox per-chunk or per-file — Task decides; must be relay-opaque, same AAD discipline as ChatService).
- **MUST FIX (Phase 1 deferred):** MeshRouter rate-limits per-FRAME before reassembly (burst 40); a packet fragmenting into >40 frames loses tail fragments. File chunks over BLE fragment heavily → this breaks transfer. Fix in Task 1.
- TDD; `flutter analyze` + `flutter test` green before every commit. Commit trailer `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>`. Do NOT run concurrent `flutter test` (collision); never use `sleep`.

## File Structure
```
lib/core/file/
  file_transfer_codec.dart   # encode/decode FILE_* payloads (fileId, seq, bitmap, meta)
  chunker.dart               # split bytes into MTU-sized chunks; reassemble; sha256
  file_transfer_service.dart # send/receive state machine over MeshRouter (offer/accept/chunk/ack/complete/resume/cancel)
lib/data/ (files table already exists — add a FileRepository if needed)
lib/services/audio_recorder.dart / audio_player.dart  # voice (device)
lib/ui/chat/ (attach button, file_card.dart, voice_recorder_widget.dart, voice_message_bubble.dart)
test/core/file/                # protocol + service tests over in-memory network
```

---

### Task 1: Fix the rate-limit-before-reassembly bug (lib/core/mesh/mesh_router.dart)
The per-peer TokenBucket is consumed per inbound FRAME before reassembly (burst 40). A large packet (a file chunk over BLE) fragments into many frames; if >burst arrive together, tail frames are dropped and the packet never reassembles. Fix: charge the rate limiter per REASSEMBLED PACKET, not per fragment — i.e. do reassembly FIRST, then rate-limit only when a complete packet emerges (or don't charge continuation fragments). Keep DoS protection (a peer flooding fragments that never complete must still be bounded — pair with the Reassembler's partial cap if needed, or rate-limit fragment starts). TDD: a test sending a packet that fragments into >40 frames at a small MTU now delivers (currently would drop). Confirm all Phase 1 mesh tests still pass. This is a lib/core change — keep MeshRouter's other behavior identical; get it reviewed carefully.

### Task 2: File transfer codec + chunker (pure Dart)
`FileTransferCodec`: encode/decode the FILE_* payloads — `FILE_OFFER`(fileId(16), name, mime, size, sha256(32)), `FILE_ACCEPT`(fileId), `FILE_CHUNK`(fileId, seq(4), bytes), `FILE_ACK`(fileId, received-bitmap or high-water + bitmap), `FILE_COMPLETE`(fileId), `FILE_CANCEL`(fileId). `Chunker`: split a Uint8List into N chunks of a given size, reassemble from (seq→bytes), compute SHA-256. Unit-test round-trips, boundaries, sha256 vs known vectors, malformed rejection.

### Task 3: FileTransferService (state machine over MeshRouter)
`FileTransferService` sends: OFFER → on ACCEPT stream CHUNKs → on ACK(bitmap) resend missing → on all-acked send COMPLETE. Receives: on OFFER (auto-accept or callback) → collect CHUNKs → send periodic cumulative ACK → on all chunks + sha256 match send/accept COMPLETE (integrity fail → CANCEL + retry once). Resume: an ACK bitmap after reconnect continues from the gap. Emits progress (bytesTransferred/total) per transfer. TDD over 2-3 in-memory nodes: full transfer of a multi-KB blob A→B (bytes identical, sha256 verified); a dropped/reconnected link resumes from the bitmap (not restart); a relay can't read an encrypted file's bytes; cancel aborts cleanly; integrity mismatch is caught. Encrypt DM-file payloads via CryptoBox (relay-opaque).

### Task 4: Persistence + wiring (FileRepository + provider)
Persist transfers in the drift `files` table (state, bytesTransferred, localPath, sha256, direction). A `fileTransferServiceProvider` composed like chatServiceProvider. Received files saved to app documents dir. Reactive progress provider for the UI. TDD over in-memory DB + graph.

### Task 5 (device-checkpoint): file attach UI + progress cards
Attach button in the chat input (file_picker) → offer/send; incoming file → a `FileCard` with progress bar, pause/cancel, and open/save (share_plus) on complete. Widget-test the card states (offered/transferring/complete/failed) with overridden providers. Real file I/O + BLE speed = device.

### Task 6 (device-checkpoint): voice messages
`record` to capture audio to a temp file → send as a file (mime audio/*) → `just_audio` to play on the receiver; a `VoiceMessageBubble` with play/scrub. Record/playback need a device mic/speaker; widget-test the bubble UI with a fake player. iOS: add `NSMicrophoneUsageDescription` to Info.plist.

## Verification
- Here: `flutter analyze` clean; `flutter test` green; the FileTransferService tests prove a multi-KB file transfers correctly A→B, resumes after a reconnect, is relay-opaque when encrypted, and verifies SHA-256 — all over the in-memory network, no hardware.
- User (device): send a real photo iPhone→iPad, watch progress, open it; record + send a voice message, play it; transfer during a brief disconnect resumes.

## Deferred to Phase 4+: Wi-Fi/QR share (P4), mesh polish (P5), iOS hardening + 128-bit fingerprint (P6).
