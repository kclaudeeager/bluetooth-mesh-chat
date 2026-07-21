import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:drift/drift.dart' show InsertMode;

import '../core/identity/device_id.dart';
import '../core/mesh/contact_store.dart';
import '../core/protocol/announce_payload.dart';
import 'app_database.dart' hide Contact;
import 'app_database.dart' as drift_row show Contact;

/// Durable, drift-backed [ContactStore].
///
/// ## Sync-interface-over-async-storage design
///
/// [ContactStore]'s methods are synchronous (spec-driven: `MeshRouter` calls
/// `byId`/`ed25519For`/etc. inline, mid-packet-handling, and must not become
/// `async` — that would ripple `Future`s through the whole router). Drift is
/// async. To reconcile the two without touching `MeshRouter`, this class
/// keeps an **in-memory mirror** (`Map<String, Contact>`, same shape as
/// [InMemoryContactStore]) that every synchronous read goes through, and
/// **write-behind**s each mutation to the database:
///
/// - [upsertFromAnnounce] updates the mirror immediately (so an immediately
///   following [byId]/[ed25519For]/etc. call in the same synchronous turn
///   already sees it), then enqueues an async insert-or-replace onto an
///   internal `Future` chain so writes to the DB happen in order and don't
///   race each other.
/// - [init] must be awaited once, before the store is wired into a
///   `MeshRouter`, to hydrate the mirror from any rows already on disk
///   (app restart / process re-open).
/// - [flush] (not part of the [ContactStore] interface — an extra hook for
///   callers/tests) awaits the current tail of the write chain, so a test
///   can prove data actually reached the database before asserting on a
///   freshly-constructed store over the same `AppDatabase`.
///
/// This trades a small window (a crash between the mirror update and the
/// write-behind completing loses that one update) for keeping `MeshRouter`
/// fully synchronous. Given contacts are re-learned from the next ANNOUNCE
/// on reconnect, that window is acceptable for this app.
class DriftContactStore implements ContactStore {
  final AppDatabase _db;
  final DateTime Function() _clock;
  final Map<String, Contact> _byHex = {};
  Future<void> _writeChain = Future<void>.value();

  DriftContactStore(this._db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  /// Hydrates the in-memory mirror from existing rows. Must be awaited
  /// before this store is used (e.g. wired into a `MeshRouter`).
  Future<void> init() async {
    final rows = await _db.select(_db.contacts).get();
    _byHex
      ..clear()
      ..addEntries(rows.map((r) => MapEntry(r.fingerprint, _toContact(r))));
  }

  /// Awaits all writes scheduled so far. Not part of [ContactStore] — a
  /// test/shutdown hook to know persistence has actually completed.
  Future<void> flush() => _writeChain;

  Contact _toContact(drift_row.Contact r) => Contact(
        id: DeviceId.fromHex(r.fingerprint),
        ed25519PublicKey: Uint8List.fromList(r.ed25519Pub),
        x25519PublicKey: Uint8List.fromList(r.x25519Pub),
        displayName: r.displayName,
        // isUtc: true — timestamps are stored as unix-epoch millis (an
        // instant with no zone of its own); reconstructing as UTC keeps
        // DateTime equality consistent with a `clock: () => DateTime.utc(...)`
        // as used by tests (Dart's DateTime.== considers the UTC/local flag,
        // not just the underlying instant).
        lastSeenAt:
            DateTime.fromMillisecondsSinceEpoch(r.lastSeenAt, isUtc: true),
      );

  void _scheduleWrite(Future<void> Function() op) {
    _writeChain = _writeChain.then((_) => op()).catchError((Object e, StackTrace st) {
      developer.log('DriftContactStore write failed: $e',
          name: 'DriftContactStore', error: e, stackTrace: st);
    });
  }

  @override
  void upsertFromAnnounce(DeviceId id, AnnouncePayload payload) {
    final now = _clock();
    _byHex[id.hex] = Contact(
      id: id,
      ed25519PublicKey: payload.ed25519PublicKey,
      x25519PublicKey: payload.x25519PublicKey,
      displayName: payload.displayName,
      lastSeenAt: now,
    );
    _scheduleWrite(() => _db.into(_db.contacts).insert(
          ContactsCompanion.insert(
            fingerprint: id.hex,
            ed25519Pub: payload.ed25519PublicKey,
            x25519Pub: payload.x25519PublicKey,
            displayName: payload.displayName,
            lastSeenAt: now.millisecondsSinceEpoch,
          ),
          mode: InsertMode.insertOrReplace,
        ));
  }

  @override
  Contact? byId(DeviceId id) => _byHex[id.hex];
  @override
  Uint8List? ed25519For(DeviceId id) => _byHex[id.hex]?.ed25519PublicKey;
  @override
  Uint8List? x25519For(DeviceId id) => _byHex[id.hex]?.x25519PublicKey;
  @override
  DateTime? lastSeen(DeviceId id) => _byHex[id.hex]?.lastSeenAt;
  @override
  List<Contact> get all => List.unmodifiable(_byHex.values);
}
