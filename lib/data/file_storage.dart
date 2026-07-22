import 'dart:io';

import '../core/file/file_transfer_service.dart';
import 'file_repository.dart';

/// Writes received-file bytes to disk under an injected base directory.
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

  /// Writes [file]'s bytes to `<baseDir>/received/<hex(fileId)>_<sanitized
  /// name>` (creating the `received/` directory if needed) and returns the
  /// absolute path.
  ///
  /// The hex-encoded `fileId` prefix guarantees two transfers never collide
  /// on the same path even if their (attacker- or peer-controlled) `name`
  /// is identical. [name] is sanitized first (see [_sanitize]) so a
  /// malicious/buggy peer can't use `name` to escape `received/` via a path
  /// separator or `..` traversal.
  Future<String> save(ReceivedFile file) async {
    final receivedDir = Directory('${baseDir.path}${Platform.pathSeparator}received');
    await receivedDir.create(recursive: true);

    final id = FileRepository.hexOf(file.fileId);
    final safeName = _sanitize(file.name);
    final out = File(
      '${receivedDir.path}${Platform.pathSeparator}${id}_$safeName',
    );
    await out.writeAsBytes(file.bytes, flush: true);
    return out.path;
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
