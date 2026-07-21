import 'dart:typed_data';

import '../identity/device_id.dart';

class _Entry {
  final DeviceId recipient;
  final Uint8List packetBytes;
  final DateTime queuedAt;
  _Entry(this.recipient, this.packetBytes, this.queuedAt);
}

/// Store-and-forward queue (spec §8): hold DMs for known-but-unreachable
/// contacts; 24 h expiry, 50 MB cap, oldest evicted first.
/// In-memory for Phase 1; Phase 2 adds a drift-backed implementation.
class ForwardQueue {
  final Duration expiry;
  final int maxBytes;
  final DateTime Function() _clock;
  final List<_Entry> _entries = [];

  ForwardQueue({
    this.expiry = const Duration(hours: 24),
    this.maxBytes = 50 * 1024 * 1024,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  void _prune() {
    final now = _clock();
    _entries.removeWhere((e) => now.difference(e.queuedAt) > expiry);
    while (totalBytes > maxBytes && _entries.isNotEmpty) {
      _entries.removeAt(0);
    }
  }

  void enqueue(DeviceId recipient, Uint8List packetBytes) {
    _entries.add(_Entry(recipient, packetBytes, _clock()));
    _prune();
  }

  List<Uint8List> takeFor(DeviceId recipient) {
    _prune();
    final taken = _entries
        .where((e) => e.recipient == recipient)
        .map((e) => e.packetBytes)
        .toList();
    _entries.removeWhere((e) => e.recipient == recipient);
    return taken;
  }

  int get totalBytes =>
      _entries.fold(0, (sum, e) => sum + e.packetBytes.length);
}
