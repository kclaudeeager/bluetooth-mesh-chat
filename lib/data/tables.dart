import 'package:drift/drift.dart';

/// Column-type decisions (documented per task brief):
/// - Public keys (`ed25519Pub`, `x25519Pub`) and raw wire packets
///   (`packetBytes`) are stored as BLOB (`Uint8List` via drift's `blob()`)
///   rather than hex text, since they are opaque binary data produced/
///   consumed directly by `lib/core/crypto` and never need to be
///   human-readable or queried by substring.
/// - All identifiers that double as protocol-level ids (fingerprints,
///   packet ids, message ids, conversation/contact/file ids) are stored as
///   TEXT, matching how `lib/core` already represents them (hex/base64
///   strings), so no re-encoding is needed at the store boundary.
/// - All timestamps are INTEGER unix-epoch **milliseconds**
///   (`DateTime.now().millisecondsSinceEpoch`), consistently across every
///   table, to match Dart's native `DateTime` millisecond resolution and
///   avoid mixing precisions.

/// Known contacts (peers) discovered via BLE announce / QR pairing.
class Contacts extends Table {
  /// Hex-encoded fingerprint of the contact's identity key. Primary key.
  TextColumn get fingerprint => text()();

  /// Raw Ed25519 public key bytes (signing key).
  BlobColumn get ed25519Pub => blob()();

  /// Raw X25519 public key bytes (key agreement key).
  BlobColumn get x25519Pub => blob()();

  TextColumn get displayName => text()();

  /// Whether the user has manually verified this contact's fingerprint
  /// (e.g. via QR / out-of-band comparison).
  BoolColumn get verified => boolean().withDefault(const Constant(false))();

  /// Unix-epoch millis of the last time this contact was seen/announced.
  IntColumn get lastSeenAt => integer()();

  /// Unix-epoch millis of the last time this contact's keys changed, if
  /// ever (key-rotation / re-pairing detection). Null if never changed.
  IntColumn get keyChangedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {fingerprint};
}

/// A conversation thread: either a 1:1 DM with a known contact, or the
/// shared "nearby" broadcast channel.
class Conversations extends Table {
  TextColumn get id => text()();

  /// 'dm' | 'nearby'
  TextColumn get kind => text()();

  /// References [Contacts.fingerprint]; null for the 'nearby' conversation.
  TextColumn get contactId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A single chat message (text, file-transfer notice, or system event)
/// belonging to a conversation.
@TableIndex(name: 'idx_messages_conversation_id', columns: {#conversationId})
class Messages extends Table {
  TextColumn get id => text()();

  /// References [Conversations.id].
  TextColumn get conversationId => text()();

  /// References [Contacts.fingerprint] of the sender (or the local
  /// identity's fingerprint for outgoing messages).
  TextColumn get senderId => text()();

  /// 'text' | 'file' | 'system'
  TextColumn get kind => text()();

  /// Message text; null for pure file/system messages.
  TextColumn get body => text().nullable()();

  /// References [Files.id]; set when kind == 'file'.
  TextColumn get fileId => text().nullable()();

  /// 'sending' | 'sent' | 'delivered' | 'failed' | 'received'
  TextColumn get status => text()();

  /// Unix-epoch millis when the message was created/sent.
  IntColumn get createdAt => integer()();

  /// Unix-epoch millis when a delivery receipt was received; null until
  /// then.
  IntColumn get deliveredAt => integer().nullable()();

  /// Optional sender-authored caption for a `kind:'file'` message (F8). Kept
  /// separate from [body] (which holds the filename for file messages) so the
  /// filename and the caption never collide. Null = no caption.
  TextColumn get caption => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Metadata for an in-flight or completed file transfer.
@DataClassName('FileRow')
class Files extends Table {
  TextColumn get id => text()();

  TextColumn get name => text()();

  TextColumn get mime => text()();

  IntColumn get size => integer()();

  /// Hex-encoded SHA-256 digest of the file contents, used for integrity
  /// verification per spec §13.
  TextColumn get sha256 => text()();

  /// Path in app documents storage once the file is fully received/
  /// available locally; null until then.
  TextColumn get localPath => text().nullable()();

  /// 'incoming' | 'outgoing'
  TextColumn get direction => text()();

  /// Free-form transfer state (e.g. 'pending', 'transferring', 'complete',
  /// 'failed').
  TextColumn get state => text()();

  IntColumn get bytesTransferred =>
      integer().withDefault(const Constant(0))();

  /// Duration of an audio file in milliseconds, if known. Set at send time
  /// for outgoing voice notes (from the recording timer) and back-filled on
  /// first playback-surface build for incoming ones (probed from the saved
  /// file). Null for non-audio files and for audio rows not yet probed.
  IntColumn get durationMs => integer().nullable()();

  /// True when this file was sent/received as view-once media (F5): the
  /// receiver may open it exactly once, after which its bytes are deleted.
  BoolColumn get viewOnce => boolean().withDefault(const Constant(false))();

  /// Unix-epoch millis when a view-once file was opened (burned); null
  /// until viewed. Deliberately NOT carried forward by FileRepository.upsert
  /// — see that class's doc.
  IntColumn get viewedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Store-and-forward queue: packets held for a peer that is currently
/// unreachable, to be delivered once they are seen again.
class ForwardQueueRows extends Table {
  /// Hex-encoded packet id. Primary key.
  TextColumn get packetId => text()();

  /// Fingerprint of the intended final recipient.
  TextColumn get recipientId => text()();

  /// Raw serialized wire packet bytes.
  BlobColumn get packetBytes => blob()();

  /// Unix-epoch millis when this packet was enqueued.
  IntColumn get queuedAt => integer()();

  /// Unix-epoch millis after which this packet should be dropped.
  IntColumn get expiresAt => integer()();

  @override
  Set<Column> get primaryKey => {packetId};
}

/// Durable replay-defense dedup table: every message id we have already
/// seen/delivered, so a replayed packet is not re-persisted or
/// re-delivered even across app restarts.
class SeenPackets extends Table {
  TextColumn get messageId => text()();

  /// Unix-epoch millis when this message id was first seen.
  IntColumn get seenAt => integer()();

  @override
  Set<Column> get primaryKey => {messageId};
}
