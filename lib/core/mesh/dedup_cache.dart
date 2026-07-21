import 'dart:collection';
import 'dart:typed_data';

/// Seen-message cache for flood dedup (spec §8): LRU, capacity 10 000,
/// 12 h expiry. Keys are 8-byte message ids.
class DedupCache {
  final int capacity;
  final Duration expiry;
  final DateTime Function() _clock;

  // hex key → insertion time; LinkedHashMap preserves insertion order (LRU).
  final LinkedHashMap<String, DateTime> _entries = LinkedHashMap();

  DedupCache({
    this.capacity = 10000,
    this.expiry = const Duration(hours: 12),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static String _key(Uint8List messageId) =>
      messageId.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Returns true if [messageId] was already seen (fresh), false if new.
  /// New and expired ids are (re)inserted with the current time.
  bool checkAndAdd(Uint8List messageId) {
    final key = _key(messageId);
    final now = _clock();
    final seenAt = _entries[key];
    if (seenAt != null && now.difference(seenAt) < expiry) {
      return true;
    }
    _entries.remove(key); // drop expired entry (if any) before re-insert
    _entries[key] = now;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
    return false;
  }

  int get length => _entries.length;
}
