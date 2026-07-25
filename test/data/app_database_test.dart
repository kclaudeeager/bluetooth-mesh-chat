import 'package:bluetooth_chat/data/app_database.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('schemaVersion is 3', () {
    expect(db.schemaVersion, 3);
  });

  test('Contacts: BLOB round-trips as bytes, bool round-trips, nullable int can be null and non-null', () async {
    final ed25519 = Uint8List.fromList(List.generate(32, (i) => i));
    final x25519 = Uint8List.fromList(List.generate(32, (i) => 31 - i));

    await db.into(db.contacts).insert(
          ContactsCompanion.insert(
            fingerprint: 'fp-1',
            ed25519Pub: ed25519,
            x25519Pub: x25519,
            displayName: 'Alice',
            verified: const Value(true),
            lastSeenAt: 1000,
            keyChangedAt: const Value(null),
          ),
        );

    final row = await (db.select(db.contacts)
          ..where((t) => t.fingerprint.equals('fp-1')))
        .getSingle();

    expect(row.ed25519Pub, equals(ed25519));
    expect(row.x25519Pub, equals(x25519));
    expect(row.verified, isTrue);
    expect(row.keyChangedAt, isNull);
    expect(row.displayName, 'Alice');
    expect(row.lastSeenAt, 1000);

    // Now update with a non-null keyChangedAt to prove the nullable int can
    // also hold a value.
    await (db.update(db.contacts)..where((t) => t.fingerprint.equals('fp-1')))
        .write(const ContactsCompanion(keyChangedAt: Value(2000)));

    final updated = await (db.select(db.contacts)
          ..where((t) => t.fingerprint.equals('fp-1')))
        .getSingle();
    expect(updated.keyChangedAt, 2000);
  });

  test('Contacts: verified defaults to false when omitted', () async {
    await db.into(db.contacts).insert(
          ContactsCompanion.insert(
            fingerprint: 'fp-default',
            ed25519Pub: Uint8List(0),
            x25519Pub: Uint8List(0),
            displayName: 'Bob',
            lastSeenAt: 0,
          ),
        );

    final row = await (db.select(db.contacts)
          ..where((t) => t.fingerprint.equals('fp-default')))
        .getSingle();
    expect(row.verified, isFalse);
  });

  test('Conversations: insert and read back, contactId nullable', () async {
    await db.into(db.conversations).insert(
          ConversationsCompanion.insert(
            id: 'conv-1',
            kind: 'dm',
            contactId: const Value('fp-1'),
          ),
        );
    await db.into(db.conversations).insert(
          ConversationsCompanion.insert(
            id: 'conv-nearby',
            kind: 'nearby',
          ),
        );

    final dm = await (db.select(db.conversations)
          ..where((t) => t.id.equals('conv-1')))
        .getSingle();
    expect(dm.kind, 'dm');
    expect(dm.contactId, 'fp-1');

    final nearby = await (db.select(db.conversations)
          ..where((t) => t.id.equals('conv-nearby')))
        .getSingle();
    expect(nearby.contactId, isNull);
  });

  test('Messages: insert and read back, nullable body/fileId/deliveredAt', () async {
    await db.into(db.messages).insert(
          MessagesCompanion.insert(
            id: 'msg-1',
            conversationId: 'conv-1',
            senderId: 'fp-1',
            kind: 'text',
            body: const Value('hello'),
            status: 'sent',
            createdAt: 1234,
          ),
        );

    final row = await (db.select(db.messages)
          ..where((t) => t.id.equals('msg-1')))
        .getSingle();
    expect(row.body, 'hello');
    expect(row.fileId, isNull);
    expect(row.deliveredAt, isNull);
    expect(row.status, 'sent');

    await (db.update(db.messages)..where((t) => t.id.equals('msg-1')))
        .write(const MessagesCompanion(
      deliveredAt: Value(5678),
      status: Value('delivered'),
    ));

    final updated = await (db.select(db.messages)
          ..where((t) => t.id.equals('msg-1')))
        .getSingle();
    expect(updated.deliveredAt, 5678);
    expect(updated.status, 'delivered');
  });

  test('Files: insert and read back, bytesTransferred defaults to 0, durationMs is nullable', () async {
    await db.into(db.files).insert(
          FilesCompanion.insert(
            id: 'file-1',
            name: 'photo.png',
            mime: 'image/png',
            size: 4096,
            sha256: 'deadbeef',
            direction: 'incoming',
            state: 'pending',
          ),
        );

    final row = await (db.select(db.files)
          ..where((t) => t.id.equals('file-1')))
        .getSingle();
    expect(row.bytesTransferred, 0);
    expect(row.localPath, isNull);
    expect(row.durationMs, isNull);
    expect(row.name, 'photo.png');
    expect(row.direction, 'incoming');

    // Update durationMs to verify it can hold a value
    await (db.update(db.files)..where((t) => t.id.equals('file-1')))
        .write(const FilesCompanion(durationMs: Value(5000)));

    final updated = await (db.select(db.files)
          ..where((t) => t.id.equals('file-1')))
        .getSingle();
    expect(updated.durationMs, 5000);
  });

  test('ForwardQueueRows: BLOB round-trips as bytes', () async {
    final packet = Uint8List.fromList([1, 2, 3, 4, 5]);
    await db.into(db.forwardQueueRows).insert(
          ForwardQueueRowsCompanion.insert(
            packetId: 'pkt-1',
            recipientId: 'fp-2',
            packetBytes: packet,
            queuedAt: 100,
            expiresAt: 200,
          ),
        );

    final row = await (db.select(db.forwardQueueRows)
          ..where((t) => t.packetId.equals('pkt-1')))
        .getSingle();
    expect(row.packetBytes, equals(packet));
    expect(row.recipientId, 'fp-2');
    expect(row.queuedAt, 100);
    expect(row.expiresAt, 200);
  });

  test('SeenPackets: insert and read back', () async {
    await db.into(db.seenPackets).insert(
          SeenPacketsCompanion.insert(
            messageId: 'msg-seen-1',
            seenAt: 42,
          ),
        );

    final row = await (db.select(db.seenPackets)
          ..where((t) => t.messageId.equals('msg-seen-1')))
        .getSingle();
    expect(row.seenAt, 42);
  });
}
