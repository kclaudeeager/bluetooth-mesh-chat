import 'package:drift/drift.dart';

import '../core/file/file_transfer_service.dart';
import 'app_database.dart';

/// Persists and queries file-transfer metadata in the drift `files` table.
/// Mirrors [MessageRepository]'s idioms (constructor takes [AppDatabase],
/// `insertOnConflictUpdate` for upsert, `.watch()`/`.watchSingleOrNull()` for
/// reactive reads).
///
/// ## Preserving `localPath`/`sha256`/`durationMs` across repeated [upsert]s
///
/// [FileTransferService.events] fires a fresh [TransferProgress] snapshot on
/// every state/byte-count change of a transfer -- including AFTER a received
/// file has already been written to disk and [setLocalPath] called (the
/// wiring in `lib/app/providers.dart` calls `setLocalPath` once the bytes are
/// saved, but a late/duplicate progress event can still arrive and call
/// [upsert] again for the same file id). [TransferProgress] itself carries no
/// `localPath`/`sha256`/`durationMs` fields (see
/// `lib/core/file/file_transfer_service.dart`) -- those are populated by this
/// repository, not the transfer protocol -- so a naive upsert that always
/// writes `localPath: null`/`sha256: ''`/`durationMs: null` would silently
/// wipe out previously-persisted values. [upsert] therefore reads the existing
/// row first and carries its `localPath`/`sha256`/`durationMs` forward
/// unchanged (read-modify-write); a brand-new row (no existing row) gets
/// `localPath: null`, `sha256: ''`, `durationMs: null` as documented.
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
            durationMs: Value(existing?.durationMs),
            direction: Value(p.direction.name),
            state: Value(p.state.name),
            bytesTransferred: Value(p.bytesTransferred),
          ),
        );
  }

  /// Inserts or updates the `files` row for the sender's OWN copy of an
  /// outgoing file/voice-note, once its bytes have been written to disk by
  /// `FileStorage.saveBytes` (see `ChatService.sendFileDm`).
  ///
  /// This is the outgoing-side counterpart of `setLocalPath` (used for
  /// incoming files): it lets a sender replay/preview the media they just
  /// sent, since -- until now -- an outgoing file's row only ever got a
  /// `localPath` if the peer somehow also happened to send it back.
  ///
  /// ## Why this must be order-independent w.r.t. the `events`->[upsert]
  /// listener
  ///
  /// `ChatService.sendFileDm` calls this right after kicking off the
  /// transfer, but the composition root's `fileTransfer.events` listener
  /// (`lib/app/providers.dart`) is ALSO concurrently calling [upsert] for
  /// the very same file id as the transfer's state/byte-count changes
  /// (offering -> transferring -> complete) -- there is no guaranteed
  /// ordering between the two. Both sides must converge on the same
  /// result regardless of which runs first:
  /// - If this runs first (row doesn't exist yet): the `INSERT` branch
  ///   below creates the row with `localPath` already set; the following
  ///   [upsert] calls preserve it (see that method's doc).
  /// - If [upsert] already created the row (this runs second): the
  ///   `onConflict` branch fires and touches ONLY the `localPath` column
  ///   plus, when provided, `durationMs` (via a `Value.absent()` guard so a
  ///   duration-less call never wipes a previously-set value)
  ///   (via drift's `DoUpdate`, which — unlike `insertOnConflictUpdate` —
  ///   writes just the columns named in its callback), leaving
  ///   `state`/`bytesTransferred` exactly as the transfer listener last
  ///   left them. A naive "upsert the whole row" here would instead reset
  ///   `state` back to `'transferring'` even after the transfer listener
  ///   had already advanced it to `'complete'`.
  ///
  /// The initial insert's `direction`/`sha256`/`state` are placeholders
  /// (`'outgoing'`/`''`/`'transferring'`) that the `events` listener's own
  /// [upsert] calls will overwrite as the real transfer progresses --
  /// mirroring how [upsert] itself seeds a brand-new row.
  Future<void> saveOutgoingCopy({
    required String id,
    required String name,
    required String mime,
    required int size,
    required String localPath,
    int? durationMs,
  }) {
    return _db.into(_db.files).insert(
          FilesCompanion.insert(
            id: id,
            name: name,
            mime: mime,
            size: size,
            sha256: '',
            localPath: Value(localPath),
            direction: 'outgoing',
            state: 'transferring',
            durationMs: Value(durationMs),
          ),
          onConflict: DoUpdate(
            (old) => FilesCompanion(
              localPath: Value(localPath),
              // Only write durationMs when the caller actually has one, so
              // a duration-less call can never wipe a previously-set value.
              durationMs:
                  durationMs == null ? const Value.absent() : Value(durationMs),
            ),
            target: [_db.files.id],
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

  /// Sets `durationMs` for [id] (e.g. once an audio file's duration has
  /// been probed from its saved bytes). No-op if [id] has no row.
  Future<void> setDurationMs(String id, int durationMs) {
    return (_db.update(_db.files)..where((t) => t.id.equals(id))).write(
      FilesCompanion(durationMs: Value(durationMs)),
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

  /// Nulls `localPath` on every row — used by the storage "clear received
  /// files" action after the bytes are deleted from disk, so no row points
  /// at a dangling path. Rows themselves are kept (transfer history).
  Future<void> clearLocalPaths() {
    return _db.update(_db.files).write(
          const FilesCompanion(localPath: Value(null)),
        );
  }
}
