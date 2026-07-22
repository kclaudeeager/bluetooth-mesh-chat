import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/message_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  final alice = DeviceId.fromHex('0102030405060708');
  final bob = DeviceId.fromHex('1112131415161718');

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('ensureDm / ensureNearby', () {
    test('ensureDm is idempotent for the same contact', () async {
      final repo = MessageRepository(db);
      final first = await repo.ensureDm(alice);
      final second = await repo.ensureDm(alice);

      expect(second.id, first.id);
      expect(first.kind, 'dm');
      expect(first.contactId, alice.hex);

      final rows = await db.select(db.conversations).get();
      expect(rows.length, 1); // no duplicate row
    });

    test('ensureDm creates distinct conversations for distinct contacts',
        () async {
      final repo = MessageRepository(db);
      final aliceConvo = await repo.ensureDm(alice);
      final bobConvo = await repo.ensureDm(bob);

      expect(aliceConvo.id, isNot(bobConvo.id));
      final rows = await db.select(db.conversations).get();
      expect(rows.length, 2);
    });

    test('ensureNearby is idempotent', () async {
      final repo = MessageRepository(db);
      final first = await repo.ensureNearby();
      final second = await repo.ensureNearby();

      expect(second.id, first.id);
      expect(first.kind, 'nearby');
      expect(first.contactId, isNull);

      final rows = await db.select(db.conversations).get();
      expect(rows.length, 1);
    });
  });

  group('appendOutgoing / markStatus', () {
    test('appendOutgoing creates a sending message with a generated id',
        () async {
      var now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      final repo = MessageRepository(db, clock: () => now);
      final convo = await repo.ensureDm(bob);

      final msg = await repo.appendOutgoing(
        conversationId: convo.id,
        senderId: alice.hex,
        kind: 'text',
        body: 'hi bob',
      );

      expect(msg.id, isNotEmpty);
      expect(msg.status, 'sending');
      expect(msg.body, 'hi bob');
      expect(msg.createdAt, now);
      expect(msg.deliveredAt, isNull);
    });

    test('markStatus transitions sending -> sent -> delivered, stamping '
        'deliveredAt only on delivered', () async {
      var now = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      final repo = MessageRepository(db, clock: () => now);
      final convo = await repo.ensureDm(bob);
      final msg = await repo.appendOutgoing(
        conversationId: convo.id,
        senderId: alice.hex,
        kind: 'text',
        body: 'hi bob',
      );

      await repo.markStatus(msg.id, 'sent');
      var reloaded = await (db.select(db.messages)
            ..where((t) => t.id.equals(msg.id)))
          .getSingle();
      expect(reloaded.status, 'sent');
      expect(reloaded.deliveredAt, isNull);

      now = DateTime.utc(2026, 1, 1, 0, 0, 5).millisecondsSinceEpoch;
      await repo.markStatus(msg.id, 'delivered');
      reloaded = await (db.select(db.messages)
            ..where((t) => t.id.equals(msg.id)))
          .getSingle();
      expect(reloaded.status, 'delivered');
      expect(reloaded.deliveredAt, now);
    });
  });

  group('appendIncoming durable dedup', () {
    test('persists a received message', () async {
      final repo = MessageRepository(db);
      final convo = await repo.ensureDm(bob);

      final msg = await repo.appendIncoming(
        messageId: 'wire-id-1',
        conversationId: convo.id,
        senderId: bob.hex,
        kind: 'text',
        body: 'hello alice',
        createdAt: 1000,
      );

      expect(msg, isNotNull);
      expect(msg!.id, 'wire-id-1');
      expect(msg.status, 'received');
      expect(msg.body, 'hello alice');
      expect(msg.createdAt, 1000);
    });

    test('replaying the same messageId returns null and does not duplicate',
        () async {
      final repo = MessageRepository(db);
      final convo = await repo.ensureDm(bob);

      final first = await repo.appendIncoming(
        messageId: 'wire-id-2',
        conversationId: convo.id,
        senderId: bob.hex,
        kind: 'text',
        body: 'hello once',
        createdAt: 1000,
      );
      expect(first, isNotNull);

      final replay = await repo.appendIncoming(
        messageId: 'wire-id-2',
        conversationId: convo.id,
        senderId: bob.hex,
        kind: 'text',
        body: 'hello once (replayed)',
        createdAt: 2000,
      );
      expect(replay, isNull); // dedup — no row written

      final rows = await (db.select(db.messages)
            ..where((t) => t.id.equals('wire-id-2')))
          .get();
      expect(rows.length, 1); // durable dedup: row count stays 1
      expect(rows.single.body, 'hello once'); // original content untouched
    });

    test('appendIncoming with fileId persists a file-kind message carrying '
        'it', () async {
      final repo = MessageRepository(db);
      final convo = await repo.ensureDm(bob);

      final msg = await repo.appendIncoming(
        messageId: 'wire-id-3',
        conversationId: convo.id,
        senderId: bob.hex,
        kind: 'file',
        body: 'photo.jpg',
        fileId: 'abcd1234',
        createdAt: 1500,
      );

      expect(msg, isNotNull);
      expect(msg!.kind, 'file');
      expect(msg.fileId, 'abcd1234');
      expect(msg.body, 'photo.jpg');
    });
  });

  group('watchConversation', () {
    test('emits the current list and re-emits after an insert, ordered by '
        'createdAt ascending', () async {
      final repo = MessageRepository(db);
      final convo = await repo.ensureDm(bob);

      final emissions = <List<String>>[];
      final sub = repo.watchConversation(convo.id).listen((rows) {
        emissions.add(rows.map((m) => m.id).toList());
      });

      // Let the initial (empty) emission land.
      await pumpEventQueue();
      expect(emissions.length, 1);
      expect(emissions.first, isEmpty);

      await repo.appendIncoming(
        messageId: 'm1',
        conversationId: convo.id,
        senderId: bob.hex,
        kind: 'text',
        body: 'first',
        createdAt: 1000,
      );
      await pumpEventQueue();
      expect(emissions.length, 2);
      expect(emissions.last, ['m1']);

      await repo.appendIncoming(
        messageId: 'm2',
        conversationId: convo.id,
        senderId: bob.hex,
        kind: 'text',
        body: 'second',
        createdAt: 500, // earlier than m1's createdAt
      );
      await pumpEventQueue();
      expect(emissions.length, 3);
      // Ordered by createdAt ascending: m2 (500) before m1 (1000).
      expect(emissions.last, ['m2', 'm1']);

      await sub.cancel();
    });
  });

  group('watchConversations', () {
    test('orders conversations by most-recent-message time, most recent '
        'first', () async {
      final repo = MessageRepository(db);
      final aliceConvo = await repo.ensureDm(alice);
      final bobConvo = await repo.ensureDm(bob);
      final nearby = await repo.ensureNearby();

      final emissions = <List<String>>[];
      final sub = repo.watchConversations().listen((rows) {
        emissions.add(rows.map((c) => c.id).toList());
      });
      await pumpEventQueue();
      expect(emissions.length, 1);

      // bobConvo gets the most recent message.
      await repo.appendIncoming(
        messageId: 'a1',
        conversationId: aliceConvo.id,
        senderId: alice.hex,
        kind: 'text',
        createdAt: 1000,
      );
      await repo.appendIncoming(
        messageId: 'b1',
        conversationId: bobConvo.id,
        senderId: bob.hex,
        kind: 'text',
        createdAt: 5000,
      );
      await pumpEventQueue();

      final latest = emissions.last;
      // bobConvo (createdAt 5000) before aliceConvo (createdAt 1000);
      // nearby (no messages) sorts last.
      expect(latest.indexOf(bobConvo.id), lessThan(latest.indexOf(aliceConvo.id)));
      expect(latest.indexOf(aliceConvo.id), lessThan(latest.indexOf(nearby.id)));

      await sub.cancel();
    });
  });
}
