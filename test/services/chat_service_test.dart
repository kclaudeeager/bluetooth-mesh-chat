import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_chat/core/crypto/crypto_box.dart';
import 'package:bluetooth_chat/core/crypto/random_bytes.dart';
import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/core/protocol/announce_payload.dart';
import 'package:bluetooth_chat/core/protocol/fragmenter.dart';
import 'package:bluetooth_chat/core/protocol/packet.dart';
import 'package:bluetooth_chat/core/protocol/packet_builder.dart';
import 'package:bluetooth_chat/core/protocol/packet_codec.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/file_repository.dart';
import 'package:bluetooth_chat/data/file_storage.dart';
import 'package:bluetooth_chat/data/message_repository.dart';
import 'package:bluetooth_chat/services/chat_service.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/in_memory_network.dart';
import '../support/test_nodes.dart' show settle;

/// One full app node for ChatService tests: identity + MeshRouter (over
/// InMemoryNetwork) + an in-memory drift AppDatabase/MessageRepository +
/// a ChatService wired to all of it. Extends the Phase 1 `test_nodes.dart`
/// `Node` pattern with the Phase 2 persistence/crypto layers.
class ChatNode {
  final Identity identity;
  final MeshRouter router;
  final ContactStore contacts;
  final AppDatabase db;
  final MessageRepository messages;
  final FileTransferService fileTransfer;
  final FileRepository fileRepository;
  final FileStorage fileStorage;
  final ChatService chat;

  ChatNode._(
    this.identity,
    this.router,
    this.contacts,
    this.db,
    this.messages,
    this.fileTransfer,
    this.fileRepository,
    this.fileStorage,
    this.chat,
  );

  static Future<ChatNode> create(
    InMemoryNetwork net,
    String name, {
    int Function()? epochClock,
    int Function()? chatClock,
    Directory? fileDir,
    FileStorage? fileStorageOverride,
    bool Function()? shareActivity,
  }) async {
    final identity = await Identity.generate(displayName: name);
    final contacts = InMemoryContactStore();
    final router = MeshRouter(
      identity: identity,
      transport: net.node(name),
      contacts: contacts,
      epochClock: epochClock,
    );
    await router.start();
    final db = AppDatabase(NativeDatabase.memory());
    final messages = MessageRepository(db);
    final fileTransfer = FileTransferService(
      identity: identity,
      router: router,
      contacts: contacts,
    );
    await fileTransfer.start();
    final fileRepository = FileRepository(db);
    // Mirrors the composition root's `fileTransfer.events` -> `upsert`
    // wiring (`lib/app/providers.dart`), which this unit-test harness
    // otherwise has no equivalent of -- needed so a view-once sendFileDm
    // (which deliberately skips `saveOutgoingCopy`) still gets its sender
    // row created/kept in sync via the transfer's own progress events, the
    // same way it works in the real app.
    fileTransfer.events.listen((p) => unawaited(fileRepository.upsert(p)));
    final fileStorage = fileStorageOverride ??
        FileStorage(
          fileDir ?? Directory.systemTemp.createTempSync('chat_service_test_'),
        );
    final chat = ChatService(
      identity: identity,
      router: router,
      contacts: contacts,
      messages: messages,
      fileTransfer: fileTransfer,
      fileRepository: fileRepository,
      fileStorage: fileStorage,
      clock: chatClock,
      shareActivity: shareActivity,
    );
    await chat.start();
    return ChatNode._(
      identity,
      router,
      contacts,
      db,
      messages,
      fileTransfer,
      fileRepository,
      fileStorage,
      chat,
    );
  }

  Future<DeviceId> get id => identity.deviceId;

  Future<List<Message>> messagesIn(String conversationId) => (db.select(
        db.messages,
      )..where((t) => t.conversationId.equals(conversationId)))
          .get();
}

/// [FileStorage] test double whose [saveBytes] always throws -- simulates a
/// disk-full/IO error writing the sender's own outgoing-copy replay file
/// (see `ChatService.sendFileDm`'s Finding 3 fix: this must never strand
/// the message row at 'sending').
class _ThrowingFileStorage extends FileStorage {
  _ThrowingFileStorage() : super(Directory.systemTemp);

  @override
  Future<String> saveBytes({
    required String id,
    required String name,
    required Uint8List bytes,
  }) {
    throw StateError('simulated disk error writing outgoing copy');
  }
}

/// True if [needle] appears contiguously anywhere in [haystack] — used to
/// prove a wire frame does NOT contain the DM plaintext, without relying on
/// (possibly misleading) UTF-8 decoding of encrypted bytes.
bool _containsBytes(Uint8List haystack, List<int> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

/// Inverse of `ChatService._hexOf` — turns a persisted `Message.id` (or any
/// hex string) back into the raw bytes a forged/legitimate DELIVERED
/// receipt's payload would carry.
Uint8List _hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

void main() {
  setUpAll(() {
    // Every test in this file deliberately opens several independent
    // in-memory AppDatabases (one per simulated node/session) — that's the
    // expected, safe pattern here (each has its own NativeDatabase.memory()
    // executor), so silence drift's "opened twice" heuristic warning.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('ChatService: encrypted DM round-trip', () {
    test(
        'A.sendDm(B) decrypts+persists on B, A goes sending -> sent -> '
        'delivered via the receipt, and the wire frame is never plaintext',
        () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');

      // MeshRouter floods to every connected peer, so A's DM to B is also
      // fanned out to this raw tap (which never "delivers" it locally,
      // being unaddressed) — letting us inspect the literal wire bytes.
      final tap = net.node('TAP');
      final tapFrames = <InboundFrame>[];
      tap.inbound.listen(tapFrames.add);
      net.link('A', 'B');
      net.link('A', 'TAP');
      await settle();

      final aId = await a.id;
      final bId = await b.id;
      await a.chat.sendDm(bId, 'the eagle lands at midnight');
      await settle(30);

      // B decrypted and persisted the plaintext.
      final bConvo = await b.messages.ensureDm(aId);
      final bRows = await b.messagesIn(bConvo.id);
      expect(bRows, hasLength(1));
      expect(bRows.single.body, 'the eagle lands at midnight');
      expect(bRows.single.status, 'received');

      // A's outgoing message reached 'delivered' (the DELIVERED receipt
      // round-tripped back), and its Message.id is the wire messageId hex
      // — the same id B's row is stored under, proving the correlation.
      final aConvo = await a.messages.ensureDm(bId);
      final aRows = await a.messagesIn(aConvo.id);
      expect(aRows, hasLength(1));
      expect(aRows.single.status, 'delivered');
      expect(aRows.single.id, bRows.single.id);

      // The wire never carries the plaintext "the eagle lands at midnight"
      // bytes. A long, distinctive needle (vs. a short one like "hi") rules
      // out a coincidental match inside random ciphertext.
      final reassembler = Reassembler();
      const codec = PacketCodec();
      final plaintextOnWire = tapFrames.any((f) {
        final full = reassembler.accept('A', f.bytes);
        if (full == null) return false;
        final decoded = codec.decode(full);
        if (decoded.type != PacketType.message) return false;
        return _containsBytes(
            decoded.payload, utf8.encode('the eagle lands at midnight'));
      });
      expect(plaintextOnWire, isFalse);
    });

    test('tampered header AAD causes decryption to fail (round-trip proof '
        'of AAD binding)', () async {
      // Direct CryptoBox-level proof (not routed through ChatService) that
      // aad/aadFor produce the SAME bytes on both sides only when the
      // packet header is untouched, and that any tamper breaks it.
      final alice = await Identity.generate(displayName: 'Alice');
      final bob = await Identity.generate(displayName: 'Bob');
      final aliceId = await alice.deviceId;
      final bobId = await bob.deviceId;
      final mid = randomBytes(8);
      const ts = 1750000000;

      final aad = CryptoBox.aad(
        messageId: mid,
        senderId: aliceId,
        recipientId: bobId,
        timestamp: ts,
      );
      final sealed = await CryptoBox().encryptFor(
        recipientX25519PublicKey: await bob.x25519PublicBytes,
        plaintext: Uint8List.fromList(utf8.encode('hi bob')),
        aad: aad,
      );
      final packet = await PacketBuilder(alice).build(
        type: PacketType.message,
        recipient: bobId,
        payload: sealed,
        flags: PacketFlags.encrypted,
        messageId: mid,
        timestamp: ts,
      );

      // Correct round-trip: aadFor(packet) reproduces the exact AAD used
      // to encrypt, since sendPacket/build were pinned to the same mid/ts.
      final opened = await CryptoBox().decrypt(
        myX25519KeyPair: bob.x25519KeyPair,
        box: sealed,
        aad: CryptoBox.aadFor(packet),
      );
      expect(utf8.decode(opened), 'hi bob');

      // Tampered header (a relay flipping the timestamp, say): aadFor now
      // differs from what was encrypted, and decryption fails.
      final tamperedAad = CryptoBox.aad(
        messageId: packet.messageId,
        senderId: packet.senderId,
        recipientId: packet.recipientId,
        timestamp: packet.timestamp + 1, // header tampered
      );
      expect(
        () => CryptoBox().decrypt(
          myX25519KeyPair: bob.x25519KeyPair,
          box: sealed,
          aad: tamperedAad,
        ),
        throwsA(isA<Object>()), // SecretBoxAuthenticationError
      );
    });
  });

  group('ChatService: relay cannot read DM plaintext', () {
    test('A-R-B line: R relays the DM but never decrypts or persists its '
        'plaintext', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final r = await ChatNode.create(net, 'R');
      final b = await ChatNode.create(net, 'B');
      net.link('A', 'R');
      net.link('R', 'B');
      await settle();

      final aId = await a.id;
      final bId = await b.id;
      await a.chat.sendDm(bId, 'a secret only for bob');
      await settle(40);

      final bConvo = await b.messages.ensureDm(aId);
      final bRows = await b.messagesIn(bConvo.id);
      expect(bRows.single.body, 'a secret only for bob');

      // R relayed the packet (it's not the recipient, so MeshRouter never
      // even puts it on R's `delivered` stream — R's ChatService never
      // attempts decryption). Its own message store has no trace of the
      // plaintext anywhere.
      final rAll = await r.db.select(r.db.messages).get();
      expect(rAll.any((m) => m.body == 'a secret only for bob'), isFalse);
    });
  });

  group('ChatService: malformed inbound DM', () {
    test(
        'a message packet from a known, announce-verified sender with the '
        'encrypted flag set but a truncated (too-short) payload is quietly '
        'dropped: no persist, no receipt, no exception escapes', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');

      // Tap B's own outbound fan-out, to prove B never sends a DELIVERED
      // receipt for this malformed packet.
      final tap = net.node('TAP');
      final tapFrames = <InboundFrame>[];
      tap.inbound.listen(tapFrames.add);
      net.link('A', 'B');
      net.link('B', 'TAP');
      await settle(); // mutual ANNOUNCE: A is a verified contact of B

      final aId = await a.id;
      final bId = await b.id;

      // A — a real, announce-verified contact of B — sends a `message`
      // packet with the encrypted flag set but a payload far shorter than
      // `CryptoBox.minBoxLength`, as if truncated in transit. This must
      // reach `CryptoBox.decrypt`, which throws `ArgumentError` rather than
      // `SecretBoxAuthenticationError` for a too-short box.
      await a.router.sendPacket(
        type: PacketType.message,
        recipient: bId,
        payload: Uint8List(10),
        flags: PacketFlags.encrypted,
      );
      await settle(20);

      // B persisted nothing for this malformed DM.
      final bConvo = await b.messages.ensureDm(aId);
      final bRows = await b.messagesIn(bConvo.id);
      expect(bRows, isEmpty);

      // B sent no DELIVERED receipt back (and the settle()/await above
      // completing at all proves no exception escaped ChatService).
      final reassembler = Reassembler();
      const codec = PacketCodec();
      final sawReceipt = tapFrames.any((f) {
        final full = reassembler.accept(f.from, f.bytes);
        if (full == null) return false;
        return codec.decode(full).type == PacketType.delivered;
      });
      expect(sawReceipt, isFalse);
    });
  });

  group('ChatService: Nearby broadcast', () {
    test('sendNearby reaches peers, is stored in the Nearby conversation, '
        'and is signed but NOT encrypted', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');

      final tap = net.node('TAP');
      final tapFrames = <InboundFrame>[];
      tap.inbound.listen(tapFrames.add);
      net.link('A', 'B');
      net.link('A', 'TAP');
      await settle();

      await a.chat.sendNearby('hello all');
      await settle(20);

      final bNearby = await b.messages.ensureNearby();
      final bRows = await b.messagesIn(bNearby.id);
      expect(bRows, hasLength(1));
      expect(bRows.single.body, 'hello all');

      final aNearby = await a.messages.ensureNearby();
      final aRows = await a.messagesIn(aNearby.id);
      expect(aRows.single.status, 'sent'); // no receipt loop for broadcasts

      // The broadcast payload is plaintext on the wire (signed, not
      // encrypted) — contrast with the DM round-trip test above.
      final reassembler = Reassembler();
      const codec = PacketCodec();
      final sawPlaintextBroadcast = tapFrames.any((f) {
        final full = reassembler.accept('A', f.bytes);
        if (full == null) return false;
        final decoded = codec.decode(full);
        return decoded.type == PacketType.broadcast &&
            utf8.decode(decoded.payload) == 'hello all';
      });
      expect(sawPlaintextBroadcast, isTrue);
    });
  });

  group('ChatService: replay defense', () {
    test('the same message packet delivered across two sessions (e.g. an '
        'app restart, fresh in-memory dedup cache) is persisted only once',
        () async {
      final net = InMemoryNetwork();
      final alice = await Identity.generate(displayName: 'Alice');
      final bob = await Identity.generate(displayName: 'Bob');
      final aliceId = await alice.deviceId;
      final bobId = await bob.deviceId;
      final aliceEd = await alice.ed25519PublicBytes;
      final aliceX25519 = await alice.x25519PublicBytes;
      final bobX25519 = await bob.x25519PublicBytes;

      const ts = 1750000000;
      final mid = randomBytes(8);
      final aad = CryptoBox.aad(
        messageId: mid,
        senderId: aliceId,
        recipientId: bobId,
        timestamp: ts,
      );
      final sealed = await CryptoBox().encryptFor(
        recipientX25519PublicKey: bobX25519,
        plaintext: Uint8List.fromList(utf8.encode('hi bob')),
        aad: aad,
      );
      final packet = await PacketBuilder(alice).build(
        type: PacketType.message,
        recipient: bobId,
        payload: sealed,
        flags: PacketFlags.encrypted | PacketFlags.storedForward,
        messageId: mid,
        timestamp: ts,
      );
      final frames = LinkFramer().frame(const PacketCodec().encode(packet), 512);

      // Bob's message store is durable across sessions; a MeshRouter's
      // in-memory DedupCache is not — that gap is exactly what
      // MessageRepository.appendIncoming's DB-level dedup closes.
      final bobDb = AppDatabase(NativeDatabase.memory());
      final bobMessages = MessageRepository(bobDb);
      net.node('RAW'); // create the raw sender node up front

      Future<void> deliverToFreshBobSession(String transportName) async {
        final contacts = InMemoryContactStore()
          ..upsertFromAnnounce(
            aliceId,
            AnnouncePayload(
              ed25519PublicKey: aliceEd,
              x25519PublicKey: aliceX25519,
              displayName: 'Alice',
            ),
          );
        final router = MeshRouter(
          identity: bob,
          transport: net.node(transportName),
          contacts: contacts,
        );
        await router.start();
        final fileTransfer = FileTransferService(
          identity: bob,
          router: router,
          contacts: contacts,
        );
        await fileTransfer.start();
        final chat = ChatService(
          identity: bob,
          router: router,
          contacts: contacts,
          messages: bobMessages,
          fileTransfer: fileTransfer,
          fileRepository: FileRepository(bobDb),
          fileStorage: FileStorage(
            Directory.systemTemp.createTempSync('chat_service_test_bob_'),
          ),
        );
        await chat.start();
        net.link('RAW', transportName);
        await settle();
        for (final f in frames) {
          await net.node('RAW').send(transportName, f);
        }
        await settle(20);
      }

      await deliverToFreshBobSession('B1'); // session 1
      await deliverToFreshBobSession('B2'); // session 2: fresh dedup cache

      final convo = await bobMessages.ensureDm(aliceId);
      final rows = await (bobDb.select(bobDb.messages)
            ..where((t) => t.conversationId.equals(convo.id)))
          .get();
      expect(rows, hasLength(1)); // durable dedup: still just one row
      expect(rows.single.body, 'hi bob');
    });
  });

  group('ChatService: unknown recipient key', () {
    test('sendDm to a contact whose X25519 key is unknown is marked '
        "'failed' and nothing is sent", () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final stranger = await Identity.generate(displayName: 'Stranger');
      final strangerId = await stranger.deviceId;

      // A has never linked with/announced anyone, so no contact's X25519
      // key is known.
      final tap = net.node('TAP');
      final tapFrames = <InboundFrame>[];
      tap.inbound.listen(tapFrames.add);
      net.link('A', 'TAP');
      await settle();

      await a.chat.sendDm(strangerId, 'hi');
      await settle();

      final convo = await a.messages.ensureDm(strangerId);
      final rows = await a.messagesIn(convo.id);
      expect(rows, hasLength(1));
      expect(rows.single.status, 'failed');

      // Nothing addressed to the stranger ever hit the wire.
      final sawMessagePacket = tapFrames.any((f) {
        final full = Reassembler().accept('A', f.bytes);
        if (full == null) return false;
        return const PacketCodec().decode(full).type == PacketType.message;
      });
      expect(sawMessagePacket, isFalse);
    });
  });

  group('ChatService: DELIVERED receipt authentication (anti-spoof)', () {
    test(
        'a DELIVERED receipt from a contact who is NOT the DM recipient is '
        'rejected, even though that contact is a genuine, signature-'
        'verified TOFU contact of the sender', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final c = await ChatNode.create(net, 'C'); // real, networked contact
      net.link('A', 'C');
      await settle();

      final aId = await a.id;
      final cId = await c.id;

      // Bob is A's actual DM recipient, but is never networked — this
      // isolates the forged receipt from C below from any real DELIVERED
      // ack Bob might otherwise send, so we can tell the two apart.
      final bob = await Identity.generate(displayName: 'Bob');
      final bobId = await bob.deviceId;
      a.contacts.upsertFromAnnounce(
        bobId,
        AnnouncePayload(
          ed25519PublicKey: await bob.ed25519PublicBytes,
          x25519PublicKey: await bob.x25519PublicBytes,
          displayName: 'Bob',
        ),
      );

      await a.chat.sendDm(bobId, 'hi bob');
      await settle(20);

      final convo = await a.messages.ensureDm(bobId);
      final sentRow = (await a.messagesIn(convo.id)).single;
      expect(sentRow.status, 'sent'); // no real recipient to ack it

      // C — a real, announce-verified contact of A, but NOT the recipient
      // of this DM — forges a DELIVERED receipt carrying the DM's real
      // messageId. MeshRouter accepts it (C's signature is genuinely
      // valid), so the forgery must be caught by ChatService itself.
      await c.router.sendPacket(
        type: PacketType.delivered,
        recipient: aId,
        payload: _hexToBytes(sentRow.id),
      );
      await settle(20);

      final afterRows = await a.messagesIn(convo.id);
      expect(afterRows.single.status, 'sent'); // NOT flipped to delivered
      expect(afterRows.single.id, sentRow.id);

      // Sanity: C really is a TOFU-known contact of A (not e.g. silently
      // dropped for being unknown) — proves the rejection is the new
      // sender-authentication guard, not just "unknown sender ignored".
      expect(a.router.contactsView.ed25519For(cId), isNotNull);
    });

    test(
        'a forged DELIVERED receipt cannot flip an incoming (received) '
        'message to delivered', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');
      final c = await ChatNode.create(net, 'C');
      net.link('A', 'B');
      net.link('A', 'C');
      await settle();

      final aId = await a.id;

      // B sends A a real DM: A persists it as an INCOMING 'received' row.
      await b.chat.sendDm(aId, 'hey A');
      await settle(20);

      final convo = await a.messages.ensureDm(await b.id);
      final receivedRow = (await a.messagesIn(convo.id)).single;
      expect(receivedRow.status, 'received');

      // C forges a DELIVERED receipt for that same messageId. Even though
      // the id exists and belongs to a conversation A has with a known
      // contact, the row isn't one of A's OUTGOING messages, so it must
      // not be touched.
      await c.router.sendPacket(
        type: PacketType.delivered,
        recipient: aId,
        payload: _hexToBytes(receivedRow.id),
      );
      await settle(20);

      final afterRows = await a.messagesIn(convo.id);
      expect(afterRows.single.status, 'received'); // unchanged
    });
  });

  group('ChatService: sendFileDm', () {
    test(
        "creates a kind:'file' outgoing message whose id and fileId are the "
        "transfer's hex file id, and the bytes actually transfer A -> B "
        "(B's FileTransferService reaches complete)", () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = Uint8List.fromList(List.generate(500, (i) => i % 256));

      await a.chat.sendFileDm(
        to: bId,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        bytes: bytes,
      );
      await settle(30);

      final convo = await a.messages.ensureDm(bId);
      final rows = await a.messagesIn(convo.id);
      expect(rows, hasLength(1));
      expect(rows.single.kind, 'file');
      expect(rows.single.fileId, isNotNull);
      expect(rows.single.fileId, isNotEmpty);
      // Message id and fileId are the same stable hex value.
      expect(rows.single.id, rows.single.fileId);
      expect(rows.single.body, 'photo.jpg');
      // Status moved off the default 'sending' to 'sent' once the offer was
      // dispatched (mirrors sendDm) — otherwise the Chats-tab tick would show
      // a perpetual clock.
      expect(rows.single.status, 'sent');

      // The transfer itself actually completed on B's side.
      final fileIdBytes = _hexToBytes(rows.single.fileId!);
      final bProgress = await _waitForFileComplete(b.fileTransfer, fileIdBytes);
      expect(bProgress.state, TransferState.complete);
      expect(bProgress.direction, TransferDirection.incoming);

      // A's own outgoing copy was persisted to disk (foundational fix so a
      // sender can replay/preview their own sent media) -- the `files` row's
      // localPath is set and the bytes on disk match what was sent.
      final aFileRow = await a.fileRepository.byId(rows.single.fileId!);
      expect(aFileRow, isNotNull);
      expect(aFileRow!.localPath, isNotNull);
      final onDisk = await File(a.fileStorage.resolve(aFileRow.localPath!))
          .readAsBytes();
      expect(onDisk, equals(bytes));
    });

    test('persists a (trimmed) caption on the outgoing file message when one '
        'is provided; an empty/whitespace caption normalizes to null (F8)',
        () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');
      net.link('A', 'B');
      await settle();

      final bId = await b.id;

      await a.chat.sendFileDm(
        to: bId,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        bytes: Uint8List.fromList(List.generate(100, (i) => i % 256)),
        caption: '  hello world  ',
      );
      await settle(30);

      final convo = await a.messages.ensureDm(bId);
      var rows = await a.messagesIn(convo.id);
      expect(rows, hasLength(1));
      expect(rows.single.caption, 'hello world'); // stored trimmed

      // A blank caption is not stored.
      await a.chat.sendFileDm(
        to: bId,
        name: 'photo2.jpg',
        mime: 'image/jpeg',
        bytes: Uint8List.fromList(const [1, 2, 3]),
        caption: '   ',
      );
      await settle(30);
      rows = await a.messagesIn(convo.id);
      final blank = rows.firstWhere((m) => m.body == 'photo2.jpg');
      expect(blank.caption, isNull);
    });

    test('sendFileDm to a contact whose X25519 key is unknown still creates '
        'the message row, with the transfer marked failed', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final stranger = await Identity.generate(displayName: 'Stranger');
      final strangerId = await stranger.deviceId;
      net.node('TAP');
      net.link('A', 'TAP');
      await settle();

      await a.chat.sendFileDm(
        to: strangerId,
        name: 'secret.txt',
        mime: 'text/plain',
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      await settle();

      final convo = await a.messages.ensureDm(strangerId);
      final rows = await a.messagesIn(convo.id);
      expect(rows, hasLength(1));
      expect(rows.single.kind, 'file');

      final fileIdBytes = _hexToBytes(rows.single.fileId!);
      final progress = a.fileTransfer.progressOf(fileIdBytes);
      expect(progress, isNotNull);
      expect(progress!.state, TransferState.failed);
      // The message row reflects the failure (not stuck at 'sending'),
      // mirroring sendDm's unknown-key path.
      expect(rows.single.status, 'failed');
    });

    test(
        'a sendFileDm whose local outgoing-copy persistence throws (e.g. a '
        "disk error writing the sender's own replay copy) still marks the "
        "message 'sent' -- the row is NOT stranded at 'sending' (Finding 3)",
        () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(
        net,
        'A',
        fileStorageOverride: _ThrowingFileStorage(),
      );
      final b = await ChatNode.create(net, 'B');
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bytes = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);

      await a.chat.sendFileDm(
        to: bId,
        name: 'voice.m4a',
        mime: 'audio/mp4',
        bytes: bytes,
      );
      await settle(30);

      final convo = await a.messages.ensureDm(bId);
      final rows = await a.messagesIn(convo.id);
      expect(rows, hasLength(1));
      // The transfer itself isn't affected by the local-copy failure, so
      // this reaches 'sent' exactly as the happy-path test above does --
      // the point is it's NOT left at 'sending'.
      expect(rows.single.status, 'sent');
    });

    test(
      'sendFileDm persists durationMs on the files row when provided '
      '(voice notes carry their recorded duration)',
      () async {
        final net = InMemoryNetwork();
        final a = await ChatNode.create(net, 'A');
        final b = await ChatNode.create(net, 'B');
        net.link('A', 'B');
        await settle();

        final bId = await b.id;

        await a.chat.sendFileDm(
          to: bId,
          name: 'voice-1.m4a',
          mime: 'audio/mp4',
          bytes: Uint8List.fromList(List.filled(32, 1)),
          durationMs: 4700,
        );
        await settle(30);

        final convo = await a.messages.ensureDm(bId);
        final rows = await a.messagesIn(convo.id);
        expect(rows, hasLength(1));
        final aFileRow = await a.fileRepository.byId(rows.single.fileId!);
        expect(aFileRow, isNotNull);
        expect(aFileRow!.durationMs, 4700);
      },
    );

    test(
      'sendFileDm(viewOnce: true) leaves NO localPath on the sender row '
      '(no outgoing copy persisted) while still marking the message sent '
      'and the transfer reaching the recipient',
      () async {
        final net = InMemoryNetwork();
        final a = await ChatNode.create(net, 'A');
        final b = await ChatNode.create(net, 'B');
        net.link('A', 'B');
        await settle();

        final bId = await b.id;
        final bytes = Uint8List.fromList(List.generate(500, (i) => i % 256));

        await a.chat.sendFileDm(
          to: bId,
          name: 'photo.jpg',
          mime: 'image/jpeg',
          bytes: bytes,
          viewOnce: true,
        );
        await settle(30);

        final convo = await a.messages.ensureDm(bId);
        final rows = await a.messagesIn(convo.id);
        expect(rows, hasLength(1));
        expect(rows.single.kind, 'file');
        expect(rows.single.status, 'sent');

        // Sender keeps NO plaintext copy: the row exists (from the transfer
        // events -> upsert path) and is marked viewOnce, but has no
        // localPath -- `saveOutgoingCopy`/`fileStorage.saveBytes` must not
        // have run.
        final aFileRow = await a.fileRepository.byId(rows.single.fileId!);
        expect(aFileRow, isNotNull);
        expect(aFileRow!.viewOnce, isTrue);
        expect(aFileRow.localPath, isNull);

        // The transfer itself still actually reached B.
        final fileIdBytes = _hexToBytes(rows.single.fileId!);
        final bProgress =
            await _waitForFileComplete(b.fileTransfer, fileIdBytes);
        expect(bProgress.state, TransferState.complete);
        expect(bProgress.direction, TransferDirection.incoming);
      },
    );

    test(
      'sendFileDm(viewOnce: true) for a voice note persists durationMs '
      'on the sender row with no local copy',
      () async {
        final net = InMemoryNetwork();
        final a = await ChatNode.create(net, 'A');
        final b = await ChatNode.create(net, 'B');
        net.link('A', 'B');
        await settle();

        final bId = await b.id;

        await a.chat.sendFileDm(
          to: bId,
          name: 'voice-1.m4a',
          mime: 'audio/mp4',
          bytes: Uint8List.fromList(List.filled(32, 1)),
          durationMs: 4700,
          viewOnce: true,
        );
        await settle(30);

        final convo = await a.messages.ensureDm(bId);
        final rows = await a.messagesIn(convo.id);
        expect(rows, hasLength(1));

        final aFileRow = await a.fileRepository.byId(rows.single.fileId!);
        expect(aFileRow, isNotNull);
        expect(aFileRow!.durationMs, 4700);
        expect(aFileRow.viewOnce, isTrue);
        expect(aFileRow.localPath, isNull);
      },
    );
  });

  group('ChatService: activity status (typing/recording)', () {
    test(
        'sendActivityStatus reaches only the direct peer and surfaces on '
        'peerActivity', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');
      final c = await ChatNode.create(net, 'C'); // not linked to A directly

      net.link('A', 'B');
      net.link('B', 'C');
      await settle();

      final aId = await a.id;
      final bEvents = <PeerActivityEvent>[];
      b.chat.peerActivity.listen(bEvents.add);
      final cEvents = <PeerActivityEvent>[];
      c.chat.peerActivity.listen(cEvents.add);

      await a.chat.sendActivityStatus(await b.id, PeerActivity.typing);
      await settle(20);

      expect(bEvents, hasLength(1));
      expect(bEvents.single.peer, aId);
      expect(bEvents.single.activity, PeerActivity.typing);
      // Ephemeral + single-hop only: C (not a direct peer of A) never sees it.
      expect(cEvents, isEmpty);
    });

    test(
        'debounce: same-kind repeats within 2s are suppressed; kind '
        'changes and stopped always send', () async {
      final net = InMemoryNetwork();
      var now = 1000;
      final a = await ChatNode.create(net, 'A', chatClock: () => now);
      final b = await ChatNode.create(net, 'B');
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      final bEvents = <PeerActivityEvent>[];
      b.chat.peerActivity.listen(bEvents.add);

      now = 1000;
      await a.chat.sendActivityStatus(bId, PeerActivity.typing); // t0: sends
      await settle(10);
      expect(bEvents, hasLength(1));

      now = 1001;
      await a.chat.sendActivityStatus(
          bId, PeerActivity.typing); // t0+1s: suppressed (same kind, <2s)
      await settle(10);
      expect(bEvents, hasLength(1));

      now = 1001; // t0+1.5s (approximated: still <2s window boundary)
      await a.chat.sendActivityStatus(
          bId, PeerActivity.recording); // kind change: always sends
      await settle(10);
      expect(bEvents, hasLength(2));

      now = 1001; // t0+1.6s
      await a.chat.sendActivityStatus(
          bId, PeerActivity.stopped); // stopped: always sends
      await settle(10);
      expect(bEvents, hasLength(3));

      expect(bEvents.map((e) => e.activity).toList(), [
        PeerActivity.typing,
        PeerActivity.recording,
        PeerActivity.stopped,
      ]);
    });

    test('shareActivity=false sends nothing', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A', shareActivity: () => false);
      final b = await ChatNode.create(net, 'B');
      net.link('A', 'B');
      await settle();

      final bEvents = <PeerActivityEvent>[];
      b.chat.peerActivity.listen(bEvents.add);

      await a.chat.sendActivityStatus(await b.id, PeerActivity.typing);
      await settle(20);

      expect(bEvents, isEmpty);
    });

    test('malformed inbound status is ignored: wrong payload length, '
        'kind > 2, nonzero flags, wrong recipient', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');
      final c = await ChatNode.create(net, 'C');
      net.link('A', 'B');
      net.link('A', 'C');
      await settle();

      final bId = await b.id;
      final cId = await c.id;
      final bEvents = <PeerActivityEvent>[];
      b.chat.peerActivity.listen(bEvents.add);

      // Wrong payload length (2 bytes instead of 1).
      await a.router.sendPacket(
        type: PacketType.status,
        recipient: bId,
        payload: Uint8List.fromList([1, 2]),
      );
      // Kind > 2 (out of PeerActivity range).
      await a.router.sendPacket(
        type: PacketType.status,
        recipient: bId,
        payload: Uint8List.fromList([3]),
      );
      // Nonzero flags.
      await a.router.sendPacket(
        type: PacketType.status,
        recipient: bId,
        payload: Uint8List.fromList([1]),
        flags: PacketFlags.encrypted,
      );
      // Wrong recipient (addressed to C, not B).
      await a.router.sendPacket(
        type: PacketType.status,
        recipient: cId,
        payload: Uint8List.fromList([1]),
      );
      await settle(20);

      expect(bEvents, isEmpty);
    });
  });

  group('ChatService: resendMessage (F7b)', () {
    test('resend a failed text message updates status in place and '
        're-delivers', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');
      net.link('A', 'B');
      await settle();

      final bId = await b.id;

      // Send a DM that fails (unknown key → immediate 'failed').
      final stranger = await Identity.generate(displayName: 'Stranger');
      final strangerId = await stranger.deviceId;
      await a.chat.sendDm(strangerId, 'will fail');
      await settle();

      final strangerConvo = await a.messages.ensureDm(strangerId);
      final failedRows = await a.messagesIn(strangerConvo.id);
      expect(failedRows, hasLength(1));
      expect(failedRows.single.status, 'failed');
      expect(failedRows.single.body, 'will fail');

      // Now announce B so A learns B's key. Then manually mark the message
      // as failed-to-B (simulating the scenario where A already has the key
      // but the initial send failed for another reason).
      final aConvo = await a.messages.ensureDm(bId);
      await a.messages.appendOutgoing(
        conversationId: aConvo.id,
        senderId: (await a.id).hex,
        kind: 'text',
        body: 'retry me',
        id: 'retry-msg-001',
      );
      await a.messages.markStatus('retry-msg-001', 'failed');
      final beforeRows = await a.messagesIn(aConvo.id);
      expect(beforeRows.single.status, 'failed');

      // Now resend — A knows B's key via the link+announce.
      await a.chat.resendMessage('retry-msg-001');
      await settle(20);

      // Status should have been updated in place (same row, same id).
      final afterRows = await a.messagesIn(aConvo.id);
      expect(afterRows, hasLength(1));
      expect(afterRows.single.id, 'retry-msg-001'); // same row
      expect(afterRows.single.status, 'sent');

      // B should have received it.
      final bConvo = await b.messages.ensureDm(await a.id);
      final bRows = await b.messagesIn(bConvo.id);
      expect(bRows, hasLength(1));
      expect(bRows.single.body, 'retry me');
    });

    test('resendMessage is a no-op for non-failed messages', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      final b = await ChatNode.create(net, 'B');
      net.link('A', 'B');
      await settle();

      final bId = await b.id;
      await a.chat.sendDm(bId, 'normal message');
      await settle(20);

      final convo = await a.messages.ensureDm(bId);
      final rows = await a.messagesIn(convo.id);
      final originalStatus = rows.single.status;
      expect(originalStatus, isNot('failed'));

      // Resend should be a no-op (status is not 'failed').
      await a.chat.resendMessage(rows.single.id);
      await settle(10);

      final afterRows = await a.messagesIn(convo.id);
      expect(afterRows, hasLength(1));
      // Status should not have changed (still sent or delivered).
      expect(afterRows.single.status, originalStatus);
    });

    test('resendMessage is a no-op for nonexistent message', () async {
      final net = InMemoryNetwork();
      final a = await ChatNode.create(net, 'A');
      // Should not throw.
      await a.chat.resendMessage('does-not-exist');
    });
  });
}

/// Waits for [fileId]'s transfer on [svc] to reach [TransferState.complete].
Future<TransferProgress> _waitForFileComplete(
  FileTransferService svc,
  Uint8List fileId,
) {
  final existing = svc.progressOf(fileId);
  if (existing != null && existing.state == TransferState.complete) {
    return Future.value(existing);
  }
  return svc.events
      .firstWhere((p) =>
          FileRepository.hexOf(p.fileId) == FileRepository.hexOf(fileId) &&
          p.state == TransferState.complete)
      // Generous hang-detector, NOT a pace knob: a correct transfer resolves
      // the instant it completes, so this never actually waits this long. Keep
      // it well above the slowest CI machine's real transfer time so it can't
      // flake on speed (see the F7a post-mortem). Don't tighten.
      .timeout(const Duration(seconds: 15));
}
