import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'tables.dart';

part 'app_database.g.dart';

/// The application's on-disk (SQLite, via drift) database.
///
/// Takes a [QueryExecutor] so callers control how/where it is opened:
/// - Tests inject an in-memory executor: `AppDatabase(NativeDatabase.memory())`.
/// - The app injects a real file-backed executor:
///   `AppDatabase(driftDatabase(name: 'bluetooth_chat'))`.
@DriftDatabase(
  tables: [
    Contacts,
    Conversations,
    Messages,
    Files,
    ForwardQueueRows,
    SeenPackets,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// Opens the database at its default on-device location using
  /// `drift_flutter`'s platform-appropriate storage path.
  factory AppDatabase.connect() =>
      AppDatabase(driftDatabase(name: 'bluetooth_chat'));

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            // v2 (F1 voice UX): audio duration metadata on files rows.
            await m.addColumn(files, files.durationMs);
          }
        },
      );
}
