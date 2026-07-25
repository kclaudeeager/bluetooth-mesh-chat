# Chat UX Feature Batch — Design

**Date:** 2026-07-24
**Status:** Approved by user (order, scope, and per-feature decisions confirmed in design dialogue)

## Overview

Six user-requested improvements to the Bluetooth mesh chat, built as five
individually-shippable features (each its own branch/PR with tests), in this
order:

1. **F1 — Voice UX**: preview + send button, duration-shows-0 fix, sending progress
2. **F2 — File previews + save**: in-app viewer (images/video/PDF), save to Photos/Files
3. **F3 — Settings + Profile pages**
4. **F4 — Presence + typing/recording indicators**
5. **F5 — View-once media**

Baseline facts (from code exploration, 2026-07-24):

- Voice recording (`lib/services/voice_recorder.dart`) and playback
  (`lib/services/voice_player.dart`, `lib/ui/chat/voice_message_bubble.dart`)
  exist; `_ChatInputRowState._stopAndSend()` (chat_screen.dart) sends
  immediately on stop with no preview state.
- The voice bubble renders the *position* stream (0:00 until played) and never
  loads total duration — the reported "0 seconds" bug.
- `VoiceMessageBubble` does not watch transfer progress; `FileCard` does.
- `FileCard` already has 160×160 image thumbnails and a share-sheet action;
  no full-screen viewer, no save-to-gallery package.
- No settings or profile screen exists; display name is editable only during
  onboarding; the device QR (`MyCodeDialog`) is only reachable via contact
  detail. `IdentityStore.setDisplayName` works standalone.
- "Reachable now" already derives from `MeshRouter.directPeers` on the Nearby
  tab; there is no wire-level typing/recording signal and no message-expiry /
  view-once schema (`Messages` table has no such columns).
- Navigation is plain `Navigator.push`; Home app bar `actions` is where a
  settings icon goes.

---

## F1 — Voice UX

### Recording flow

`_ChatInputRowState` gains a `preview` state: `idle → recording → preview →
sent`. Stopping **no longer sends**. The preview bar shows:

- ▶︎ play/pause — reuses the shared `VoicePlayer` on a temp file holding the
  recorded bytes;
- total duration text (exact value known from the recording timer);
- 🗑 discard (deletes temp file, back to `idle`);
- **send** button → existing `ChatService.sendFileDm` path, unchanged.

### Duration fix

Add nullable `durationMs` to the `Files` Drift table (schema v2 + migration).

- Sender: written at send time from the recording timer.
- Receiver: the file-transfer wire metadata does not carry duration, so on
  first bubble build where `durationMs == null && localPath != null`, probe
  the file once with a throwaway `just_audio` player, persist the result.
  (Rejected: encoding duration in the filename — no migration needed but
  hacky, and leaks into share-sheet filenames.)
- Bubble renders `position / total`.

### Sending progress

`VoiceMessageBubble` watches `fileTransferProgressProvider(fileId)` the same
way `FileCard` does: progress bar + cancel while transferring, failed state,
player controls only once complete.

---

## F2 — File previews + save

### Viewer

New `MediaViewerScreen`, pushed when tapping a completed file card/thumbnail:

- Images: `InteractiveViewer` zoom/pan (no new dependency).
- Video: `video_player` package, basic controls.
- PDF: `pdfx` package.
- All other mimes: keep the existing share-sheet handoff.

### Save

Save action in the viewer and on file cards:

- Images + videos → Photos app via the `gal` package. Requires
  `NSPhotoLibraryAddUsageDescription` (iOS) and matching Android permissions.
- Everything else → existing share sheet ("Save to Files").

---

## F3 — Settings + Profile

Gear icon in Home app bar `actions` → `SettingsScreen`:

- **Profile header** → `ProfileScreen`: edit display name
  (`IdentityStore.setDisplayName` + provider invalidation), device QR code
  (reuses `MyCodeDialog` content, now reachable from Home), grouped
  fingerprint.
- **Storage**: space used by the `received/` dir; "Clear received files"
  (deletes files, nulls `localPath`, keeps message rows).
- **Appearance**: theme mode system / light / dark.
- **Privacy**: send typing/recording indicators on/off; default view-once for
  sent media.
- **Danger zone**: reset identity (existing recovery flow); delete all chats.

Preference storage: `shared_preferences` (new dep). (Rejected: a Drift
key-value table — avoids the dep but couples UI prefs to the chat DB
lifecycle.)

---

## F4 — Presence + typing/recording indicators

### Online (no wire change)

A contact present in `router.directPeers` is "online". Surfaced as:

- green dot on chats-list avatars;
- "online" subtitle in the chat-screen app bar.

### Typing / recording (new wire signal)

New `PacketType.status`, 1-byte payload: `0` stopped, `1` typing,
`2` recording. Properties:

- **Direct-only**: never forwarded, never queued in the store-and-forward
  queue — ephemeral by construction.
- **Sealed** with the same `CryptoBox` as DMs (activity is not broadcast in
  plaintext).
- **Debounced**: sender emits at most one packet per 3 s while active;
  receiver auto-expires the indicator after 5 s without a refresh.
- Honors the F3 privacy toggle (off ⇒ never sent).

UI: chat app bar shows "typing… / recording voice…"; chats list swaps the
last-message preview line for the indicator while active.

(Rejected: piggybacking status on message packets — would be persisted,
forwarded, and break store-and-forward semantics for ephemeral data.)

---

## F5 — View-once media (delete after view)

- Scope: media (photos + voice + video) only; text is out of scope.
- Schema: `Messages.viewOnce` (bool, default false) + `Messages.viewedAt`
  (nullable). Migration is v2 or v3 depending on ship order with F1.
- Wire: a view-once flag rides the file-transfer **offer** metadata (message
  rows are local-only on each side, so the flag must travel with the
  transfer).
- Receiver UX: bubble is a "🕐 View once" tap target — never a thumbnail.
  Opens in F2's viewer with save/share disabled; on close: file bytes
  deleted, `localPath` nulled, `viewedAt` set; bubble becomes an inert
  "Viewed" stub.
- Sender side: no local outgoing copy saved; sender's bubble shows the
  view-once icon + status only.
- Limitation (accepted): screenshots cannot be blocked — best-effort UX, same
  as mainstream implementations.

---

## Cross-cutting

- **Dependencies added**: `video_player`, `pdfx`, `gal`, `shared_preferences`.
- **Testing**: widget tests for each UI state (voice preview bar, viewer,
  settings toggles, view-once stub); service tests for status packets
  (debounce, expiry, direct-only); Drift migration tests for v2/v3;
  suite stays green per feature.
- **Branching**: one branch/PR per feature, in the listed order. Base is the
  keychain-fix branch until PR #1 merges to main, then rebase.
