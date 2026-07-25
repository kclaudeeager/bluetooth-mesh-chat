import 'dart:typed_data';

import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/file_repository.dart';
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

  Uint8List fileId(int seed) =>
      Uint8List.fromList(List.generate(16, (i) => (i + seed) % 256));

  TransferProgress progressOf({
    required Uint8List id,
    TransferDirection direction = TransferDirection.incoming,
    TransferState state = TransferState.transferring,
    String name = 'photo.jpg',
    String mime = 'image/jpeg',
    int totalBytes = 1000,
    int bytesTransferred = 400,
  }) {
    return TransferProgress(
      fileId: id,
      direction: direction,
      state: state,
      name: name,
      mime: mime,
      totalBytes: totalBytes,
      bytesTransferred: bytesTransferred,
    );
  }

  group('upsert', () {
    test('creates a row from a progress snapshot', () async {
      final repo = FileRepository(db);
      final id = fileId(1);
      await repo.upsert(progressOf(id: id));

      final row = await repo.byId(FileRepository.hexOf(id));
      expect(row, isNotNull);
      expect(row!.name, 'photo.jpg');
      expect(row.mime, 'image/jpeg');
      expect(row.size, 1000);
      expect(row.direction, 'incoming');
      expect(row.state, 'transferring');
      expect(row.bytesTransferred, 400);
      expect(row.localPath, isNull);
    });

    test('a second upsert updates state/bytes but preserves an '
        'already-set localPath', () async {
      final repo = FileRepository(db);
      final id = fileId(2);
      final hex = FileRepository.hexOf(id);

      await repo.upsert(progressOf(
        id: id,
        state: TransferState.complete,
        bytesTransferred: 1000,
      ));
      await repo.setLocalPath(hex, '/tmp/received/foo.jpg');

      // A late duplicate progress event arrives after localPath was set.
      await repo.upsert(progressOf(
        id: id,
        state: TransferState.complete,
        bytesTransferred: 1000,
      ));

      final row = await repo.byId(hex);
      expect(row, isNotNull);
      expect(row!.localPath, '/tmp/received/foo.jpg');
      expect(row.state, 'complete');
      expect(row.bytesTransferred, 1000);
    });
  });

  group('setLocalPath', () {
    test('persists the path on an existing row', () async {
      final repo = FileRepository(db);
      final id = fileId(3);
      final hex = FileRepository.hexOf(id);
      await repo.upsert(progressOf(id: id));

      await repo.setLocalPath(hex, '/tmp/received/bar.jpg');

      final row = await repo.byId(hex);
      expect(row!.localPath, '/tmp/received/bar.jpg');
    });
  });

  group('watchById', () {
    test('emits on change', () async {
      final repo = FileRepository(db);
      final id = fileId(4);
      final hex = FileRepository.hexOf(id);

      final emissions = <FileRow?>[];
      final sub = repo.watchById(hex).listen(emissions.add);

      await repo.upsert(progressOf(id: id, bytesTransferred: 100));
      await Future.delayed(Duration.zero);
      await repo.upsert(progressOf(id: id, bytesTransferred: 500));
      await Future.delayed(Duration.zero);

      expect(emissions.length, greaterThanOrEqualTo(3)); // null, 100, 500
      expect(emissions.first, isNull);
      expect(emissions.last!.bytesTransferred, 500);

      await sub.cancel();
    });
  });

  group('saveOutgoingCopy', () {
    test('creates a new outgoing row with the given localPath when none '
        'exists yet', () async {
      final repo = FileRepository(db);
      await repo.saveOutgoingCopy(
        id: 'voice1',
        name: 'voice-123.m4a',
        mime: 'audio/mp4',
        size: 42,
        localPath: '/tmp/received/voice1_voice-123.m4a',
      );

      final row = await repo.byId('voice1');
      expect(row, isNotNull);
      expect(row!.name, 'voice-123.m4a');
      expect(row.mime, 'audio/mp4');
      expect(row.size, 42);
      expect(row.direction, 'outgoing');
      expect(row.localPath, '/tmp/received/voice1_voice-123.m4a');
    });

    test('a subsequent upsert(progress) for the same id does NOT wipe the '
        'localPath saveOutgoingCopy set', () async {
      final repo = FileRepository(db);
      final id = fileId(10);
      final hex = FileRepository.hexOf(id);

      await repo.saveOutgoingCopy(
        id: hex,
        name: 'voice-1.m4a',
        mime: 'audio/mp4',
        size: 100,
        localPath: '/tmp/received/$hex.m4a',
      );

      // The composition root's events->upsert listener catches up with a
      // progress snapshot for the same transfer, ordered either before or
      // after saveOutgoingCopy in practice -- must never clobber the path.
      await repo.upsert(progressOf(
        id: id,
        direction: TransferDirection.outgoing,
        state: TransferState.transferring,
        name: 'voice-1.m4a',
        mime: 'audio/mp4',
        totalBytes: 100,
        bytesTransferred: 50,
      ));

      final row = await repo.byId(hex);
      expect(row, isNotNull);
      expect(row!.localPath, '/tmp/received/$hex.m4a');
      expect(row.state, 'transferring');
      expect(row.bytesTransferred, 50);
    });

    test('calling saveOutgoingCopy again after the row exists updates ONLY '
        'the localPath, leaving state/bytesTransferred untouched', () async {
      final repo = FileRepository(db);
      final id = fileId(11);
      final hex = FileRepository.hexOf(id);

      await repo.upsert(progressOf(
        id: id,
        direction: TransferDirection.outgoing,
        state: TransferState.complete,
        bytesTransferred: 100,
        totalBytes: 100,
      ));

      await repo.saveOutgoingCopy(
        id: hex,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        size: 100,
        localPath: '/tmp/received/${hex}_first.jpg',
      );
      // A second call (e.g. a retried send) with a different path.
      await repo.saveOutgoingCopy(
        id: hex,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        size: 100,
        localPath: '/tmp/received/${hex}_second.jpg',
      );

      final row = await repo.byId(hex);
      expect(row, isNotNull);
      expect(row!.localPath, '/tmp/received/${hex}_second.jpg');
      // State/bytes from the earlier upsert are untouched by saveOutgoingCopy.
      expect(row.state, 'complete');
      expect(row.bytesTransferred, 100);
    });

    test('clearLocalPaths nulls every localPath but keeps rows', () async {
      final repo = FileRepository(db);
      await repo.saveOutgoingCopy(
          id: 'a1', name: 'a', mime: 'x', size: 1, localPath: '/tmp/a');
      await repo.saveOutgoingCopy(
          id: 'b1', name: 'b', mime: 'x', size: 1, localPath: '/tmp/b');

      await repo.clearLocalPaths();

      expect((await repo.byId('a1'))!.localPath, isNull);
      expect((await repo.byId('b1'))!.localPath, isNull);
      expect((await repo.byId('b1'))!.name, 'b'); // row itself preserved
    });
  });

  group('watchAll', () {
    test('emits every row', () async {
      final repo = FileRepository(db);
      await repo.upsert(progressOf(id: fileId(5)));
      await repo.upsert(progressOf(id: fileId(6)));

      final rows = await repo.watchAll().first;
      expect(rows.length, 2);
    });
  });

  group('durationMs', () {
    test('setDurationMs writes the value; upsert preserves it', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = FileRepository(db);

      final fileId = Uint8List.fromList(List.filled(16, 7));
      final id = FileRepository.hexOf(fileId);

      // Seed a row via a progress snapshot (as the events listener does).
      await repo.upsert(TransferProgress(
        fileId: fileId,
        name: 'voice-1.m4a',
        mime: 'audio/mp4',
        totalBytes: 100,
        bytesTransferred: 100,
        direction: TransferDirection.incoming,
        state: TransferState.complete,
      ));

      await repo.setDurationMs(id, 7300);
      expect((await repo.byId(id))!.durationMs, 7300);

      // A late/duplicate progress event must NOT wipe durationMs (same
      // carry-forward contract as localPath/sha256 — see the class doc).
      await repo.upsert(TransferProgress(
        fileId: fileId,
        name: 'voice-1.m4a',
        mime: 'audio/mp4',
        totalBytes: 100,
        bytesTransferred: 100,
        direction: TransferDirection.incoming,
        state: TransferState.complete,
      ));
      expect((await repo.byId(id))!.durationMs, 7300);
    });

    test('saveOutgoingCopy persists durationMs on insert AND on conflict',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = FileRepository(db);

      // Insert branch: no row exists yet.
      await repo.saveOutgoingCopy(
        id: 'aa',
        name: 'voice-2.m4a',
        mime: 'audio/mp4',
        size: 10,
        localPath: '/tmp/aa.m4a',
        durationMs: 5100,
      );
      expect((await repo.byId('aa'))!.durationMs, 5100);

      // Conflict branch: events-listener upsert created the row first.
      final fileId = Uint8List.fromList(List.filled(16, 9));
      final id = FileRepository.hexOf(fileId);
      await repo.upsert(TransferProgress(
        fileId: fileId,
        name: 'voice-3.m4a',
        mime: 'audio/mp4',
        totalBytes: 10,
        bytesTransferred: 0,
        direction: TransferDirection.outgoing,
        state: TransferState.transferring,
      ));
      await repo.saveOutgoingCopy(
        id: id,
        name: 'voice-3.m4a',
        mime: 'audio/mp4',
        size: 10,
        localPath: '/tmp/v3.m4a',
        durationMs: 6200,
      );
      final row = (await repo.byId(id))!;
      expect(row.durationMs, 6200);
      expect(row.localPath, '/tmp/v3.m4a');
      // The conflict branch must still leave transfer state alone.
      expect(row.state, 'transferring');
    });
  });
}
