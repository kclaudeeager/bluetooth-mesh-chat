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

  group('watchAll', () {
    test('emits every row', () async {
      final repo = FileRepository(db);
      await repo.upsert(progressOf(id: fileId(5)));
      await repo.upsert(progressOf(id: fileId(6)));

      final rows = await repo.watchAll().first;
      expect(rows.length, 2);
    });
  });
}
