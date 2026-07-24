import 'package:bluetooth_chat/data/app_database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'opening a v1 database migrates to v2, adding a nullable durationMs '
    'column to files while preserving existing rows',
    () async {
      // Hand-built v1 `files` table (the exact shape drift generated at
      // schemaVersion 1) with one pre-existing row, stamped user_version=1
      // so AppDatabase's onUpgrade path (not onCreate) runs on open.
      final raw = sqlite3.openInMemory();
      raw.execute('''
        CREATE TABLE files (
          id TEXT NOT NULL,
          name TEXT NOT NULL,
          mime TEXT NOT NULL,
          size INTEGER NOT NULL,
          sha256 TEXT NOT NULL,
          local_path TEXT,
          direction TEXT NOT NULL,
          state TEXT NOT NULL,
          bytes_transferred INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (id)
        );
      ''');
      raw.execute(
        "INSERT INTO files (id, name, mime, size, sha256, direction, state) "
        "VALUES ('f1', 'a.m4a', 'audio/mp4', 10, '', 'incoming', 'complete');",
      );
      raw.execute('PRAGMA user_version = 1;');

      final db = AppDatabase(NativeDatabase.opened(raw));
      addTearDown(db.close);

      final row = await (db.select(db.files)
            ..where((t) => t.id.equals('f1')))
          .getSingle();

      // Pre-migration row survives with a null duration.
      expect(row.name, 'a.m4a');
      expect(row.durationMs, isNull);

      // And the new column is writable.
      await (db.update(db.files)..where((t) => t.id.equals('f1'))).write(
        const FilesCompanion(durationMs: Value(4200)),
      );
      final updated = await (db.select(db.files)
            ..where((t) => t.id.equals('f1')))
          .getSingle();
      expect(updated.durationMs, 4200);
    },
  );
}
