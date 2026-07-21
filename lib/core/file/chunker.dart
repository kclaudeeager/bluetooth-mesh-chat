import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Split/reassemble helpers for file transfer (spec §6): a file is split
/// into fixed-size chunks (the last chunk may be short), sent as
/// `FILE_CHUNK` payloads (see `file_transfer_codec.dart`), and reassembled
/// on the receiving end once every sequence number has arrived.

/// Split [data] into chunks of at most [chunkSize] bytes each (the final
/// chunk may be shorter). Returns an empty list for empty [data].
List<Uint8List> splitIntoChunks(Uint8List data, int chunkSize) {
  if (chunkSize <= 0) {
    throw ArgumentError('chunkSize must be > 0, got $chunkSize');
  }
  final chunks = <Uint8List>[];
  for (var offset = 0; offset < data.length; offset += chunkSize) {
    final end =
        (offset + chunkSize < data.length) ? offset + chunkSize : data.length;
    chunks.add(Uint8List.fromList(data.sublist(offset, end)));
  }
  return chunks;
}

/// Concatenate chunks `0..totalChunks-1` from [chunksBySeq] back into the
/// original bytes. Throws `StateError` if any sequence number in that range
/// is missing.
Uint8List reassemble(Map<int, Uint8List> chunksBySeq, int totalChunks) {
  final builder = BytesBuilder();
  for (var seq = 0; seq < totalChunks; seq++) {
    final chunk = chunksBySeq[seq];
    if (chunk == null) {
      throw StateError('missing chunk seq $seq of $totalChunks');
    }
    builder.add(chunk);
  }
  return builder.toBytes();
}

/// SHA-256 digest of [data] (32 bytes), for FILE_OFFER integrity + the
/// receiver's post-transfer verification.
Future<Uint8List> sha256Of(Uint8List data) async {
  final hash = await Sha256().hash(data);
  return Uint8List.fromList(hash.bytes);
}

/// Number of chunks of size [chunkSize] needed to hold [totalBytes].
int chunkCountFor(int totalBytes, int chunkSize) {
  if (chunkSize <= 0) {
    throw ArgumentError('chunkSize must be > 0, got $chunkSize');
  }
  if (totalBytes <= 0) return 0;
  return (totalBytes + chunkSize - 1) ~/ chunkSize;
}
