import 'dart:io';
import 'dart:typed_data';

import '../core/file/file_transfer_service.dart';
import 'file_repository.dart';

/// Writes file bytes -- received OR outgoing (this device's own sent copy,
/// see [saveBytes]) -- to disk under an injected base directory.
///
/// Deliberately takes a plain [Directory] rather than calling
/// `path_provider` itself: the real app resolves that directory once, in
/// `lib/app/providers.dart`'s `fileStorageDirectoryProvider` (the ONLY place
/// `path_provider` is invoked), and hands it to this class -- so this class
/// (and anything that tests it) never touches a platform plugin and stays
/// trivially unit-testable with `Directory.systemTemp.createTempSync(...)`.
class FileStorage {
  final Directory baseDir;

  FileStorage(this.baseDir);

  /// Writes [file]'s bytes to `baseDir/received/hex(fileId)_sanitized-name`
  /// (creating the `received/` directory if needed) and returns the
  /// absolute path.
  ///
  /// The hex-encoded `fileId` prefix guarantees two transfers never collide
  /// on the same path even if their (attacker- or peer-controlled) `name`
  /// is identical. [name] is sanitized first (see [_sanitize]) so a
  /// malicious/buggy peer can't use `name` to escape `received/` via a path
  /// separator or `..` traversal.
  Future<String> save(ReceivedFile file) {
    return saveBytes(
      id: FileRepository.hexOf(file.fileId),
      name: file.name,
      bytes: file.bytes,
    );
  }

  /// Writes [bytes] to `baseDir/received/<id>_sanitized-name` (creating the
  /// `received/` directory if needed) and returns the absolute path.
  ///
  /// General-purpose version of [save] -- [id] is any caller-supplied
  /// hex/opaque id (e.g. already `FileRepository.hexOf`-encoded) rather than
  /// requiring a [ReceivedFile]. Used both by [save] itself (incoming files)
  /// and by `ChatService.sendFileDm` (the sender's own outgoing copy, so it
  /// can be replayed/previewed locally too -- see `FileRepository
  /// .saveOutgoingCopy`). Incoming and outgoing files share the same
  /// `received/` directory: [id] (the transfer's fileId) is unique per
  /// transfer regardless of direction, so there is no collision risk.
  Future<String> saveBytes({
    required String id,
    required String name,
    required Uint8List bytes,
  }) async {
    final receivedDir = Directory(_receivedDirPath);
    await receivedDir.create(recursive: true);

    final out = File(pathFor(id: id, name: name));
    await out.writeAsBytes(bytes, flush: true);
    return out.path;
  }

  /// The deterministic path a file with [id]/[name] is (or would be)
  /// written to by [saveBytes] -- `<baseDir>/received/<id>_sanitized-name`
  /// -- WITHOUT touching disk (no directory creation, no write). Extracted
  /// out of [saveBytes] as the single source of truth so
  /// `ViewOnceJanitor.sweep`'s crash-window orphan cleanup (see
  /// `FileRepository.viewOnceOrphanCandidates`) can reconstruct the exact
  /// same path a completed-but-unrecorded transfer's bytes would have
  /// landed at, purely from the `files` row's `id`/`name`, and best-effort
  /// delete it -- without this ever drifting out of sync with what
  /// [saveBytes] actually writes.
  String pathFor({required String id, required String name}) {
    final safeName = _sanitize(name);
    return '$_receivedDirPath${Platform.pathSeparator}${id}_$safeName';
  }

  /// The single source of truth for the `received/` directory's path --
  /// [save]/[saveBytes] (writes), [receivedBytesUsed], and [clearReceived]
  /// (reads/deletes) all derive it from here so there is exactly one place
  /// that knows the on-disk layout.
  String get _receivedDirPath =>
      '${baseDir.path}${Platform.pathSeparator}received';

  /// Total bytes currently stored under `received/` (0 if nothing saved).
  Future<int> receivedBytesUsed() async {
    final dir = Directory(_receivedDirPath);
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list()) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  /// Deletes every saved file under `received/`. Missing dir is a no-op.
  Future<void> clearReceived() async {
    final dir = Directory(_receivedDirPath);
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is File) {
        try {
          await entity.delete();
        } catch (_) {
          // Best-effort: a locked/vanished file must not abort the sweep.
        }
      }
    }
  }

  /// Strips path separators and `..` segments from [name] so it can never
  /// be used to write outside `received/`. Falls back to `'file'` if
  /// nothing sanitary is left.
  static String _sanitize(String name) {
    final noSeparators = name.replaceAll(RegExp(r'[\\/]'), '_');
    final noTraversal = noSeparators.replaceAll('..', '_');
    final trimmed = noTraversal.trim();
    return trimmed.isEmpty ? 'file' : trimmed;
  }
}
