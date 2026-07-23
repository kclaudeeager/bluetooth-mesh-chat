import 'dart:async';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'package:drift/drift.dart' show InsertMode, Value;

import '../core/identity/device_id.dart';
import '../core/mesh/contact_store.dart';
import '../core/protocol/announce_payload.dart';
import 'app_database.dart' hide Contact;
import 'app_database.dart' as drift_row show Contact;

/// A contact's verification state (spec §5): whether the user has manually
/// confirmed its fingerprint (e.g. via the QR show/scan flow), and when its
/// Ed25519 key last changed, if ever.
///
/// This is kept OUT of the core [Contact] domain type on purpose: that type
/// is what `MeshRouter` (a `lib/core` component we must not touch) is typed
/// against, and it has no need for UI-only trust bookkeeping. UI code reads
/// this instead via [DriftContactStore.watchVerification].
class ContactVerification {
  final bool verified;
  final DateTime? keyChangedAt;

  const ContactVerification({required this.verified, this.keyChangedAt});
}

/// Internal (mirror-only) record of a contact's verification bookkeeping --
/// not exposed directly; see [ContactVerification] for the public shape.
class _VerificationMeta {
  final bool verified;
  final DateTime? keyChangedAt;

  const _VerificationMeta({required this.verified, this.keyChangedAt});
}

bool _publicKeyEquals(Uint8List a, Uint8List b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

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
///
/// ## Write-behind failures (P5 Task 4 / P2b deferred review)
///
/// A write-behind persist can fail (full disk, corrupted file, etc). When
/// it does, the mirror has already been updated and stays authoritative for
/// reads -- this class never "undoes" a mirror update because its matching
/// disk write failed -- but the failure must not be silently swallowed,
/// or the mirror and disk quietly diverge with no signal (data loss is only
/// discovered, if ever, on the next app launch when the mirror re-hydrates
/// from disk without the lost write). Every write failure is therefore
/// both logged (as before) AND published on [writeErrors], a broadcast
/// stream callers (the composition root / app layer) can subscribe to in
/// order to surface a "your data may not have saved" signal to the user.
/// [writeErrors] has no buffering (broadcast, not a queue): a failure that
/// occurs with no current listener is still logged but not replayable.
///
/// ## Key-change detection + verification (spec §5, Phase 2b Task 5)
///
/// `verified`/`keyChangedAt` are additive columns nobody wrote before this
/// task. Because [upsertFromAnnounce]'s write uses `InsertMode.insertOrReplace`
/// (it replaces the ENTIRE row, to keep the write a single statement), simply
/// leaving those columns out of the companion would silently reset them to
/// their defaults (`false`/`null`) on every single re-announce -- not just on
/// an actual key change. To avoid that, this class keeps a second in-memory
/// mirror, [_verificationByHex], hydrated in [init] and updated synchronously
/// in [upsertFromAnnounce]/[setVerified], and every write explicitly carries
/// forward (or intentionally resets) those two columns:
/// - **Unchanged key** (including a brand-new contact's first announce):
///   `verified`/`keyChangedAt` are carried forward unchanged.
/// - **Changed key** (a contact already existed under this fingerprint with
///   a DIFFERENT stored Ed25519 key): `verified` is forced back to `false`
///   and `keyChangedAt` is stamped with the current time -- per spec §5,
///   "a contact's key changing triggers a prominent warning and clears
///   verified".
class DriftContactStore implements ContactStore {
  final AppDatabase _db;
  final DateTime Function() _clock;
  final Map<String, Contact> _byHex = {};
  final Map<String, _VerificationMeta> _verificationByHex = {};
  Future<void> _writeChain = Future<void>.value();
  final StreamController<Object> _writeErrorsController =
      StreamController<Object>.broadcast();

  DriftContactStore(this._db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  /// Broadcast stream of write-behind persist failures -- see the class doc
  /// section "Write-behind failures". Not part of [ContactStore]: an
  /// additive observability hook for the app layer.
  Stream<Object> get writeErrors => _writeErrorsController.stream;

  /// Releases resources held by this store (currently just [writeErrors]'s
  /// underlying controller). Not part of [ContactStore] -- an optional
  /// shutdown hook; safe to skip for a store that lives for the app's
  /// lifetime.
  Future<void> dispose() => _writeErrorsController.close();

  /// Hydrates the in-memory mirrors from existing rows. Must be awaited
  /// before this store is used (e.g. wired into a `MeshRouter`).
  Future<void> init() async {
    final rows = await _db.select(_db.contacts).get();
    _byHex
      ..clear()
      ..addEntries(rows.map((r) => MapEntry(r.fingerprint, _toContact(r))));
    _verificationByHex
      ..clear()
      ..addEntries(rows.map((r) => MapEntry(r.fingerprint, _toMeta(r))));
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

  _VerificationMeta _toMeta(drift_row.Contact r) => _VerificationMeta(
        verified: r.verified,
        keyChangedAt: r.keyChangedAt == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(r.keyChangedAt!, isUtc: true),
      );

  /// Schedules [op] to run after every previously-scheduled write, in the
  /// order scheduled, and returns a `Future` that completes (or errors) with
  /// THAT specific op's own outcome. A write failure is always logged AND
  /// published on [writeErrors] (so a later-queued write is never silently
  /// dropped by an unhandled rejection breaking the chain, and the failure
  /// itself is never silently dropped either), independent of whether the
  /// caller of this method awaits the returned `Future` or discards it.
  Future<void> _appendWrite(Future<void> Function() op) {
    final result = _writeChain.then((_) => op());
    _writeChain = result.catchError((Object e, StackTrace st) {
      developer.log('DriftContactStore write failed: $e',
          name: 'DriftContactStore', error: e, stackTrace: st);
      if (!_writeErrorsController.isClosed) {
        _writeErrorsController.add(e);
      }
    });
    return result;
  }

  @override
  void upsertFromAnnounce(DeviceId id, AnnouncePayload payload) {
    final now = _clock();
    final existing = _byHex[id.hex];
    final keyChanged = existing != null &&
        !_publicKeyEquals(existing.ed25519PublicKey, payload.ed25519PublicKey);

    final previousMeta = _verificationByHex[id.hex];
    final DateTime? keyChangedAt;
    final bool verified;
    if (keyChanged) {
      // Spec §5: a contact's key changing clears "verified" and flags a
      // warning (surfaced by the UI via [watchVerification]).
      keyChangedAt = now;
      verified = false;
    } else {
      keyChangedAt = previousMeta?.keyChangedAt;
      verified = previousMeta?.verified ?? false;
    }
    _verificationByHex[id.hex] =
        _VerificationMeta(verified: verified, keyChangedAt: keyChangedAt);

    _byHex[id.hex] = Contact(
      id: id,
      ed25519PublicKey: payload.ed25519PublicKey,
      x25519PublicKey: payload.x25519PublicKey,
      displayName: payload.displayName,
      lastSeenAt: now,
    );
    _appendWrite(() => _db.into(_db.contacts).insert(
          ContactsCompanion.insert(
            fingerprint: id.hex,
            ed25519Pub: payload.ed25519PublicKey,
            x25519Pub: payload.x25519PublicKey,
            displayName: payload.displayName,
            lastSeenAt: now.millisecondsSinceEpoch,
            verified: Value(verified),
            keyChangedAt: Value(keyChangedAt?.millisecondsSinceEpoch),
          ),
          mode: InsertMode.insertOrReplace,
        ));
  }

  /// Sets whether [id]'s contact is manually verified (e.g. the user scanned
  /// their QR code and it matched) — updates the in-memory mirror
  /// immediately and awaits the durable write, so callers (UI actions, or a
  /// test) can rely on the change having reached the database once this
  /// `Future` completes.
  ///
  /// Not part of [ContactStore]: this is a UI-triggered action, not
  /// something `MeshRouter` ever calls, so there is no requirement it stay
  /// synchronous.
  Future<void> setVerified(DeviceId id, bool verified) {
    final previous = _verificationByHex[id.hex];
    _verificationByHex[id.hex] = _VerificationMeta(
      verified: verified,
      keyChangedAt: previous?.keyChangedAt,
    );
    return _appendWrite(
      () => (_db.update(_db.contacts)
            ..where((t) => t.fingerprint.equals(id.hex)))
          .write(ContactsCompanion(verified: Value(verified))),
    );
  }

  /// Reactive per-contact verification state (see [ContactVerification]) --
  /// `null` while the contact doesn't exist (yet). Backed directly by a
  /// drift `.watchSingleOrNull()` query, so it updates on every change made
  /// through this store (a new [upsertFromAnnounce] detecting a key change,
  /// or [setVerified]), without polling.
  ///
  /// Not part of [ContactStore] — an additive read path the UI (Phase 2b
  /// Task 5's Contact Detail screen) uses directly.
  Stream<ContactVerification?> watchVerification(DeviceId id) {
    return (_db.select(_db.contacts)
          ..where((t) => t.fingerprint.equals(id.hex)))
        .watchSingleOrNull()
        .map((row) => row == null ? null : _toMeta(row)._toVerification());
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

extension on _VerificationMeta {
  ContactVerification _toVerification() =>
      ContactVerification(verified: verified, keyChangedAt: keyChangedAt);
}
