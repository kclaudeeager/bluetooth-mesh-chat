import 'dart:async';

/// In-memory ring buffer of timestamped BLE diagnostic log lines.
///
/// ## Why this exists
/// `BleTransport` already logs every meaningful step via
/// `developer.log(..., name: 'BLE')`, but that output does not reliably
/// surface when the app is launched from Xcode (it only reaches Xcode's
/// native console for `flutter run`/`flutter attach`) -- so on a real
/// device debugged from Xcode there is no way to actually read it. This
/// class is the fix: a singleton, in-process log sink that
/// `BleTransport`'s logging helper writes to (in ADDITION to
/// `developer.log`, which is left in place for the `flutter run` case), so
/// the same trace can be rendered on-screen (see
/// `lib/ui/diagnostics/ble_diagnostics_screen.dart`) and read/screenshotted
/// directly off the device.
///
/// ## Ring buffer, not an unbounded log
/// [capacity] bounds memory use for a long-running debugging session: once
/// full, appending a new line evicts the oldest one rather than growing
/// forever.
///
/// ## Timestamp source
/// [DateTime.now()] is read inside [add] -- i.e. only here, at the moment a
/// UI-facing diagnostic line is recorded -- and NEVER inside any
/// test-reachable pure transport/core logic, so nothing in `lib/core`
/// becomes non-deterministic because of this sink.
class BleLogSink {
  BleLogSink();

  /// The process-wide sink instance. [BleTransport] always logs to this
  /// (see its `_log` helper); the diagnostics screen watches it via
  /// `bleLogSinkProvider` in `lib/app/providers.dart`. Tests that want an
  /// isolated, pre-seeded sink construct their own `BleLogSink()` instead
  /// of using this singleton and override that provider with it.
  static final BleLogSink instance = BleLogSink();

  /// Maximum number of retained lines.
  static const int capacity = 300;

  final List<String> _lines = [];
  final _controller = StreamController<List<String>>.broadcast();

  /// A snapshot of every currently retained line, oldest first. Returns an
  /// unmodifiable view so callers can't mutate internal state.
  List<String> get lines => List.unmodifiable(_lines);

  /// Emits the full [lines] snapshot every time a line is [add]ed or the
  /// buffer is [clear]ed. The diagnostics screen watches this for live
  /// updates; a fresh subscriber does NOT get replayed history from this
  /// stream alone -- read [lines] first for the initial snapshot (see
  /// `bleLogProvider`, which does exactly that).
  Stream<List<String>> get changes => _controller.stream;

  /// Appends [message], stamped with the current wall-clock time as
  /// `HH:MM:SS.mmm  <message>`, evicting the oldest line first if already
  /// at [capacity].
  void add(String message) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final timestamp =
        '${two(now.hour)}:${two(now.minute)}:${two(now.second)}.'
        '${now.millisecond.toString().padLeft(3, '0')}';
    _lines.add('$timestamp  $message');
    if (_lines.length > capacity) {
      _lines.removeAt(0);
    }
    _controller.add(lines);
  }

  /// Empties the buffer and notifies [changes] listeners with an empty
  /// snapshot.
  void clear() {
    _lines.clear();
    _controller.add(lines);
  }
}
