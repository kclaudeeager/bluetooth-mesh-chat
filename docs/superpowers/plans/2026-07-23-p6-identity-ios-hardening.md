# Phase 6: 128-bit Device Fingerprint + Secure-Storage Hardening — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development.

**Goal:** Close the final flagged security weakness — the 64-bit `DeviceId` fingerprint — by widening it to 128 bits, and harden on-device key storage. Both verifiable here (pure-Dart + config); no hardware needed.

**Architecture:** `DeviceId` is derived as the first N bytes of `SHA-256(Ed25519 public key)` with `N = DeviceId.length`. Widening `length` 8→16 makes the device identifier (used for routing/addressing and bound into the crypto AAD) 128-bit, so a malicious peer can no longer grind a keypair to collide/preimage a target id in feasible work. This is a deliberate WIRE-FORMAT change (packet `senderId`/`recipientId` grow 8→16 bytes each) — acceptable and correct to do now, pre-real-devices/pre-trusted-contacts. Separately, `IdentityStore`'s secure-storage reads/writes gain platform keychain/keystore accessibility options.

**Tech Stack:** existing (Dart core, flutter_secure_storage).

## Global Constraints
- Dart SDK ^3.11.0; dot-shorthand; TDD; frequent commits; `flutter analyze` clean; keep the full suite green (baseline 380 — many tests will need their DeviceId literals widened; that's expected).
- `messageId` (8 bytes, the dedup key) is SEPARATE from `DeviceId` and MUST stay 8 bytes — do NOT widen it. `fileId` (16 bytes) is also separate and stays 16.
- This is intentionally NOT backwards-compatible with the 8-byte `main` build on the wire; that's fine (no released users / no real trusted contacts yet). Do NOT add a compatibility shim.
- iOS build must still compile.

---

### Task 1: Widen DeviceId to 128 bits (16 bytes) across identity, wire protocol, and AAD

**Files (audit all; change where a DeviceId's byte-length is assumed):**
- `lib/core/identity/device_id.dart` — the `static const int length` (source of truth).
- `lib/core/identity/identity.dart` — derivation `sublist(0, DeviceId.length)`.
- `lib/core/protocol/packet_codec.dart` + `packet.dart` + `packet_builder.dart` — `senderId`/`recipientId` fields on the wire (read/write exactly `DeviceId.length` bytes; grep for any hardcoded `8` used for these).
- `lib/core/crypto/crypto_box.dart` — `CryptoBox.aad(...)` builds `messageId(8) ‖ senderId(?) ‖ recipientId(?) ‖ timestampLE(4)`; the sender/recipient portions must use the DeviceId's actual `.bytes` length (16), and `aadFor(Packet)` must match. Update the doc comment's byte tally.
- `lib/core/file/file_transfer_service.dart` — `_fileAad` = `fileId(16) ‖ senderId ‖ recipientId`; use `.bytes` length. Update the doc comment.
- Anywhere else that constructs/parses a DeviceId with a literal 8 (grep `Uint8List(8)`, `sublist(0, 8)`, `* 8` in hex contexts, `== 8`). Distinguish DeviceId (→16) from messageId (stays 8).

**Steps:**
- [ ] **Step 1 (RED):** Add/adjust a test asserting `DeviceId.length == 16`, a fresh identity's `deviceId.bytes.length == 16` and `deviceId.hex.length == 32`, and a packet round-trips with 16-byte sender/recipient (encode→decode equality). Run — expect failures against the current 8-byte code.
- [ ] **Step 2 (GREEN):** Change `DeviceId.length` to 16. Fix every DeviceId byte-length assumption found in the audit so `senderId`/`recipientId` are 16 bytes on the wire and in the AAD; `DeviceId.broadcast` becomes 16 zero bytes; `DeviceId.fromHex` expects 32 hex chars. Leave `messageId`/`fileId` untouched.
- [ ] **Step 3:** Update EVERY test that hardcodes an 8-byte DeviceId literal (`DeviceId.fromHex('a1' * 8)` → `'a1' * 16`; `Uint8List(8)` device ids → `Uint8List(16)`; any `'xx' * 8` hex device id → `* 16`). Grep test/ broadly. Do NOT change `messageId`/`fileId` literals.
- [ ] **Step 4:** Run `flutter test test/core/` then the full suite until green. Confirm the crypto round-trip tests still pass (encrypt on sender / decrypt on receiver) — proving both sides compute the SAME widened AAD.
- [ ] **Step 5:** Commit.

**Verify:** the DM/file crypto round-trip tests (they exercise AAD equality across sender/receiver) MUST pass with the widened ids — that's the proof the AAD change is consistent. Contact/QR-fingerprint display naturally shows the longer hex (identity VERIFICATION already compares full public keys, not the fingerprint, so QR verify is unaffected — confirm no test asserts a 16-hex-char fingerprint).

### Task 2: Secure-storage keychain/keystore hardening

**Files:** `lib/services/identity_store.dart` (+ its test if it asserts storage options).

**Problem:** `IdentityStore` reads/writes the identity blob via `FlutterSecureStorage` with no platform options — on iOS the default keychain accessibility allows access and can be included in device backups; on Android it may not use the strongest keystore path.

**Deliverables:**
- Give `IdentityStore` (or the `FlutterSecureStorage` provider) hardened options: iOS `IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device)` (available after first unlock, NOT synced to iCloud, NOT restorable to another device) and Android `AndroidOptions(encryptedSharedPreferences: true)`. Apply them to all read/write/delete calls (pass per-call `iOptions`/`aOptions`, or configure them once at the `FlutterSecureStorage` construction in the provider — pick whichever the plugin version supports cleanly).
- Do NOT change the stored blob format or the FakeSecureStorage tests' behavior — the fake ignores options, so existing IdentityStore tests keep passing; add a light test/assertion only if it's non-flaky (e.g. that the real provider is constructed with the hardened options).

**Verify:** `flutter analyze` clean; existing IdentityStore tests green; `flutter build ios --no-codesign` compiles.

## Verification (phase)
- Here: `flutter analyze` clean; `flutter test` green (380 baseline, with DeviceId literals widened + the new assertions); `flutter build ios --no-codesign` compiles.
- Whole-branch review, then merge to main.

## Deferred beyond P6 (deploy/environment, needs the user's Apple setup): real release code-signing (currently signs with the debug key), provisioning, App Store hardening. Not code — belongs to the device/deploy phase.
