import 'package:bluetooth_chat/data/app_database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  // A real v≤3 database always has a `messages` table (created at v1). These
  // otherwise files-only fixtures must include it too, or the v4 onUpgrade
  // step (addColumn messages.caption) has no table to alter and throws.
  void createLegacyMessages(Database raw) {
    raw.execute('''
      CREATE TABLE messages (
        id TEXT NOT NULL,
        conversation_id TEXT NOT NULL,
        sender_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        body TEXT,
        file_id TEXT,
        status TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        delivered_at INTEGER,
        PRIMARY KEY (id)
      );
    ''');
  }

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
      createLegacyMessages(raw);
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

  test(
    'opening a v2 database migrates to v3, adding viewOnce (default false) '
    'and nullable viewedAt columns to files while preserving existing rows',
    () async {
      // Hand-built v2 `files` table (the exact shape drift generated at
      // schemaVersion 2: v1 columns + durationMs) with one pre-existing row,
      // stamped user_version=2 so AppDatabase's onUpgrade path runs on open.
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
          duration_ms INTEGER,
          PRIMARY KEY (id)
        );
      ''');
      raw.execute(
        "INSERT INTO files (id, name, mime, size, sha256, direction, state) "
        "VALUES ('f2', 'b.png', 'image/png', 20, '', 'incoming', 'complete');",
      );
      createLegacyMessages(raw);
      raw.execute('PRAGMA user_version = 2;');

      final db = AppDatabase(NativeDatabase.opened(raw));
      addTearDown(db.close);

      final row = await (db.select(db.files)
            ..where((t) => t.id.equals('f2')))
          .getSingle();

      // Pre-migration row survives with the new columns defaulted/null.
      expect(row.name, 'b.png');
      expect(row.viewOnce, isFalse);
      expect(row.viewedAt, isNull);

      // And both new columns are writable.
      await (db.update(db.files)..where((t) => t.id.equals('f2'))).write(
        const FilesCompanion(
          viewOnce: Value(true),
          viewedAt: Value(9999),
        ),
      );
      final updated = await (db.select(db.files)
            ..where((t) => t.id.equals('f2')))
          .getSingle();
      expect(updated.viewOnce, isTrue);
      expect(updated.viewedAt, 9999);
    },
  );

  test(
    'opening a v1 database leaps to v3, adding durationMs, viewOnce, and '
    'viewedAt columns to files',
    () async {
      // Hand-built v1 `files` table (no duration_ms column at all), stamped
      // user_version=1 so both the from<2 and from<3 onUpgrade steps run.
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
        "VALUES ('f3', 'c.mp4', 'video/mp4', 30, '', 'incoming', 'complete');",
      );
      createLegacyMessages(raw);
      raw.execute('PRAGMA user_version = 1;');

      final db = AppDatabase(NativeDatabase.opened(raw));
      addTearDown(db.close);

      final row = await (db.select(db.files)
            ..where((t) => t.id.equals('f3')))
          .getSingle();

      expect(row.name, 'c.mp4');
      expect(row.durationMs, isNull);
      expect(row.viewOnce, isFalse);
      expect(row.viewedAt, isNull);
    },
  );

  test(
    'opening a v3 database migrates to v4, adding a nullable caption column to '
    'messages while preserving existing rows (F8)',
    () async {
      // Hand-built v3 `messages` table (the exact shape drift generated at
      // schemaVersion 3: no caption column) with one pre-existing row, stamped
      // user_version=3 so only the from<4 onUpgrade step runs.
      final raw = sqlite3.openInMemory();
      raw.execute('''
        CREATE TABLE messages (
          id TEXT NOT NULL,
          conversation_id TEXT NOT NULL,
          sender_id TEXT NOT NULL,
          kind TEXT NOT NULL,
          body TEXT,
          file_id TEXT,
          status TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          delivered_at INTEGER,
          PRIMARY KEY (id)
        );
      ''');
      raw.execute(
        "INSERT INTO messages (id, conversation_id, sender_id, kind, body, "
        "status, created_at) "
        "VALUES ('m1', 'dm:peer', 'me', 'file', 'photo.png', 'sent', 1000);",
      );
      raw.execute('PRAGMA user_version = 3;');

      final db = AppDatabase(NativeDatabase.opened(raw));
      addTearDown(db.close);

      final row = await (db.select(db.messages)
            ..where((t) => t.id.equals('m1')))
          .getSingle();

      // Pre-migration row survives; the new caption column defaults to null.
      expect(row.body, 'photo.png');
      expect(row.caption, isNull);

      // And the new column is writable.
      await (db.update(db.messages)..where((t) => t.id.equals('m1'))).write(
        const MessagesCompanion(caption: Value('a caption')),
      );
      final updated = await (db.select(db.messages)
            ..where((t) => t.id.equals('m1')))
          .getSingle();
      expect(updated.caption, 'a caption');
    },
  );
}
