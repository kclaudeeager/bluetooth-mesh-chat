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
    test('writes bytes verbatim and the returned path reads back identical',
        () async {
      final storage = FileStorage(tempDir);
      final bytes = Uint8List.fromList(List.generate(500, (i) => i % 256));
      final path = await storage.save(receivedFile(bytes: bytes));

      final readBack = await File(path).readAsBytes();
      expect(readBack, equals(bytes));
    });

    test('places the file under <baseDir>/received/', () async {
      final storage = FileStorage(tempDir);
      final path = await storage.save(receivedFile());

      expect(path, contains('${Platform.pathSeparator}received${Platform.pathSeparator}'));
      expect(path.startsWith(tempDir.path), isTrue);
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
      expect(path.startsWith(tempDir.path), isTrue);
      final resolved = File(path).absolute.path;
      expect(resolved.startsWith(tempDir.absolute.path), isTrue);

      final readBack = await File(path).readAsBytes();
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
      expect(await File(pathA).readAsBytes(), equals([1]));
      expect(await File(pathB).readAsBytes(), equals([2]));
    });
  });

  group('FileStorage.saveBytes', () {
    test('writes bytes verbatim under <baseDir>/received/<id>_name and '
        'reads back identical', () async {
      final storage = FileStorage(tempDir);
      final bytes = Uint8List.fromList(List.generate(300, (i) => i % 256));

      final path = await storage.saveBytes(
        id: 'deadbeef',
        name: 'voice-123.m4a',
        bytes: bytes,
      );

      expect(
        path,
        contains('${Platform.pathSeparator}received${Platform.pathSeparator}'),
      );
      expect(path, contains('deadbeef_voice-123.m4a'));
      expect(await File(path).readAsBytes(), equals(bytes));
    });

    test('sanitizes a name containing path separators / traversal', () async {
      final storage = FileStorage(tempDir);
      final path = await storage.saveBytes(
        id: 'abc123',
        name: '../../etc/passwd',
        bytes: Uint8List.fromList([9, 9, 9]),
      );

      expect(path.startsWith(tempDir.path), isTrue);
      final resolved = File(path).absolute.path;
      expect(resolved.startsWith(tempDir.absolute.path), isTrue);
      expect(await File(path).readAsBytes(), equals([9, 9, 9]));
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
    test('matches the actual path saveBytes writes to', () async {
      final storage = FileStorage(tempDir);
      final actual = await storage.saveBytes(
        id: 'cafef00d',
        name: 'clip.m4a',
        bytes: Uint8List.fromList([1, 2, 3]),
      );

      expect(storage.pathFor(id: 'cafef00d', name: 'clip.m4a'), actual);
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

      expect(predicted, actual);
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
