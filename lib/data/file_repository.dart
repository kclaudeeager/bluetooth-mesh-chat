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
  ///
  /// ## Why `viewedAt` is OMITTED from the companion entirely (attack fix)
  ///
  /// `viewOnce` IS written here (`Value(p.viewOnce)`) -- it self-refreshes
  /// from every progress snapshot, same as `state`/`bytesTransferred`.
  /// `viewedAt`, by contrast, never appears in this companion AT ALL, not
  /// even as `Value(existing?.viewedAt)`. That is deliberate, not an
  /// oversight: `insertOnConflictUpdate` only writes the columns actually
  /// present in the `FilesCompanion` it's given (an omitted field is
  /// `Value.absent()` and drift's generated `toColumns()` skips absent
  /// fields entirely, so the `UPDATE ... SET` statement never mentions
  /// `viewed_at` at all). If a late/duplicate progress event for an
  /// already-viewed file raced `upsert` after `markViewed` had set
  /// `viewedAt` -- e.g. a retransmitted final-chunk ack arriving after the
  /// receiver already opened and burned the file -- carrying forward
  /// `existing?.viewedAt` the same way `localPath`/`sha256`/`durationMs` are
  /// carried forward would still WRITE that column back to its old value
  /// via an ordinary `UPDATE`, which is safe only as long as nothing else
  /// concurrently changed it. Omitting it entirely goes further: it makes
  /// `viewedAt` structurally un-writable from this code path, so no future
  /// change to this method's read-modify-write logic can accidentally null
  /// (or otherwise touch) a `viewedAt` that [markViewed] already set. Once a
  /// view-once file is burned, the ONLY way its `viewedAt` can ever change
  /// again is a fresh transfer that reuses the same `files.id` primary key
  /// (never happens in practice -- ids are transfer-scoped) inserting a
  /// brand-new row. See the regression test in `file_repository_test.dart`
  /// ("a late upsert after markViewed cannot erase a set viewedAt").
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
            viewOnce: Value(p.viewOnce),
            // viewedAt: deliberately absent -- see doc above.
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

  /// Ensures [id]'s `files` row carries [durationMs] even when the caller
  /// has no local copy to persist via [saveOutgoingCopy] -- the view-once
  /// voice-note path in `ChatService.sendFileDm`, which deliberately skips
  /// [saveOutgoingCopy]/`FileStorage.saveBytes` (no plaintext sender copy)
  /// but must still get the recorded duration onto the row.
  ///
  /// Mirrors [saveOutgoingCopy]'s insert-or-touch-narrow-columns shape and
  /// its order-independence w.r.t. the `events`->[upsert] listener: if the
  /// row doesn't exist yet (this call races ahead of [upsert]), the
  /// `INSERT` branch creates it, seeded with [viewOnce] plus the
  /// caller-supplied metadata, so it renders correctly even before a
  /// progress event has arrived; if [upsert] already created the row, the
  /// `onConflict` branch touches ONLY `durationMs`, leaving
  /// `state`/`bytesTransferred`/`viewOnce` exactly as the transfer listener
  /// last left them. Unlike [saveOutgoingCopy], there is no `localPath` to
  /// write here -- view-once senders keep no plaintext copy at all.
  Future<void> ensureDurationMs({
    required String id,
    required String name,
    required String mime,
    required int size,
    required int durationMs,
    required bool viewOnce,
  }) {
    return _db.into(_db.files).insert(
          FilesCompanion.insert(
            id: id,
            name: name,
            mime: mime,
            size: size,
            sha256: '',
            direction: 'outgoing',
            state: 'transferring',
            durationMs: Value(durationMs),
            viewOnce: Value(viewOnce),
          ),
          onConflict: DoUpdate(
            (old) => FilesCompanion(durationMs: Value(durationMs)),
            target: [_db.files.id],
          ),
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

  /// Sets `viewed_at` for [id] to [nowMs] -- but ONLY if it is not already
  /// set (`UPDATE files SET viewed_at = ? WHERE id = ? AND viewed_at IS
  /// NULL`). Returns whether THIS call was the one that set it: `true` if
  /// exactly one row was updated, `false` if [id] doesn't exist or was
  /// already viewed.
  ///
  /// This is the write-once "burn" gate for view-once files: `viewed_at IS
  /// NULL` in the `WHERE` clause makes the whole check-and-set atomic at the
  /// database level, so a double-tap on the bubble, or two concurrent
  /// viewers (e.g. the UI racing a background sweep), can never both see
  /// `true` -- only the first caller wins the race and is allowed to
  /// display the file / trigger [ViewOnceJanitor] cleanup; every later
  /// caller gets `false` and must no-op.
  Future<bool> markViewed(String id, int nowMs) async {
    final rowsAffected = await (_db.update(_db.files)
          ..where((t) => t.id.equals(id) & t.viewedAt.isNull()))
        .write(FilesCompanion(viewedAt: Value(nowMs)));
    return rowsAffected == 1;
  }

  /// Nulls `localPath` for [id] (e.g. once [ViewOnceJanitor] has deleted a
  /// view-once file's bytes off disk). No-op if [id] has no row.
  ///
  /// Unlike [setLocalPath] -- whose `String localPath` parameter can never
  /// express "write null" -- this explicitly writes `Value(null)`, the same
  /// pattern [clearLocalPaths] uses for every row.
  Future<void> clearLocalPath(String id) {
    return (_db.update(_db.files)..where((t) => t.id.equals(id))).write(
      const FilesCompanion(localPath: Value(null)),
    );
  }

  /// View-once rows that have been viewed (`viewedAt` set) but still have
  /// bytes on disk (`localPath` still set) -- i.e. still need
  /// [ViewOnceJanitor.consume] to delete the file and clear the path.
  ///
  /// In the steady state, the viewer UI calls `consume` itself right after
  /// [markViewed] succeeds, so this list is normally empty; it exists for
  /// [ViewOnceJanitor.sweep] to catch rows a crash left behind between "the
  /// user viewed it" and "the bytes got deleted" (attack fix: a view-once
  /// file must never survive a process restart merely because the app died
  /// mid-cleanup).
  Future<List<FileRow>> viewOnceNeedingCleanup() {
    return (_db.select(_db.files)
          ..where((t) =>
              t.viewOnce.equals(true) &
              t.viewedAt.isNotNull() &
              t.localPath.isNotNull()))
        .get();
  }

  /// View-once rows whose bytes may already be on disk but whose
  /// `localPath`/`viewedAt` were never recorded -- the crash window between a
  /// received file's bytes landing on disk (`FileStorage.save`) and
  /// `providers.dart`'s `onFileReceived` callback ever calling
  /// [setLocalPath] (or the file later being viewed).
  ///
  /// Deliberately NOT restricted to `state == 'complete'`: `onFileReceived`
  /// writes the bytes to disk from a closure fired at completion, while the
  /// concurrent, unawaited `events`->[upsert] listener is what flips the row
  /// to `'complete'`. A crash after the disk write but before that upsert
  /// commits leaves the row at `'transferring'` with the plaintext already on
  /// disk -- restricting to `'complete'` would miss exactly that orphan. Any
  /// state with no recorded `localPath` and no `viewedAt` is a candidate; for
  /// a row whose bytes never actually landed, the reconstructed path simply
  /// doesn't exist and [ViewOnceJanitor.sweep]'s best-effort delete is a
  /// harmless no-op.
  ///
  /// The bytes, when present, sit at the path
  /// `FileStorage.pathFor(id: row.id, name: row.name)` deterministically
  /// reconstructs, with nothing in the database pointing at them. [attack
  /// fix] An unrecorded view-once file must not be able to survive
  /// indefinitely just because the app crashed at exactly the wrong moment
  /// -- [ViewOnceJanitor.sweep] best-effort deletes whatever it finds at
  /// that reconstructed path for every row this returns.
  Future<List<FileRow>> viewOnceOrphanCandidates() {
    return (_db.select(_db.files)
          ..where((t) =>
              t.viewOnce.equals(true) &
              // Incoming only: an OUTGOING view-once row is permanently
              // (viewOnce, localPath=null, viewedAt=null) because the sender
              // deliberately keeps no plaintext copy, so it would otherwise
              // match forever and make the startup sweep do unbounded no-op
              // path reconstructions that grow with send history. The sender
              // never wrote bytes to disk, so it can never have an orphan.
              t.direction.equals('incoming') &
              t.localPath.isNull() &
              t.viewedAt.isNull()))
        .get();
  }
}
