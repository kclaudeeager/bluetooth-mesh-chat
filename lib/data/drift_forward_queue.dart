import 'dart:async';
import 'dart:developer' as developer;

import 'package:drift/drift.dart';

import '../core/crypto/random_bytes.dart';
import '../core/identity/device_id.dart';
import '../core/mesh/forward_queue.dart';
import 'app_database.dart';

class _Entry {
  final String packetId;
  final DeviceId recipient;
  final Uint8List packetBytes;
  final DateTime queuedAt;
  _Entry(this.packetId, this.recipient, this.packetBytes, this.queuedAt);
}

String _newPacketId() {
  final bytes = randomBytes(16);
  final buf = StringBuffer();
  for (final b in bytes) {
    buf.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}

/// Durable, drift-backed [ForwardQueue].
///
/// See the class doc on [DriftContactStore] in `drift_contact_store.dart`
/// for the full rationale; the same pattern is used here: [ForwardQueue]'s
/// methods are synchronous (`MeshRouter` calls `enqueue`/`takeFor` inline
/// while handling a packet), while drift is async. This store keeps an
/// in-memory mirror (`List<_Entry>`, mirroring `InMemoryForwardQueue`) that
/// every synchronous call reads/mutates immediately, and write-behinds the
/// corresponding insert/delete to the database on an internal ordered
/// `Future` chain.
///
/// - [enqueue] assigns a random `packetId`, updates the mirror (applying the
///   same 24h-expiry + 50MB-oldest-first-eviction pruning as the in-memory
///   version), then schedules the matching DB insert (for the row that
///   survived pruning) and deletes (for anything the mirror pruned/evicted).
/// - [takeFor] removes matching entries from the mirror synchronously and
///   returns their bytes, then schedules the matching DB deletes.
/// - [init] must be awaited once (before wiring into a `MeshRouter`) to
///   hydrate the mirror from rows already on disk, so a queued-but-not-yet-
///   delivered DM survives an app restart.
/// - [flush] awaits the write chain — a test/shutdown hook (not part of the
///   [ForwardQueue] interface) to prove persistence actually completed.
///
/// ## Write-behind failures (P5 Task 4 / P2b deferred review)
///
/// See the matching section in `drift_contact_store.dart`'s class doc: a
/// failed write-behind persist here is likewise never silently dropped. The
/// mirror stays authoritative for reads (it isn't rolled back just because
/// the disk write failed), but the failure is logged AND published on
/// [writeErrors] so the app layer can detect a mirror/disk divergence.
class DriftForwardQueue implements ForwardQueue {
  final AppDatabase _db;
  final Duration expiry;
  final int maxBytes;
  final DateTime Function() _clock;
  final List<_Entry> _entries = [];
  Future<void> _writeChain = Future<void>.value();
  final StreamController<Object> _writeErrorsController =
      StreamController<Object>.broadcast();

  DriftForwardQueue(
    this._db, {
    this.expiry = const Duration(hours: 24),
    this.maxBytes = 50 * 1024 * 1024,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Broadcast stream of write-behind persist failures -- see the class doc
  /// section "Write-behind failures". Not part of [ForwardQueue]: an
  /// additive observability hook for the app layer.
  Stream<Object> get writeErrors => _writeErrorsController.stream;

  /// Releases resources held by this queue (currently just [writeErrors]'s
  /// underlying controller). Not part of [ForwardQueue] -- an optional
  /// shutdown hook; safe to skip for a queue that lives for the app's
  /// lifetime.
  Future<void> dispose() => _writeErrorsController.close();

  /// Hydrates the in-memory mirror from existing rows. Must be awaited
  /// before this store is used (e.g. wired into a `MeshRouter`).
  Future<void> init() async {
    final rows = await (_db.select(_db.forwardQueueRows)
          ..orderBy([(t) => OrderingTerm(expression: t.queuedAt)]))
        .get();
    _entries
      ..clear()
      ..addAll(rows.map((r) => _Entry(
            r.packetId,
            DeviceId.fromHex(r.recipientId),
            Uint8List.fromList(r.packetBytes),
            // isUtc: true — see the note in drift_contact_store.dart's
            // `_toContact`: reconstructing as UTC keeps DateTime equality
            // consistent with the millis-based instant actually stored.
            DateTime.fromMillisecondsSinceEpoch(r.queuedAt, isUtc: true),
          )));
  }

  /// Awaits all writes scheduled so far. Not part of [ForwardQueue] — a
  /// test/shutdown hook to know persistence has actually completed.
  Future<void> flush() => _writeChain;

  void _scheduleWrite(Future<void> Function() op) {
    _writeChain = _writeChain.then((_) => op()).catchError((Object e, StackTrace st) {
      developer.log('DriftForwardQueue write failed: $e',
          name: 'DriftForwardQueue', error: e, stackTrace: st);
      if (!_writeErrorsController.isClosed) {
        _writeErrorsController.add(e);
      }
    });
  }

  /// Prunes expired/over-cap entries from the mirror (same rule as
  /// [InMemoryForwardQueue]) and schedules the matching DB deletes.
  void _prune() {
    final now = _clock();
    final removedIds = <String>[];
    _entries.removeWhere((e) {
      final expired = now.difference(e.queuedAt) > expiry;
      if (expired) removedIds.add(e.packetId);
      return expired;
    });
    while (totalBytes > maxBytes && _entries.isNotEmpty) {
      removedIds.add(_entries.removeAt(0).packetId);
    }
    if (removedIds.isNotEmpty) {
      _scheduleWrite(() => (_db.delete(_db.forwardQueueRows)
            ..where((t) => t.packetId.isIn(removedIds)))
          .go());
    }
  }

  @override
  void enqueue(DeviceId recipient, Uint8List packetBytes) {
    final now = _clock();
    final entry = _Entry(_newPacketId(), recipient, packetBytes, now);
    _entries.add(entry);
    _prune();
    if (_entries.contains(entry)) {
      // Survived pruning: persist it. (If it was itself evicted above —
      // e.g. it alone exceeds the byte cap — there is nothing to persist.)
      _scheduleWrite(() => _db.into(_db.forwardQueueRows).insert(
            ForwardQueueRowsCompanion.insert(
              packetId: entry.packetId,
              recipientId: recipient.hex,
              packetBytes: packetBytes,
              queuedAt: now.millisecondsSinceEpoch,
              expiresAt: now.add(expiry).millisecondsSinceEpoch,
            ),
          ));
    }
  }

  @override
  List<Uint8List> takeFor(DeviceId recipient) {
    _prune();
    final taken = _entries.where((e) => e.recipient == recipient).toList();
    _entries.removeWhere((e) => e.recipient == recipient);
    if (taken.isNotEmpty) {
      final ids = taken.map((e) => e.packetId).toList();
      _scheduleWrite(() => (_db.delete(_db.forwardQueueRows)
            ..where((t) => t.packetId.isIn(ids)))
          .go());
    }
    return taken.map((e) => e.packetBytes).toList();
  }

  @override
  int get totalBytes =>
      _entries.fold(0, (sum, e) => sum + e.packetBytes.length);
}
