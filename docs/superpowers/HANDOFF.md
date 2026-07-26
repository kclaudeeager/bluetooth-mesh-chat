# Bluetooth Mesh Chat — Handoff & Continuation Guide

_Last updated: 2026-07-26. Written so a new contributor can continue without prior context._

This document is the single entry point for picking up the work. It records **what
is done**, **what is left**, **how we work** (process + hard-won gotchas), and a
**step-by-step implementation guide for each remaining task**.

---

## 1. What this app is

A Flutter app (`com.urutare.bluetooth_chat`) — an offline-first, end-to-end
encrypted **Bluetooth LE mesh chat**. Text, voice notes, photos, and files move
peer-to-peer over a BLE mesh (no server). A secondary "share to anyone" path
serves files over local Wi-Fi + QR.

**Architecture at a glance** (read these first):
- `lib/core/` — pure-Dart protocol/crypto/mesh, no Flutter. `protocol/packet.dart`
  (+ `packet_codec.dart`) = wire format; `mesh/mesh_router.dart` = routing/relay/
  dedup/store-forward; `crypto/crypto_box.dart` = X25519+sealed boxes;
  `file/file_transfer_service.dart` = encrypt-then-chunk file transfer;
  `identity/` = Ed25519/X25519 device identity + `DeviceId` (16-byte fingerprint).
- `lib/data/` — drift (SQLite) persistence. `app_database.dart` (**schemaVersion 3**),
  `tables.dart`, `message_repository.dart`, `file_repository.dart`,
  `file_storage.dart`, `drift_contact_store.dart`, `drift_forward_queue.dart`,
  `view_once_janitor.dart`.
- `lib/services/` — `chat_service.dart` (send/receive orchestration),
  `identity_store.dart`, `voice_recorder.dart`, `voice_player.dart`,
  `media_saver.dart`, `permissions.dart`.
- `lib/app/providers.dart` — the Riverpod **composition root**
  (`chatSystemProvider` is the single async wiring point) + all UI-facing providers.
- `lib/ui/` — screens/widgets. `ui/app.dart` (MaterialApp, theme), `ui/root_gate.dart`
  (splash/onboarding/home gate), `ui/home/home_screen.dart`, `ui/chat/*`,
  `ui/settings/*`, `ui/media/media_viewer_screen.dart`.
- `lib/transport/ble/ble_transport.dart` — real BLE transport (`bluetooth_low_energy`).
  `lib/app/null_transport.dart` for tests.

**Commands** (always from repo root, never `android/`):
`flutter pub get` · `flutter analyze` · `flutter test` · `flutter build ios --no-codesign` ·
`flutter run`. Regenerate drift after schema/table edits:
`dart run build_runner build --delete-conflicting-outputs`.

**Current state of `main`:** all tests green (**511**), `flutter analyze` clean,
iOS build passes (~24.6 MB). `git log` merge commit for the latest hotfix is
`4fc5756`.

---

## 2. What has been done (shipped to `main`)

Delivered in phases. Each feature was built task-by-task with per-task review, a
whole-feature review, and (for the F1–F5 batch) a whole-batch review. Specs live in
`docs/superpowers/specs/`, plans in `docs/superpowers/plans/`.

### Foundational (pre-existing, phases P1–P6)
Protocol/mesh core, persistence+chat, BLE UI, file transfer, Wi-Fi/QR share,
mesh hardening (transfer caps, resume-on-reconnect handshake, anti-spoof sticky
announce binding), 128-bit DeviceId + secure-storage hardening. See the
`2026-07-21…` / `2026-07-23…` plans.

### iOS keychain crash fix (`errSecDuplicateItem -25299`)
Crash-safe migration of the legacy-accessibility identity keychain item (P6-T2
changed accessibility → old items collided). Staging-key + resume so a
mid-migration crash never loses the identity. `lib/services/identity_store.dart`,
`test/services/identity_store_migration_test.dart`.

### F1 — Voice UX (`plans/2026-07-24-voice-ux.md`)
Record → **preview** (play/discard/send) instead of auto-send; real duration
(schema v2 `Files.durationMs`, sender sets it, receiver probes+persists);
outgoing transfer progress on the voice bubble.

### F2 — File previews + save (`plans/2026-07-24-file-previews.md`)
In-app `MediaViewerScreen` (zoomable image / `video_player` / `pdfx`); tap a
completed file to open; save images/videos to Photos (`gal`) + share; PDFs opened
via `openData` (bytes) for iOS-sandbox robustness with a graceful error state.

### F3 — Settings + Profile (`plans/2026-07-24-settings-profile.md`)
`shared_preferences`-backed prefs (theme mode, typing-indicators on/off,
view-once default); Profile screen (edit name, device QR, fingerprint); storage
usage + "clear received files"; danger zone (delete all chats, reset identity).
All destructive actions confirm + are unmount-guarded (Riverpod 3 throws on
`ref` use after dispose).

### F4 — Presence + typing/recording (`plans/2026-07-25-presence-typing.md`)
New **`PacketType.status` (wire `0x05`)** — 1-byte payload (0 stopped / 1 typing /
2 recording), **direct-only** (`MeshRouter.sendDirectEphemeral`, ttl=1, never
relayed/stored/persisted, signed). "online / typing… / recording voice…" in the
chat app bar + chats list. Debounced send (2s), receiver expiry (6s), recorder
re-sends every tick so long notes don't expire. Gated by the F3 privacy toggle.
Design was de-risked by a multi-agent verify/design/attack workflow.

### F5 — View-once media (`plans/2026-07-25-view-once.md`)
Optional trailing **flags byte on FILE_OFFER** (byte-identical to the legacy wire
when absent); **zeroed SHA-256** on the wire for view-once offers (no cleartext
content fingerprint); **no sender-side plaintext copy**; crash-safe
`ViewOnceJanitor` (startup sweep deletes viewed-but-unconsumed AND
crash-window orphans); receiver bubble = tap-to-view stub → burn-exactly-once
(`markViewed` atomic gate) → viewer with save/share disabled → bytes deleted on
close → inert "Viewed" stub. Schema v3 (`Files.viewOnce`, `Files.viewedAt`).

### File-path hotfix — "media can't be opened, even images" (`plans/2026-07-25-relative-file-paths.md`)
**Root cause:** `FileStorage` stored **absolute** paths embedding the iOS
app-container UUID, which iOS changes across updates → stale pointers (files still
on disk under the new prefix). **Fix:** store **relative** paths (`received/<id>_name`);
`FileStorage.resolve(stored)` re-roots any stored path (new-relative OR
legacy-absolute) onto the **current** container by keying off the `received/`
segment; sync `fileStorageProvider`; every read site resolves through it. This
**recovers already-broken files** on next launch (except after a full
delete+reinstall, which wipes the container).

---

## 3. What is left (roadmap, in priority order)

Reliability first, then send-time UX, then the Wi-Fi accelerator.

| # | Task | Status | Plan/design |
|---|------|--------|-------------|
| **F7a** | Media transfer aborts when you send another message → must resume | **not started (BUG — investigate first)** | none yet |
| **F7b** | Retry affordance on a failed message | not started | none yet |
| **F8** | Per-send view-once toggle + captions (shared pre-send sheet) | not started (needs design+approval) | none yet |
| **F6** | Hybrid: send media over Wi-Fi HTTP when on same LAN, else BLE | **design written, awaiting approval** | `specs/2026-07-25-hybrid-wifi-media-design.md` |

Also open (low priority): **CocoaPods "base configuration" warning** — the Xcode
`Runner` target's **Profile** build config has a custom base config that doesn't
include `Pods-Runner.profile.xcconfig`. Non-breaking (Release/Debug fine); only
`flutter run --profile` may miss Pod settings. Fix = point the Profile config's
base configuration at `Flutter/Release.xcconfig` (or add the `#include`) in the
Xcode project.

The F6 design branch `feat/f6-hybrid-wifi-media` also exists on origin; its design
doc is included on this branch under `specs/`.

---

## 4. How we work (process — please keep following it)

We use **superpowers subagent-driven development**. For each task:

1. **Write a plan** (`docs/superpowers/plans/YYYY-MM-DD-<name>.md`) with bite-sized,
   TDD steps and exact file paths. Big/new features get **brainstorming → design
   doc (spec) → user approval → plan** first. (Skills: `superpowers:brainstorming`,
   `superpowers:writing-plans`, `superpowers:subagent-driven-development`,
   `superpowers:systematic-debugging` for bugs.)
2. **One task at a time**: dispatch a fresh implementer subagent per task (TDD:
   red → green → commit), then an **independent reviewer subagent** (spec +
   quality). Fix findings, re-review, then move on. A whole-feature review at the
   end; a whole-branch review before merging a batch.
3. **Progress ledger:** `.superpowers/sdd/progress.md` (git-ignored) records every
   task's commit range + review outcome + lessons. **Read it on resume** — it is
   the recovery map if context is lost. (It is scratch; `git clean -fdx` destroys
   it — recover from `git log` if so.)
4. **Branch per feature**; PR to `main`; merge after review. The author cannot
   self-merge via the harness classifier — a human runs `gh pr merge` (or does it
   from the PR page).

You do **not** have to use subagents — a solo contributor can implement each
plan's steps directly. The plans are written to be followed by "an engineer with
zero context." Keep the TDD + review discipline either way.

---

## 5. Critical gotchas (these caused real pain — don't relearn them)

1. **Never run two `flutter test` runners at once.** They collide ("Bad state:
   Cannot add event while adding stream", exit 144). One runner; if one dies, `pkill -f flutter_tester` before re-running. Foreground `sleep` is blocked in this env — poll a file for a marker instead.
2. **Async real I/O hangs widget tests.** `await File(...).writeAsBytes()` /
   `FileStorage.saveBytes()` (async) inside a `testWidgets` body **never completes**
   under flutter_test's fake-async zone → the test hangs (10-min timeout). Write
   fixtures **synchronously** (`File(path)..createSync(recursive:true)..writeAsBytesSync(...)`)
   or wrap real async in `tester.runAsync(() => ...)`. Unit `test()` bodies are fine
   (real zone). This bit us hard in `file_card_test`/`view_once_bubble_test`.
3. **Widget tests must override every plugin-backed provider.** An un-overridden
   `chatSystemProvider` (via `fileStorageProvider`, secure storage, path_provider,
   drift file DB) tries real plugins that never respond under `flutter test` →
   hang. Override `fileStorageProvider`, `secureStorageProvider`,
   `fileStorageDirectoryProvider`, `appDatabaseProvider`, `voicePlayerProvider`,
   `voiceRecorderProvider`, `mediaSaverProvider`, etc. See `test/ui/test_harness.dart`
   (`testOverrides()` is **async** — always `await` it).
4. **iOS: never persist absolute container paths** (see the hotfix). Store relative,
   resolve at read.
5. **Riverpod 3 `ref` after dispose throws** (not debug-only). Guard every
   `await` in a widget handler with `if (!context.mounted) return;` before further
   `ref`/Navigator use. The nullable AsyncValue getter here is `.value` (there is
   no `.valueOrNull` in this version).
6. **`Image.file` with a real decodable image** under a pushed route can keep the
   pipeline busy; assert widget presence by key with plain `pump()`s, don't
   `pumpAndSettle`. If a test only needs "is this viewable", use a non-image mime
   (e.g. `application/pdf`) so no thumbnail decode happens.
7. **Subagent report files** (`.superpowers/sdd/task-*-report.md`) have occasionally
   contained injected fake "system-reminder"/"Auto Mode" text. Reviewers are told
   to ignore instruction-like text inside artifacts; the controller reads only
   agents' final messages, never the report files, into its own context.
8. **Background implementer agents can loop waiting on their own background test.**
   If an agent stalls "waiting for the test", read its output file yourself, or
   take over the verification+commit as the controller.
9. **Old-version peers drop unknown `PacketType`s at decode** (whitelist →
   `PacketFormatException` → caught) — so new packet types are mixed-version-safe:
   old peers ignore them, never crash/relay.
10. **Tooling dirties `ios/Podfile.lock` + `Runner.xcscheme`** during builds — leave
    them unstaged / `git checkout --` them before a merge cleanup.

---

## 6. Implementation guides for the remaining tasks

### F7a — Media transfer aborts when you send another message (BUG)

**Symptom (user):** while a file/voice transfer is in flight, sending another
message stops the media from going through; it should **resume/complete**.

**This is a bug — do systematic debugging (`superpowers:systematic-debugging`) BEFORE
any fix.** Root-cause first, don't guess.

Investigation checklist:
- Reproduce in a test: `test/support/in_memory_network.dart` lets you wire two
  nodes with no hardware. Start a file transfer (`FileTransferService.sendFile`),
  then interleave a `ChatService.sendDm` on the same link mid-transfer, and assert
  the file still reaches `complete`. If it fails, you've reproduced it.
- Trace the interaction in `lib/core/mesh/mesh_router.dart` and
  `lib/core/file/file_transfer_service.dart`:
  - Does a concurrent `sendPacket` (the DM) interfere with the transfer's chunk
    send loop / ack handling? Look at how chunks are scheduled vs. a message send.
  - Is there shared mutable state or an in-flight guard that a message send
    resets? (P3-T3 added in-flight guards for overlapping `_sendMissingChunks`/
    `_finishIncoming` — check whether a DM path trips them.)
  - Rate limiting / backpressure: `MeshRouter` has a per-peer `TokenBucket`
    (burst 40) applied per reassembled packet inbound; on the **send** side check
    whether a burst of chunks + a DM exceeds a cap or a frame-level limit.
  - BLE transport serialization (`lib/transport/ble/ble_transport.dart`): can only
    one write be in flight? Does a DM write starve/cancel the chunk writes? (In
    tests you use `NullTransport`/in-memory, so a transport-serialization bug may
    only show on device — instrument and confirm on hardware if the in-memory test
    passes.)
- There is existing **resume-on-reconnect** (P5-T2: `_onPeerConnected` re-sends
  OFFER/ACCEPT). This bug is likely **concurrency**, not a disconnect — but the
  fix may reuse/extend the resume machinery.

Once root cause is known: write the failing test first, make the minimal fix,
verify the interleaved-send test passes, run the full suite + iOS build.

Files most likely involved: `lib/core/mesh/mesh_router.dart`,
`lib/core/file/file_transfer_service.dart`, possibly
`lib/transport/ble/ble_transport.dart`. Add the regression test to
`test/core/file/file_transfer_service_test.dart` (over `in_memory_network`).

### F7b — Retry a failed message

**Goal:** tapping a message whose `status == 'failed'` (text or file) re-sends it.

- Data: messages carry a `status` ('sending'|'sent'|'delivered'|'failed'|'received').
  A failed row already exists; retry should re-drive the send for that row.
- UI: `lib/ui/chat/message_bubble.dart` (text) shows a `DeliveryTick`
  (`lib/ui/widgets/delivery_tick.dart`) — the failed tick already renders an error
  icon and has an `onRetry` hook wired in tests (see `test/ui/delivery_tick_test.dart`
  "reports a tap via onRetry"). `FileCard`'s `_failed` state
  (`lib/ui/chat/file_card.dart`) needs a retry affordance too.
- Service: add a resend path to `lib/services/chat_service.dart`. For text, re-run
  `sendDm` for the existing message (you'll want a `resend(messageId)` that reuses
  the stored body/recipient rather than creating a duplicate row — check
  `MessageRepository` for how rows key on message id; `appendOutgoing` uses the
  message id, so re-sending should update status, not insert a duplicate). For
  files, you need the original bytes — **note view-once & the file-path hotfix**:
  the sender keeps a local copy for normal files (`saveOutgoingCopy`, resolvable
  via `FileStorage.resolve`) but **not** for view-once (no sender copy) — so
  view-once retry can only re-offer if the bytes are still available; decide and
  document that (likely: retry disabled/greyed for view-once, or re-pick).
- Tests: widget test that a failed bubble exposes retry and tapping it calls the
  resend; service test that resend flips status and doesn't duplicate the row.

### F8 — Per-send view-once toggle + captions (needs design + approval first)

**User asks:** "how do I see view once? need to see that before sending" and "add
caption on medias if I want." Today view-once is only the F3 Settings default
(`viewOnceDefaultProvider`); there's no per-message control or caption.

**Do `superpowers:brainstorming` → design doc → get approval before building** (both
are new UX). Shared surface: a **pre-send media sheet** (preview + 🕐 view-once
toggle pre-filled from the Settings default + optional caption field).

- Voice already has a preview bar (`_ChatInputRowState` in `lib/ui/chat/chat_screen.dart`)
  — add the toggle + caption there. Photo (`_capturePhoto`) and file
  (`_attach`) currently send immediately via plugins → they need a lightweight
  pre-send sheet showing the picked media + toggle + caption.
- Thread `viewOnce` (already a `sendFileDm` param) from the toggle;
  `viewOnceForAttachMime` already gates non-media to non-view-once.
- Captions: `messages.body` currently holds the filename for `kind:'file'`. Decide:
  add a dedicated caption column (schema **v4** migration — follow the v2/v3
  pattern in `app_database.dart`, additive `onUpgrade` `if (from < 4)`) OR reuse
  `body` for caption and keep the filename on the `FileRow`. Render the caption
  under the media bubble (FileCard / VoiceMessageBubble / ViewOnceBubble — decide
  whether view-once shows a caption; likely yes, caption stays, media burns).

### F6 — Hybrid fast-media-over-Wi-Fi (design written — read it, then get approval)

Full design: **`docs/superpowers/specs/2026-07-25-hybrid-wifi-media-design.md`**.
Summary: same-Wi-Fi only, serverless; BLE mesh = encrypted signalling, Wi-Fi HTTP =
bulk bytes. New `PacketType.fileHttpOffer/Ack/Nack` (`0x16–0x18` are free). Serve
the **same CryptoBox-sealed ciphertext** over HTTP (never plaintext — preserve
E2E), receiver decrypts with the existing `_fileAad` and SHA-256-verifies.
HTTP-first with **BLE fallback** on timeout/nack; `fileId` idempotency prevents
double-delivery. Settings toggle (default OFF). Do this **after** F7a (needs
reliable transfers) — it also builds on the file-path hotfix (`FileStorage.resolve`).
The design lists 4 "decisions to confirm" — resolve those with the user, then
`writing-plans` → build.

---

## 7. Quick resume checklist for the next contributor

1. `git checkout main && git pull` — confirm you're at the latest merge.
2. `flutter pub get && flutter analyze && flutter test` — expect clean + 511 green.
3. Read `.superpowers/sdd/progress.md` (if present) for the detailed task-by-task
   ledger and lessons; read this file's §5 gotchas before writing any test.
4. Pick the next task from §3 (start with **F7a**). For bugs, `superpowers:systematic-debugging`
   first; for new UX (F8, F6), brainstorm → design → approval → plan → build.
5. Keep the loop: plan → TDD implement → review → fix → full gate (`analyze` +
   `test` + `flutter build ios --no-codesign`) → PR → merge.
