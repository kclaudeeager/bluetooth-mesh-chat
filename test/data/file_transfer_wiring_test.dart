import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/core/identity/identity.dart';
import 'package:bluetooth_chat/core/mesh/contact_store.dart';
import 'package:bluetooth_chat/core/mesh/mesh_router.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/file_repository.dart';
import 'package:bluetooth_chat/data/file_storage.dart';
import 'package:bluetooth_chat/data/message_repository.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/in_memory_network.dart';
import '../support/test_nodes.dart' show settle;

/// One node wired EXACTLY the way `chatSystemProvider`
/// (`lib/app/providers.dart`) wires `FileTransferService`: a `FileRepository`
/// persisting every `events` update, and `onFileReceived` saving bytes via
/// `FileStorage` then recording `localPath` -- but over `InMemoryNetwork`/an
/// in-memory drift database instead of Riverpod, so this test guards the
/// composition-root wiring logic itself without depending on Riverpod.
class WiredFileNode {
  final Identity identity;
  final MeshRouter router;
  final AppDatabase db;
  final FileRepository fileRepository;
  final FileStorage fileStorage;
  final MessageRepository messageRepository;
  final FileTransferService fileTransfer;

  WiredFileNode._({
    required this.identity,
    required this.router,
    required this.db,
    required this.fileRepository,
    required this.fileStorage,
    required this.messageRepository,
    required this.fileTransfer,
  });

  static Future<WiredFileNode> create(
    InMemoryNetwork net,
    String name, {
    required Directory storageDir,
  }) async {
    final identity = await Identity.generate(displayName: name);
    final contacts = InMemoryContactStore();
    final router = MeshRouter(
      identity: identity,
      transport: net.node(name),
      contacts: contacts,
    );
    await router.start();

    final db = AppDatabase(NativeDatabase.memory());
    final fileRepository = FileRepository(db);
    final fileStorage = FileStorage(storageDir);
    final messageRepository = MessageRepository(db);

    final fileTransfer = FileTransferService(
      identity: identity,
      router: router,
      contacts: contacts,
      onFileReceived: (rf) {
        // Mirrors lib/app/providers.dart's chatSystemProvider onFileReceived
        // wiring (T5): save bytes, record localPath, then append the
        // incoming kind:'file' chat message so it shows up in the DM.
        unawaited(() async {
          final path = await fileStorage.save(rf);
          final hexId = FileRepository.hexOf(rf.fileId);
          await fileRepository.setLocalPath(hexId, path);
          final convo = await messageRepository.ensureDm(rf.from);
          await messageRepository.appendIncoming(
            messageId: hexId,
            conversationId: convo.id,
            senderId: rf.from.hex,
            kind: 'file',
            body: rf.name,
            fileId: hexId,
            createdAt: DateTime.now().millisecondsSinceEpoch,
          );
        }());
      },
    );
    fileTransfer.events.listen((p) => unawaited(fileRepository.upsert(p)));
    await fileTransfer.start();

    return WiredFileNode._(
      identity: identity,
      router: router,
      db: db,
      fileRepository: fileRepository,
      fileStorage: fileStorage,
      messageRepository: messageRepository,
      fileTransfer: fileTransfer,
    );
  }

  Future<DeviceId> get id => identity.deviceId;
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _isTerminal(TransferState s) =>
    s == TransferState.complete ||
    s == TransferState.failed ||
    s == TransferState.cancelled;

Future<TransferProgress> waitForTerminal(
    FileTransferService svc, Uint8List fileId) {
  final existing = svc.progressOf(fileId);
  if (existing != null && _isTerminal(existing.state)) {
    return Future.value(existing);
  }
  return svc.events
      .firstWhere((p) => _sameBytes(p.fileId, fileId) && _isTerminal(p.state))
      // Generous hang-detector, NOT a pace knob: a correct transfer resolves
      // the instant it hits terminal, so this never actually waits this long.
      // Keep it well above the slowest CI machine's real transfer time so it
      // can't flake on speed (see the F7a post-mortem). Don't tighten.
      .timeout(const Duration(seconds: 15));
}

void main() {
  late Directory storageDirA;
  late Directory storageDirB;

  setUpAll(() {
    // This test opens two independent in-memory AppDatabases (one per
    // simulated node) — expected and safe here, so silence drift's "opened
    // twice" heuristic warning (same rationale as
    // test/app/providers_test.dart).
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() {
    storageDirA = Directory.systemTemp.createTempSync('file_wiring_a');
    storageDirB = Directory.systemTemp.createTempSync('file_wiring_b');
  });

  tearDown(() {
    for (final dir in [storageDirA, storageDirB]) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test(
      'A sends a file to B: B writes it to disk + persists a complete files '
      'row with localPath, A also reaches complete, and the bytes on disk '
      'match byte-for-byte', () async {
    final net = InMemoryNetwork();
    final a = await WiredFileNode.create(net, 'A', storageDir: storageDirA);
    final b = await WiredFileNode.create(net, 'B', storageDir: storageDirB);
    addTearDown(() async {
      await a.db.close();
      await b.db.close();
    });

    net.link('A', 'B');
    await settle();

    final bId = await b.id;
    final bytes =
        Uint8List.fromList(List.generate(5000, (i) => (i * 7) % 256));

    final handle = await a.fileTransfer.sendFile(
      to: bId,
      name: 'report.pdf',
      mime: 'application/pdf',
      bytes: bytes,
    );

    final bDone = await waitForTerminal(b.fileTransfer, handle.fileId);
    final aDone = await waitForTerminal(a.fileTransfer, handle.fileId);
    expect(bDone.state, TransferState.complete);
    expect(aDone.state, TransferState.complete);

    // Let the async onFileReceived (disk write + setLocalPath) settle.
    await settle();

    final hexId = FileRepository.hexOf(handle.fileId);

    // B: persisted row is complete with a non-null localPath and full
    // bytesTransferred, and the file on disk matches byte-for-byte.
    final bRow = await b.fileRepository.byId(hexId);
    expect(bRow, isNotNull);
    expect(bRow!.state, 'complete');
    expect(bRow.direction, 'incoming');
    expect(bRow.localPath, isNotNull);
    expect(bRow.bytesTransferred, bytes.length);

    final onDisk = await File(b.fileStorage.resolve(bRow.localPath!))
        .readAsBytes();
    expect(onDisk, equals(bytes));

    // A: persisted row also reached complete.
    final aRow = await a.fileRepository.byId(hexId);
    expect(aRow, isNotNull);
    expect(aRow!.state, 'complete');
    expect(aRow.direction, 'outgoing');

    // T5: B's onFileReceived wiring also created an incoming kind:'file'
    // chat message, in the DM with A (rf.from), carrying the same file id.
    final aId = await a.id;
    final bConvo = await b.messageRepository.ensureDm(aId);
    final bMessages =
        await (b.db.select(b.db.messages)
              ..where((t) => t.conversationId.equals(bConvo.id)))
            .get();
    expect(bMessages, hasLength(1));
    expect(bMessages.single.kind, 'file');
    expect(bMessages.single.fileId, hexId);
    expect(bMessages.single.senderId, aId.hex);
    expect(bMessages.single.body, 'report.pdf');
  });
}
