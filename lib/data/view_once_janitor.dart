import 'dart:developer' as developer;
import 'dart:io';

import 'file_repository.dart';
import 'file_storage.dart';

/// Crash-safe cleanup for view-once files: makes sure the plaintext bytes of
/// a view-once file never outlive their single viewing (or, if the process
/// died before a viewing was even recorded, don't outlive the app's next
/// start) on this device's disk.
///
/// Two entry points, mirroring the two ways a view-once file's bytes need
/// to disappear:
/// - [consume]: the steady-state path. The viewer UI calls this right after
///   [FileRepository.markViewed] burns a file and the user closes the
///   viewer -- deletes the file (tolerating one that's already gone) and
///   clears the row's `localPath`.
/// - [sweep]: the crash-recovery path, run once at composition-root startup
///   (`lib/app/providers.dart`'s `chatSystemProvider`, after the repository
///   and storage it depends on exist) so any view-once cleanup a crash
///   interrupted still completes on next launch. It handles two distinct
///   attack-fix categories (see `FileRepository`'s query docs):
///   1. [FileRepository.viewOnceNeedingCleanup] -- viewed, but the app died
///      before [consume] ran to delete the bytes.
///   2. [FileRepository.viewOnceOrphanCandidates] -- the transfer completed
///      but the app died before `localPath`/`viewedAt` were ever recorded;
///      the bytes may be sitting on disk with nothing in the database
///      pointing at them, so the path is reconstructed deterministically
///      via [FileStorage.pathFor] (never trusted from a row that doesn't
///      have one) and best-effort deleted.
class ViewOnceJanitor {
  final FileRepository _repo;
  final FileStorage _storage;

  ViewOnceJanitor(this._repo, this._storage);

  /// Best-effort deletes the on-disk file for [id] -- using [localPath] if
  /// given (the viewer UI captures this before navigating away, since the
  /// row's `localPath` is about to be cleared), otherwise looking it up
  /// from the row itself -- tolerating a file that is already missing, then
  /// clears the row's `localPath` via [FileRepository.clearLocalPath].
  /// Safe to call more than once for the same [id] (idempotent).
  ///
  /// [localPath]/the row's `localPath` is the STORED form (relative, or a
  /// legacy-absolute path from a previous install -- see
  /// [FileStorage.resolve]'s doc); this resolves it onto the CURRENT
  /// [_storage] baseDir before touching disk, so a legacy-absolute path
  /// still deletes the right (recovered) file instead of silently
  /// no-opping against a stale container prefix.
  Future<void> consume(String id, {String? localPath}) async {
    final stored = localPath ?? (await _repo.byId(id))?.localPath;
    if (stored != null) {
      await _deleteBestEffort(_storage.resolve(stored));
    }
    await _repo.clearLocalPath(id);
  }

  /// Crash-recovery sweep -- see the class doc for the two categories it
  /// handles. Safe to call at any time, including repeatedly on every app
  /// start; a clean system (nothing to clean up) does no work.
  Future<void> sweep() async {
    for (final row in await _repo.viewOnceNeedingCleanup()) {
      await consume(row.id, localPath: row.localPath);
    }
    for (final row in await _repo.viewOnceOrphanCandidates()) {
      final path = _storage.pathFor(id: row.id, name: row.name);
      await _deleteBestEffort(path);
    }
  }

  Future<void> _deleteBestEffort(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e, st) {
      // A locked/vanished/permission-denied file must not abort the
      // sweep/consume -- mirrors FileStorage.clearReceived's best-effort
      // contract.
      developer.log(
        'ViewOnceJanitor: failed to delete $path: $e',
        name: 'ViewOnceJanitor',
        error: e,
        stackTrace: st,
      );
    }
  }
}
