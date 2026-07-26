import 'package:drift/drift.dart';

import '../core/crypto/random_bytes.dart';
import '../core/identity/device_id.dart';
import 'app_database.dart';

/// Persists and queries chat messages + conversations over the drift
/// [AppDatabase].
///
/// ## Durable replay defense (`appendIncoming` dedup)
///
/// [appendIncoming] is called whenever a `message` packet is decrypted off
/// the mesh. A malicious or buggy relay can re-deliver the same packet
/// (and therefore the same `messageId`) more than once — the in-memory
/// per-session dedup a `MeshRouter` might do is not enough, because it does
/// not survive an app restart. This repository closes that gap **at the
/// database level**: `messages.id` is the table's primary key, and the
/// insert is issued as `INSERT OR IGNORE ... RETURNING` (drift's
/// `insertReturningOrNull` with `InsertMode.insertOrIgnore`). SQLite
/// enforces the primary-key uniqueness and evaluates the `RETURNING` clause
/// as part of the same statement, so:
/// - the check (does this id exist?) and the insert are a single atomic
///   SQL statement — there is no separate "select then insert" window a
///   concurrent write could land in;
/// - if the id already exists, nothing is written and the driver reports
///   zero rows, so [appendIncoming] returns `null`;
/// - if the id is new, the row is written and returned in the same
///   statement.
///
/// This is race-safe by construction (the guarantee comes from SQLite's own
/// constraint enforcement, not from any lock/mirror this class keeps), and
/// it is durable (the row surviving on disk is itself the dedup record —
/// no separate "seen" table is needed for messages specifically, unlike the
/// packet-level `SeenPackets` table used elsewhere in this schema).
///
/// ## `watchConversations` ordering
///
/// Conversations are ordered by **most-recent-message time** (`MAX(created_at)`
/// over each conversation's messages, via a `LEFT JOIN` + `GROUP BY`), not by
/// a stored "last activity" column. This avoids a second write path that
/// could drift out of sync with the messages table, at the cost of a join on
/// every read — acceptable for a local on-device chat list. A conversation
/// with no messages yet (freshly created via `ensureDm`/`ensureNearby`) has a
/// `NULL` last-activity value and sorts after every conversation that has at
/// least one message (SQLite orders `NULL` last in a `DESC` ordering).
class MessageRepository {
  final AppDatabase _db;
  final int Function() _clock;

  /// [clock] returns unix-epoch milliseconds; defaults to wall-clock time.
  /// Tests inject a deterministic clock.
  MessageRepository(this._db, {int Function()? clock})
      : _clock = clock ?? _wallClockMillis;

  static int _wallClockMillis() => DateTime.now().millisecondsSinceEpoch;

  /// Deterministic id for the single DM conversation with [contactId].
  static String dmConversationId(DeviceId contactId) => 'dm:${contactId.hex}';

  /// Fixed id for the single shared "nearby" broadcast conversation.
  static const String nearbyConversationId = 'nearby';

  /// Finds or creates the `kind='dm'` conversation for [contactId].
  ///
  /// Race-safe the same way [appendIncoming] is: the insert uses
  /// `InsertMode.insertOrIgnore` against the `id` primary key, so concurrent
  /// callers converge on exactly one row without a separate lock.
  Future<Conversation> ensureDm(DeviceId contactId) => _ensureConversation(
        id: dmConversationId(contactId),
        kind: 'dm',
        contactId: contactId.hex,
      );

  /// Finds or creates the single `kind='nearby'` conversation.
  Future<Conversation> ensureNearby() => _ensureConversation(
        id: nearbyConversationId,
        kind: 'nearby',
        contactId: null,
      );

  Future<Conversation> _ensureConversation({
    required String id,
    required String kind,
    required String? contactId,
  }) async {
    await _db.into(_db.conversations).insert(
          ConversationsCompanion.insert(
            id: id,
            kind: kind,
            contactId: Value(contactId),
          ),
          mode: InsertMode.insertOrIgnore,
        );
    return (_db.select(_db.conversations)..where((t) => t.id.equals(id)))
        .getSingle();
  }

  /// Inserts a new outgoing message with status `'sending'`, timestamped
  /// with [_clock]. Returns the persisted row.
  ///
  /// [id] is optional (additive): if omitted, a fresh random id is
  /// generated as before. `ChatService` passes the wire packet's
  /// `messageId` (hex) explicitly here, so the outgoing `Message.id`
  /// equals the id a later DELIVERED receipt will reference — see
  /// `ChatService.sendDm` for why that correlation matters.
  Future<Message> appendOutgoing({
    required String conversationId,
    required String senderId,
    required String kind,
    String? body,
    String? fileId,
    String? id,
    String? caption,
  }) async {
    final resolvedId = id ?? _newMessageId();
    final createdAt = _clock();
    await _db.into(_db.messages).insert(
          MessagesCompanion.insert(
            id: resolvedId,
            conversationId: conversationId,
            senderId: senderId,
            kind: kind,
            body: Value(body),
            fileId: Value(fileId),
            status: 'sending',
            createdAt: createdAt,
            caption: Value(caption),
          ),
        );
    return (_db.select(_db.messages)..where((t) => t.id.equals(resolvedId)))
        .getSingle();
  }

  /// Inserts an incoming message under the GIVEN [messageId] (from the wire
  /// packet, not generated here) with status `'received'`.
  ///
  /// [createdAt] is the sender's claimed timestamp (from the wire packet)
  /// -- UNTRUSTED. Because [watchConversations] orders conversations by
  /// `MAX(createdAt)`, storing it verbatim would let a malicious or buggy
  /// sender put a far-future `createdAt` in an incoming message and pin
  /// their conversation to the top of the recipient's chat list forever.
  /// To prevent that, the stored/ordering timestamp is clamped to
  /// `min(createdAt, _clock())`: a sender can only make their message look
  /// OLDER than it really is (which is harmless — it just sorts lower than
  /// it "should"), never newer than the moment this device actually
  /// received it. A normal, honest (past or present) `createdAt` is stored
  /// unchanged.
  ///
  /// Returns `null` and writes nothing if [messageId] already exists — see
  /// the class doc for why this is atomic and race-safe.
  Future<Message?> appendIncoming({
    required String messageId,
    required String conversationId,
    required String senderId,
    required String kind,
    String? body,
    String? fileId,
    required int createdAt,
    String? caption,
  }) {
    final localNow = _clock();
    final storedCreatedAt = createdAt < localNow ? createdAt : localNow;
    return _db.into(_db.messages).insertReturningOrNull(
          MessagesCompanion.insert(
            id: messageId,
            conversationId: conversationId,
            senderId: senderId,
            kind: kind,
            body: Value(body),
            fileId: Value(fileId),
            status: 'received',
            createdAt: storedCreatedAt,
            caption: Value(caption),
          ),
          mode: InsertMode.insertOrIgnore,
        );
  }

  /// Looks up a single message row by its primary-key [id]. Returns `null`
  /// if no such message exists.
  ///
  /// Used by `ChatService._onReceipt` to authenticate a DELIVERED receipt
  /// against the actual persisted message (its conversation and sender)
  /// before trusting it — see that method's doc for why the receipt's
  /// plaintext-header messageId alone isn't enough.
  Future<Message?> messageById(String id) {
    return (_db.select(_db.messages)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  /// Looks up a single conversation row by its primary-key [id]. Returns
  /// `null` if no such conversation exists.
  Future<Conversation?> conversationById(String id) {
    return (_db.select(_db.conversations)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  /// Updates [messageId]'s status (e.g. `sending` -> `sent` -> `delivered`
  /// or `failed`). When [status] is `'delivered'`, also stamps
  /// `deliveredAt` with [_clock].
  Future<void> markStatus(String messageId, String status) {
    return (_db.update(_db.messages)..where((t) => t.id.equals(messageId)))
        .write(
      MessagesCompanion(
        status: Value(status),
        deliveredAt:
            status == 'delivered' ? Value(_clock()) : const Value.absent(),
      ),
    );
  }

  /// Reactive stream of every message in [conversationId], oldest first.
  /// Re-emits whenever a message in that conversation is inserted, updated,
  /// or deleted.
  Stream<List<Message>> watchConversation(String conversationId) {
    return (_db.select(_db.messages)
          ..where((t) => t.conversationId.equals(conversationId))
          ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]))
        .watch();
  }

  /// Reactive stream of all conversations, most-recently-active first. See
  /// the class doc for the ordering rationale.
  Stream<List<Conversation>> watchConversations() {
    final lastActivity = _db.messages.createdAt.max();
    final query = _db.select(_db.conversations).join([
      leftOuterJoin(
        _db.messages,
        _db.messages.conversationId.equalsExp(_db.conversations.id),
      ),
    ])
      ..addColumns([lastActivity])
      ..groupBy([_db.conversations.id])
      ..orderBy([OrderingTerm(expression: lastActivity, mode: OrderingMode.desc)]);

    return query
        .watch()
        .map((rows) => rows.map((r) => r.readTable(_db.conversations)).toList());
  }

  /// Deletes every message and conversation (the "delete all chats" danger
  /// action). Files metadata/contacts are deliberately untouched — clearing
  /// received files is a separate storage action (see FileStorage).
  Future<void> deleteAllChats() {
    return _db.transaction(() async {
      await _db.delete(_db.messages).go();
      await _db.delete(_db.conversations).go();
    });
  }

  String _newMessageId() {
    final bytes = randomBytes(16);
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }
}
