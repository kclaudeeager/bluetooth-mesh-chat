# F6 — Hybrid Fast-Media-over-Wi-Fi — Design

**Date:** 2026-07-25
**Status:** DRAFT — awaiting user approval before planning/implementation

## Problem

Media (photos, voice notes, video, documents) moves slowly over the BLE mesh —
chunked at a small MTU, it can take minutes for a few-hundred-KB file. When
both devices are on the same Wi-Fi network, we can move the *bytes* over fast
local HTTP while still using the BLE mesh (which is already connected and
authenticated) as the signalling channel.

## Scope (locked with user, 2026-07-25)

- **Reach:** same Wi-Fi/LAN only. **Serverless** — no rendezvous/relay server.
  BLE mesh carries a small encrypted "fetch it here" signal; Wi-Fi HTTP carries
  the bulk bytes.
- **Trigger:** a Settings toggle **"Send media over Wi-Fi when available"**
  (default **OFF**). When ON and the transfer succeeds over Wi-Fi, use it;
  otherwise **fall back to Bluetooth automatically**.
- **Content:** media/files only (text DMs stay on the instant BLE mesh).
- **Out of scope:** cross-internet transfer (needs a server — explicitly
  deferred); iOS↔Android interop is unchanged (same wire signals); no change to
  the existing public "Share to anyone (Wi-Fi + QR)" feature.

## Core principle: preserve end-to-end encryption

The existing BLE file path is **encrypt-then-chunk**: `FileTransferService`
produces one `CryptoBox`-sealed blob
(`ephPub‖nonce‖ciphertext‖mac`, `_fileAad = fileId‖senderId‖recipientId`),
then splits it into BLE chunks.

**F6 serves that same sealed blob over HTTP — never plaintext.** This is the
critical difference from the existing `WebShareService` (which serves plaintext
files for the app-less public-QR-share, a deliberately different trust model). A
device on the same LAN that grabs the URL gets only ciphertext it cannot
decrypt; the receiver decrypts with its X25519 key using the identical
`_fileAad`, and verifies the plaintext SHA-256 exactly as the BLE path does.
So HTTP is purely an alternative *transport* for an already-E2E-encrypted blob —
the confidentiality/integrity guarantees are unchanged, and `http://` on the LAN
is acceptable because the body is already sealed.

## Architecture

A new `HttpFileTransfer` service coordinates a sender and receiver role over the
mesh, reusing existing crypto, the P4 shelf server, and the existing
`onFileReceived` delivery path.

### New wire signals (PacketType, mesh, signed; free bytes `0x16–0x18`)

| Type | wire | payload | direction |
|---|---|---|---|
| `fileHttpOffer` | `0x16` | `fileId(16)‖port(u16)‖plaintextSize(u64)‖sha256(32)‖viewOnce(1)‖ipLen(u8)‖ip(utf8)‖nameLen(u16)‖name‖mimeLen(u16)‖mime‖token(rest)` | sender→receiver |
| `fileHttpAck` | `0x17` | `fileId(16)` | receiver→sender |
| `fileHttpNack` | `0x18` | `fileId(16)‖reason(1)` | receiver→sender |

- These ride the normal mesh (signed; the sha256/viewOnce/size are integrity-
  protected by the Ed25519 packet signature, same as FILE_OFFER). They do **not**
  need `PacketFlags.encrypted` on the *signal* — they carry no secret (the URL
  token is a bearer capability to a ciphertext blob; the blob's confidentiality
  is the CryptoBox). *Open question for review:* we may still seal the offer
  payload with `CryptoBox` to hide the filename/mime from mesh relays, matching
  how DM bodies are sealed — see "Decisions to confirm."
- Old-version peers drop unknown packet types at decode (verified: `fromWire`
  whitelist → dropped) — so a mixed-version mesh is naturally safe: an old
  receiver never acks, the sender times out and falls back to BLE.

### Sender flow (`sendFileDm` with Wi-Fi enabled)

1. Compute `sealed = CryptoBox.encryptFor(...)` (reuse the exact seal
   `FileTransferService.sendFile` already does — factor out a `sealFile()` so
   both paths share it and the blob isn't discarded).
2. If the Wi-Fi toggle is OFF, or `networkAddressProvider.currentIpv4()` returns
   null (no Wi-Fi) → **go straight to the existing BLE `sendFile`** (no change).
3. Else: start an ephemeral HTTP route serving `sealed` at a random token
   (reuse `WebShareService`/shelf; `mime: application/octet-stream`), with a
   short TTL and **single-download semantics** (tear the blob down after the
   first successful GET or on ack — important for view-once).
4. Send `fileHttpOffer{fileId, ip, port, token, name, mime, plaintextSize,
   sha256, viewOnce}` over the mesh.
5. Create the outgoing message row immediately (as today), status `sending`.
6. Wait (bounded, e.g. 10 s) for `fileHttpAck` / `fileHttpNack`:
   - **ack** → mark `sent`, stop serving. Done.
   - **nack or timeout** → stop serving, **fall back**: call the existing BLE
     `fileTransfer.sendFile(...)` for the same `fileId`. Everything downstream
     is the current, proven path.

### Receiver flow (`fileHttpOffer` arrives)

1. Attempt `GET http://<ip>:<port>/<token>` with a timeout (e.g. 8 s).
2. On success: `crypto.decrypt(box: blob, aad: _fileAad(fileId, from, self))`;
   if not view-once, verify `sha256(plaintext) == offer.sha256`; then deliver
   through the **same `onFileReceived(ReceivedFile(...))` + `events→upsert`
   path** a BLE transfer uses — so the file lands in the DB/UI identically
   (thumbnail/voice/view-once bubble all "just work"). Send `fileHttpAck`.
3. On fetch failure / decrypt failure / timeout / integrity mismatch → send
   `fileHttpNack{reason}`; do nothing else (the sender falls back to BLE, which
   will deliver the same file).

### Double-delivery safety

If HTTP and a fallback BLE transfer ever race, delivery is idempotent: incoming
files are keyed by `fileId`, and `MessageRepository.appendIncoming` uses
insert-or-ignore on the message id (= `fileId` hex). The file is written to the
deterministic `FileStorage.pathFor(id, name)` path (same id) — a second write is
a harmless overwrite of identical bytes. So no duplicate chat row, no
corruption.

## New/changed components

| Component | Change |
|---|---|
| `lib/core/protocol/packet.dart` | add `fileHttpOffer`/`Ack`/`Nack` (0x16-0x18) |
| `lib/core/file/http_file_codec.dart` (new) | encode/decode the three payloads (mirrors `file_transfer_codec` style + golden vectors) |
| `lib/core/file/file_transfer_service.dart` | extract a shared `sealFile()`; expose a public `ingestSealedBlob(fileId, from, name, mime, sealed, viewOnce)` that runs decrypt→verify→onFileReceived (today only private `_finishIncoming`) |
| `lib/core/file/http_file_transfer.dart` (new) | the sender/receiver coordinator: serve blob, send/handle the 3 signals, timeout+fallback, single-download teardown |
| `lib/web_share/web_share_service.dart` | add a "serve one raw blob at a token, single-download" mode (or a small sibling) — reuse the shelf/port/token machinery, do NOT disturb the public-share routes |
| `lib/app/preferences.dart` | new `sendMediaOverWifiProvider` (pref key `pref.sendMediaOverWifi`, default false) |
| `lib/services/chat_service.dart` | `sendFileDm` consults the toggle → tries `HttpFileTransfer` first, else current BLE path; `_onDelivered`/router wiring for the new signals (or handle in HttpFileTransfer, which also listens to `router.delivered`) |
| `lib/app/providers.dart` | `httpFileTransferProvider`; wire into `chatSystemProvider`; needs `networkAddressProvider`, `webShareServiceProvider`, router, contacts, identity |
| `lib/ui/settings/settings_screen.dart` | add the toggle under an existing/near section (e.g. a "Transfers" or the Privacy area) |
| `pubspec.yaml` | promote `http` from dev to a regular dependency (need an HTTP *client* in production) |

## Testing strategy

- **Pure/unit:** `http_file_codec` golden-vector round-trips (mirror F5-T2's
  byte-pinning); the seal/decrypt round-trip already covered by crypto tests.
- **Service (no real sockets):** `HttpFileTransfer` tested over an injectable
  HTTP client + the existing `InMemoryNetwork` for the mesh signals — assert:
  ack path delivers via `onFileReceived`; nack/timeout triggers BLE fallback;
  a fetch failure falls back; view-once blob is single-download; the served body
  is the sealed ciphertext (NOT plaintext); double-delivery is idempotent.
- **Widget:** settings toggle persists (like the F3 pref tests).
- **Device checkpoint:** two phones on one Wi-Fi — send a photo/voice, confirm
  fast Wi-Fi delivery; then toggle off / different networks → BLE fallback still
  works; confirm view-once still burns.

## Decisions to confirm (before I write the plan)

1. **Seal the `fileHttpOffer` payload too?** The blob is E2E-encrypted
   regardless, but the *offer* (filename, mime) travels the mesh in signed
   cleartext like FILE_OFFER does today. Recommend: **match FILE_OFFER
   (signed, not sealed)** for consistency and simplicity — the filename is
   already cleartext in the BLE FILE_OFFER. Flagging in case you want stricter.
2. **Timeouts:** receiver fetch 8 s, sender ack-wait 10 s. Reasonable LAN
   defaults; injectable for tests.
3. **Toggle placement & default:** Settings → default **OFF** (opt-in), as
   agreed. Which section — a new "Transfers" tile, or under an existing group?
4. **Fallback trigger:** on nack OR ack-timeout the sender does the full BLE
   send. Accept the (rare) worst case where Wi-Fi silently fails and the file
   arrives after the ~10 s ack-timeout + BLE time. (Alternative: start BLE
   immediately in parallel and cancel the loser — faster worst case, but doubles
   work and risks the double-delivery path; **not recommended**.)

## Explicit non-goals / accepted limitations

- No cross-internet transfer (server-required; deferred).
- No "same LAN?" pre-check — we attempt the fetch and fall back on timeout,
  which transparently handles AP client-isolation, firewalls, and different
  subnets.
- `http://` (not `https://`) on the LAN — acceptable because the payload is
  already CryptoBox-sealed; the token is an unguessable bearer capability to
  ciphertext.
