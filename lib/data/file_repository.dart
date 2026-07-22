import 'dart:typed_data';

import 'package:drift/drift.dart';

import '../core/file/file_transfer_service.dart';
import 'app_database.dart';

/// Persists and queries file-transfer metadata in the drift `files` table.
/// Mirrors [MessageRepository]'s idioms (constructor takes [AppDatabase],
/// `insertOnConflictUpdate` for upsert, `.watch()`/`.watchSingleOrNull()` for
/// reactive reads).
///
/// ## Preserving `localPath`/`sha256` across repeated [upsert]s
///
/// [FileTransferService.events] fires a fresh [TransferProgress] snapshot on
/// every state/byte-count change of a transfer -- including AFTER a received
/// file has already been written to disk and [setLocalPath] called (the
/// wiring in `lib/app/providers.dart` calls `setLocalPath` once the bytes are
/// saved, but a late/duplicate progress event can still arrive and call
/// [upsert] again for the same file id). [TransferProgress] itself carries no
/// `localPath`/`sha256` field (see `lib/core/file/file_transfer_service.dart`)
/// -- those are populated by this repository, not the transfer protocol --
/// so a naive upsert that always writes `localPath: null`/`sha256: ''` would
/// silently wipe out a previously-persisted value. [upsert] therefore reads
/// the existing row first and carries its `localPath`/`sha256` forward
/// unchanged (read-modify-write); a brand-new row (no existing row) gets
/// `localPath: null`, `sha256: ''` as documented.
class FileRepository {
  final AppDatabase _db;

  FileRepository(this._db);

  /// Lower-case hex encoding of raw bytes, used as the `files.id` primary
  /// key (`hex(fileId)`) -- matches the hex-encoding convention every other
  /// repository in this codebase (`MessageRepository`, `ChatService`) uses
  /// for binary protocol ids.
  static String hexOf(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Inserts or updates a `files` row from a transfer's [TransferProgress]
  /// snapshot. See the class doc for why `localPath`/`sha256` are carried
  /// forward from any existing row rather than being reset.
  Future<void> upsert(TransferProgress p) async {
    final id = hexOf(p.fileId);
    final existing = await byId(id);
    await _db.into(_db.files).insertOnConflictUpdate(
          FilesCompanion(
            id: Value(id),
            name: Value(p.name),
            mime: Value(p.mime),
            size: Value(p.totalBytes),
            sha256: Value(existing?.sha256 ?? ''),
            localPath: Value(existing?.localPath),
            direction: Value(p.direction.name),
            state: Value(p.state.name),
            bytesTransferred: Value(p.bytesTransferred),
          ),
        );
  }

  /// Sets `localPath` for [id] (e.g. once a received file's bytes have been
  /// written to disk). No-op if [id] has no row.
  Future<void> setLocalPath(String id, String localPath) {
    return (_db.update(_db.files)..where((t) => t.id.equals(id))).write(
      FilesCompanion(localPath: Value(localPath)),
    );
  }

  /// Sets the SHA-256 hex digest for [id]. No-op if [id] has no row.
  Future<void> setSha256(String id, String sha256Hex) {
    return (_db.update(_db.files)..where((t) => t.id.equals(id))).write(
      FilesCompanion(sha256: Value(sha256Hex)),
    );
  }

  /// Looks up a single file row by its primary-key [id]. Returns `null` if
  /// no such file exists.
  Future<FileRow?> byId(String id) {
    return (_db.select(_db.files)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  /// Reactive single-transfer view (for a file card), re-emitting on every
  /// insert/update to [id]'s row -- and `null` if it doesn't (yet) exist.
  Stream<FileRow?> watchById(String id) {
    return (_db.select(_db.files)..where((t) => t.id.equals(id)))
        .watchSingleOrNull();
  }

  /// Reactive list of every file row (for a future transfers screen).
  Stream<List<FileRow>> watchAll() => _db.select(_db.files).watch();
}
