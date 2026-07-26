# F8 — Per-Send View-Once Toggle + Captions — Design

**Date:** 2026-07-26
**Status:** IMPLEMENTED (per-send view-once toggle + captions). Note: captions
are currently stored/rendered **sender-side only** — they are not transmitted
over the wire (the fileOffer codec was intentionally left unchanged, per the
"out of scope: captions on received media" line below), so the recipient does
not yet see them. Extending the offer to carry the caption is a follow-up.
Voice notes reuse the same `PreSendMediaSheet` rather than inline controls.

## Problem

Today view-once is only a global Settings toggle (`viewOnceDefaultProvider`,
default OFF). There's no way to override it per-message, and no way to add a
caption to media before sending. Users want to:
1. See and toggle view-once **before each send** (not just in Settings)
2. Add a short caption/description to photos, voice notes, and files

## Scope

- **Per-send view-once toggle:** after picking a file or taking a photo, a
  lightweight pre-send sheet shows the media + a view-once toggle (pre-filled
  from the Settings default). The user can flip it per-send. Voice notes get
  the same toggle on their existing preview bar.
- **Captions:** an optional text field in the pre-send sheet. Rendered under
  the media bubble in the chat. Max ~200 characters.
- **Out of scope:** captions on text messages (they're already the message);
  captions on received media (sender-only); editing captions after send.

## Design decisions

### 1. Caption storage: dedicated `caption` column (schema v4)

Add a nullable `caption` text column to the `Messages` table. This avoids
overloading `message.body` (which holds the filename for `kind:'file'`
messages today). The filename stays in `files.name` and `message.body`;
the caption is a new, separate field.

Schema v4 migration follows the existing v2/v3 pattern in `app_database.dart`:
```dart
if (from < 4) {
  m.addColumn(messages, messages.caption);
}
```

`sendFileDm` gains an optional `caption` parameter, stored in the new column.

### 2. Pre-send sheet for files and camera photos

After `FilePicker.pickFiles()` or `ImagePicker().pickImage()`, instead of
calling `sendFileDm` immediately, show a **bottom sheet** with:
- **Preview:** image thumbnail (if image/video) or file icon + name + size
- **View-once toggle:** `SwitchListTile`, pre-filled from
  `viewOnceDefaultProvider`, overridable per-send. Gated by
  `viewOnceForAttachMime` (same logic as today — plain documents can't be
  view-once).
- **Caption field:** `TextField`, max 200 chars, hint "Add a caption…"
  (optional, no validation required — empty = no caption)
- **Send / Discard buttons**

The sheet is a new `PreSendMediaSheet` widget (stateful, takes the picked
bytes/name/mime and returns the send options).

### 3. Voice note preview: extend existing bar

The voice preview bar already has play/discard/send. Add:
- A small view-once toggle icon button (same pre-filled logic)
- A caption field below the timer (expandable, collapses to a single line
  when empty)

### 4. Rendering captions in the chat

- `FileCard` shows `message.caption` (from the `Messages` table) under the
  media content when non-null and non-empty. Falls back to filename when
  no caption.
- `VoiceMessageBubble` shows `message.caption` under the waveform/timer
  when present.
- `ViewOnceBubble` shows `message.caption` under the view-once stub when
  present (caption survives the burn — it's text, not media).

## New/changed components

| Component | Change |
|---|---|
| `lib/data/tables.dart` | Add `caption` column to `Messages` table |
| `lib/data/app_database.dart` | Schema v3→v4 migration (`onUpgrade`) |
| `lib/services/chat_service.dart` | `sendFileDm` gains `caption` param; `appendOutgoing` called with `caption` |
| `lib/data/message_repository.dart` | `appendOutgoing`/`appendIncoming` gain `caption` param |
| `lib/ui/chat/pre_send_media_sheet.dart` (new) | Bottom sheet with preview + view-once toggle + caption + send/discard |
| `lib/ui/chat/chat_screen.dart` | `_attach`/`_capturePhoto` → show `PreSendMediaSheet` instead of immediate send; `_sendPendingVoice` → add toggle + caption to voice preview |
| `lib/ui/chat/file_card.dart` | Render `message.caption` under media when present |
| `lib/ui/chat/voice_message_bubble.dart` | Render `message.caption` under voice note when present |
| `lib/ui/chat/view_once_bubble.dart` | Render `message.caption` under stub when present |

## Testing strategy

- **Unit:** schema v4 migration test (v3→v4 adds caption column, preserves rows)
- **Service:** `sendFileDm` with caption persists it; `sendDm` unaffected
- **Widget:** `PreSendMediaSheet` renders preview, toggle defaults to Settings
  value, caption field accepts text, send returns correct options
- **Widget:** `FileCard`/`VoiceMessageBubble`/`ViewOnceBubble` render caption
  when present, omit when null
