import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/data/app_database.dart';
import 'package:bluetooth_chat/data/file_repository.dart';
import 'package:bluetooth_chat/data/file_storage.dart';
import 'package:bluetooth_chat/data/view_once_janitor.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late Directory tempDir;
  late FileRepository repo;
  late FileStorage storage;
  late ViewOnceJanitor janitor;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    tempDir = Directory.systemTemp.createTempSync('view_once_janitor_test');
    repo = FileRepository(db);
    storage = FileStorage(tempDir);
    janitor = ViewOnceJanitor(repo, storage);
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Uint8List fileId(int seed) =>
      Uint8List.fromList(List.generate(16, (i) => (i + seed) % 256));

  TransferProgress progressOf({
    required Uint8List id,
    TransferState state = TransferState.complete,
    String name = 'photo.jpg',
    bool viewOnce = true,
  }) {
    return TransferProgress(
      fileId: id,
      direction: TransferDirection.incoming,
      state: state,
      name: name,
      mime: 'image/jpeg',
      totalBytes: 100,
      bytesTransferred: 100,
      viewOnce: viewOnce,
    );
  }

  group('consume', () {
    test('deletes the file at localPath and clears the row\'s localPath',
        () async {
      final id = fileId(1);
      final hex = FileRepository.hexOf(id);
      await repo.upsert(progressOf(id: id, name: 'a.jpg'));
      final path = await storage.saveBytes(
        id: hex,
        name: 'a.jpg',
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      await repo.setLocalPath(hex, path);
      expect(File(storage.resolve(path)).existsSync(), isTrue);

      await janitor.consume(hex, localPath: path);

      expect(File(storage.resolve(path)).existsSync(), isFalse);
      expect((await repo.byId(hex))!.localPath, isNull);
    });

    test('reads localPath from the row when not given explicitly', () async {
      final id = fileId(2);
      final hex = FileRepository.hexOf(id);
      await repo.upsert(progressOf(id: id, name: 'b.jpg'));
      final path = await storage.saveBytes(
        id: hex,
        name: 'b.jpg',
        bytes: Uint8List.fromList([4, 5]),
      );
      await repo.setLocalPath(hex, path);

      await janitor.consume(hex);

      expect(File(storage.resolve(path)).existsSync(), isFalse);
      expect((await repo.byId(hex))!.localPath, isNull);
    });

    test(
        'consume(localPath: <legacy-absolute>) resolves onto the CURRENT '
        'baseDir before deleting -- proves the recovery guarantee at this '
        'read site', () async {
      final id = fileId(5);
      final hex = FileRepository.hexOf(id);
      await repo.upsert(progressOf(id: id, name: 'legacy.jpg'));
      // Fabricate the file exactly where saveBytes/pathFor would put it
      // under the CURRENT tempDir, then point the row at a LEGACY-ABSOLUTE
      // path from a bogus OLD container -- simulating a stale iOS
      // container-UUID prefix from a previous install (see
      // FileStorage.resolve's doc).
      final currentPath = await storage.saveBytes(
        id: hex,
        name: 'legacy.jpg',
        bytes: Uint8List.fromList([7, 7, 7]),
      );
      final legacyAbsolute =
          '/var/mobile/Containers/Data/Application/OLD-UUID/Documents/'
          '$currentPath';
      expect(File(storage.resolve(currentPath)).existsSync(), isTrue);

      await janitor.consume(hex, localPath: legacyAbsolute);

      expect(File(storage.resolve(currentPath)).existsSync(), isFalse);
      expect((await repo.byId(hex))!.localPath, isNull);
    });

    test('tolerates an already-missing file and still clears localPath',
        () async {
      final id = fileId(3);
      final hex = FileRepository.hexOf(id);
      await repo.upsert(progressOf(id: id, name: 'c.jpg'));
      final missingPath =
          '${tempDir.path}${Platform.pathSeparator}received${Platform.pathSeparator}nope.jpg';
      await repo.setLocalPath(hex, missingPath);
      expect(File(missingPath).existsSync(), isFalse);

      await janitor.consume(hex, localPath: missingPath);

      expect((await repo.byId(hex))!.localPath, isNull);
    });

    test('no-op file deletion when the row has no localPath at all',
        () async {
      final id = fileId(4);
      final hex = FileRepository.hexOf(id);
      await repo.upsert(progressOf(id: id));

      await janitor.consume(hex);

      expect((await repo.byId(hex))!.localPath, isNull);
    });
  });

  group('sweep', () {
    test('consumes rows needing cleanup (viewed, localPath still present)',
        () async {
      final id = fileId(10);
      final hex = FileRepository.hexOf(id);
      await repo.upsert(progressOf(id: id, name: 'viewed.jpg'));
      final path = await storage.saveBytes(
        id: hex,
        name: 'viewed.jpg',
        bytes: Uint8List.fromList([1]),
      );
      await repo.setLocalPath(hex, path);
      await repo.markViewed(hex, 1000);
      expect(File(storage.resolve(path)).existsSync(), isTrue);

      await janitor.sweep();

      expect(File(storage.resolve(path)).existsSync(), isFalse);
      expect((await repo.byId(hex))!.localPath, isNull);
    });

    test('best-effort deletes fabricated orphans (file on disk, row '
        'localPath NULL -- the crash window)', () async {
      final id = fileId(11);
      final hex = FileRepository.hexOf(id);
      // The transfer completed (state == complete, viewOnce == true) but
      // the crash happened before setLocalPath/markViewed ever ran -- the
      // row has no localPath and no viewedAt, yet the bytes may already be
      // sitting on disk at the deterministic saveBytes/pathFor location.
      await repo.upsert(progressOf(id: id, name: 'orphan.jpg'));
      final path = await storage.saveBytes(
        id: hex,
        name: 'orphan.jpg',
        bytes: Uint8List.fromList([9, 9]),
      );
      // `pathFor` is the deterministic ABSOLUTE location saveBytes actually
      // wrote to; `path` is the RELATIVE stored form -- resolve() bridges
      // them (see FileStorage's doc).
      expect(storage.pathFor(id: hex, name: 'orphan.jpg'), storage.resolve(path));
      expect(File(storage.resolve(path)).existsSync(), isTrue);
      // Row deliberately has no localPath recorded -- fabricated crash.
      expect((await repo.byId(hex))!.localPath, isNull);

      await janitor.sweep();

      expect(File(storage.resolve(path)).existsSync(), isFalse);
    });

    test('handles both categories together and leaves unrelated rows alone',
        () async {
      // A needing-cleanup row.
      final viewedId = fileId(20);
      final viewedHex = FileRepository.hexOf(viewedId);
      await repo.upsert(progressOf(id: viewedId, name: 'v.jpg'));
      final viewedPath = await storage.saveBytes(
        id: viewedHex,
        name: 'v.jpg',
        bytes: Uint8List.fromList([1]),
      );
      await repo.setLocalPath(viewedHex, viewedPath);
      await repo.markViewed(viewedHex, 1000);

      // An orphan row.
      final orphanId = fileId(21);
      final orphanHex = FileRepository.hexOf(orphanId);
      await repo.upsert(progressOf(id: orphanId, name: 'o.jpg'));
      final orphanPath = await storage.saveBytes(
        id: orphanHex,
        name: 'o.jpg',
        bytes: Uint8List.fromList([2]),
      );

      // An unrelated, still-unviewed view-once row with its file present --
      // must be left completely untouched.
      final liveId = fileId(22);
      final liveHex = FileRepository.hexOf(liveId);
      await repo.upsert(progressOf(id: liveId, name: 'l.jpg'));
      final livePath = await storage.saveBytes(
        id: liveHex,
        name: 'l.jpg',
        bytes: Uint8List.fromList([3]),
      );
      await repo.setLocalPath(liveHex, livePath);

      await janitor.sweep();

      expect(File(storage.resolve(viewedPath)).existsSync(), isFalse);
      expect((await repo.byId(viewedHex))!.localPath, isNull);

      expect(File(storage.resolve(orphanPath)).existsSync(), isFalse);

      expect(File(storage.resolve(livePath)).existsSync(), isTrue);
      expect((await repo.byId(liveHex))!.localPath, livePath);
    });

    test('is a no-op on a clean system', () async {
      await janitor.sweep(); // must not throw
    });
  });
}
