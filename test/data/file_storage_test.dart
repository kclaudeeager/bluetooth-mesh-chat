import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_chat/core/file/file_transfer_service.dart';
import 'package:bluetooth_chat/core/identity/device_id.dart';
import 'package:bluetooth_chat/data/file_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('file_storage_test');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  final from = DeviceId.fromHex('0102030405060708090a0b0c0d0e0f10');

  ReceivedFile receivedFile({
    String name = 'photo.jpg',
    Uint8List? bytes,
  }) {
    return ReceivedFile(
      fileId: Uint8List.fromList(List.generate(16, (i) => i)),
      from: from,
      name: name,
      mime: 'image/jpeg',
      bytes: bytes ?? Uint8List.fromList([1, 2, 3, 4, 5]),
    );
  }

  group('FileStorage.save', () {
    test('writes bytes verbatim and the returned (relative) path resolves '
        'back to the same bytes', () async {
      final storage = FileStorage(tempDir);
      final bytes = Uint8List.fromList(List.generate(500, (i) => i % 256));
      final path = await storage.save(receivedFile(bytes: bytes));

      final readBack = await File(storage.resolve(path)).readAsBytes();
      expect(readBack, equals(bytes));
    });

    test('returns a RELATIVE path under received/ that resolves under '
        '<baseDir>', () async {
      final storage = FileStorage(tempDir);
      final path = await storage.save(receivedFile());

      expect(path, contains('received${Platform.pathSeparator}'));
      expect(path.startsWith(tempDir.path), isFalse);
      expect(storage.resolve(path).startsWith(tempDir.path), isTrue);
    });

    test('includes the fileId hex prefix and sanitized name in the path',
        () async {
      final storage = FileStorage(tempDir);
      final path = await storage.save(receivedFile(name: 'photo.jpg'));

      expect(path, contains('000102030405060708090a0b0c0d0e0f'));
      expect(path, contains('photo.jpg'));
    });

    test('sanitizes a name containing path separators / traversal', () async {
      final storage = FileStorage(tempDir);
      final path = await storage.save(
        receivedFile(name: '../../etc/passwd'),
      );

      // Must stay confined under baseDir; no directory traversal.
      final resolvedPath = storage.resolve(path);
      expect(resolvedPath.startsWith(tempDir.path), isTrue);
      final resolved = File(resolvedPath).absolute.path;
      expect(resolved.startsWith(tempDir.absolute.path), isTrue);

      final readBack = await File(resolvedPath).readAsBytes();
      expect(readBack, equals([1, 2, 3, 4, 5]));
    });

    test('two different transfers do not collide (fileId disambiguates)',
        () async {
      final storage = FileStorage(tempDir);
      final idA = Uint8List.fromList(List.generate(16, (i) => i));
      final idB = Uint8List.fromList(List.generate(16, (i) => i + 1));

      final pathA = await storage.save(ReceivedFile(
        fileId: idA,
        from: from,
        name: 'same.txt',
        mime: 'text/plain',
        bytes: Uint8List.fromList([1]),
      ));
      final pathB = await storage.save(ReceivedFile(
        fileId: idB,
        from: from,
        name: 'same.txt',
        mime: 'text/plain',
        bytes: Uint8List.fromList([2]),
      ));

      expect(pathA, isNot(pathB));
      expect(await File(storage.resolve(pathA)).readAsBytes(), equals([1]));
      expect(await File(storage.resolve(pathB)).readAsBytes(), equals([2]));
    });
  });

  group('FileStorage.saveBytes', () {
    test('returns a RELATIVE path under received/<id>_name that resolves '
        'to the bytes written', () async {
      final storage = FileStorage(tempDir);
      final bytes = Uint8List.fromList(List.generate(300, (i) => i % 256));

      final path = await storage.saveBytes(
        id: 'deadbeef',
        name: 'voice-123.m4a',
        bytes: bytes,
      );

      expect(path, contains('received${Platform.pathSeparator}'));
      expect(path, contains('deadbeef_voice-123.m4a'));
      expect(path.startsWith(tempDir.path), isFalse);
      expect(await File(storage.resolve(path)).readAsBytes(), equals(bytes));
    });

    test('sanitizes a name containing path separators / traversal', () async {
      final storage = FileStorage(tempDir);
      final path = await storage.saveBytes(
        id: 'abc123',
        name: '../../etc/passwd',
        bytes: Uint8List.fromList([9, 9, 9]),
      );

      final resolvedPath = storage.resolve(path);
      expect(resolvedPath.startsWith(tempDir.path), isTrue);
      final resolved = File(resolvedPath).absolute.path;
      expect(resolved.startsWith(tempDir.absolute.path), isTrue);
      expect(await File(resolvedPath).readAsBytes(), equals([9, 9, 9]));
    });

    test('save(ReceivedFile) delegates to saveBytes with the hex fileId',
        () async {
      final storage = FileStorage(tempDir);
      final saveBytesPath = await storage.saveBytes(
        id: '000102030405060708090a0b0c0d0e0f',
        name: 'photo.jpg',
        bytes: Uint8List.fromList([7]),
      );
      final savePath = await storage.save(receivedFile(name: 'photo.jpg'));

      // Same id/name convention -> same directory + filename shape.
      expect(
        savePath.substring(savePath.lastIndexOf(Platform.pathSeparator)),
        saveBytesPath.substring(
          saveBytesPath.lastIndexOf(Platform.pathSeparator),
        ),
      );
    });
  });

  group('FileStorage.pathFor', () {
    test('matches the actual (resolved) path saveBytes writes to', () async {
      final storage = FileStorage(tempDir);
      final actual = await storage.saveBytes(
        id: 'cafef00d',
        name: 'clip.m4a',
        bytes: Uint8List.fromList([1, 2, 3]),
      );

      expect(
        storage.pathFor(id: 'cafef00d', name: 'clip.m4a'),
        storage.resolve(actual),
      );
    });

    test('sanitizes name the same way saveBytes does, without touching disk',
        () async {
      final storage = FileStorage(tempDir);
      final predicted =
          storage.pathFor(id: 'id1', name: '../../etc/passwd');

      final actual = await storage.saveBytes(
        id: 'id1',
        name: '../../etc/passwd',
        bytes: Uint8List.fromList([9]),
      );

      expect(predicted, storage.resolve(actual));
    });

    test('does not create the received/ directory or any file', () async {
      final storage = FileStorage(tempDir);
      storage.pathFor(id: 'x', name: 'y.txt');

      expect(
        Directory(
          '${tempDir.path}${Platform.pathSeparator}received',
        ).existsSync(),
        isFalse,
      );
    });
  });

  group('FileStorage relative-storage + resolve()', () {
    test(
        'saveBytes stores a RELATIVE path but writes to the absolute '
        'location', () async {
      final dir = Directory.systemTemp.createTempSync('fs_rel');
      addTearDown(() => dir.deleteSync(recursive: true));
      final fs = FileStorage(dir);

      final stored = await fs.saveBytes(
          id: 'aa', name: 'p.jpg', bytes: Uint8List.fromList([1, 2, 3]));

      // Stored value is relative (no absolute/base prefix) so it survives a
      // container move.
      expect(stored, 'received${Platform.pathSeparator}aa_p.jpg');
      expect(stored.startsWith(dir.path), isFalse);
      // But the bytes are really on disk at the resolved absolute path.
      expect(File(fs.resolve(stored)).readAsBytesSync(), [1, 2, 3]);
    });

    test(
        'resolve re-roots a LEGACY ABSOLUTE path from an old container '
        'onto the current baseDir (recovers files broken by an iOS '
        'update)', () {
      final dir = Directory.systemTemp.createTempSync('fs_reroot');
      addTearDown(() => dir.deleteSync(recursive: true));
      final fs = FileStorage(dir);

      // A path stored by a PREVIOUS install (different container UUID).
      final sep = Platform.pathSeparator;
      final legacy =
          '${sep}var${sep}mobile${sep}Containers${sep}Data${sep}Application'
          '${sep}OLD-UUID${sep}Documents${sep}received${sep}aa_p.jpg';

      // Re-rooted under the CURRENT baseDir, same received/<name> tail.
      expect(fs.resolve(legacy), '${dir.path}${sep}received${sep}aa_p.jpg');
    });

    test('resolve leaves a new relative path under the current baseDir', () {
      final dir = Directory.systemTemp.createTempSync('fs_relresolve');
      addTearDown(() => dir.deleteSync(recursive: true));
      final fs = FileStorage(dir);
      final sep = Platform.pathSeparator;
      expect(fs.resolve('received${sep}aa_p.jpg'),
          '${dir.path}${sep}received${sep}aa_p.jpg');
    });
  });

  group('FileStorage.receivedBytesUsed / clearReceived', () {
    test('receivedBytesUsed sums saved files; clearReceived empties the dir',
        () async {
      final storage = FileStorage(tempDir);
      await storage.saveBytes(id: 'aa', name: 'a.bin', bytes: Uint8List(10));
      await storage.saveBytes(id: 'bb', name: 'b.bin', bytes: Uint8List(30));

      expect(await storage.receivedBytesUsed(), 40);

      await storage.clearReceived();
      expect(await storage.receivedBytesUsed(), 0);

      // Idempotent / missing dir is a no-op.
      await storage.clearReceived();
      expect(await storage.receivedBytesUsed(), 0);
    });

    test('receivedBytesUsed is 0 when nothing has been saved (dir missing)',
        () async {
      final storage = FileStorage(tempDir);
      expect(await storage.receivedBytesUsed(), 0);
    });
  });
}
