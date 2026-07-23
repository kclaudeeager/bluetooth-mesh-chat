import 'package:bluetooth_low_energy/bluetooth_low_energy.dart'
    show BluetoothLowEnergyState;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';

/// On-screen Bluetooth diagnostics: the live Bluetooth radio status (see
/// [bleRadioStateProvider]) plus a live, scrollable view of every BLE
/// diagnostic log line (see [bleLogProvider] / `lib/transport/ble/ble_log.dart`).
///
/// ## Why this screen exists
/// `BleTransport` already logs every meaningful step via `developer.log`,
/// but that output does not reliably surface when the app is launched from
/// Xcode (it only reaches Xcode's own console for `flutter run`/`flutter
/// attach`). This screen renders the SAME lines (see
/// `BleTransport._log`/[BleLogSink]) directly in the app, so a user can
/// read or screenshot them straight off the device -- no native console
/// needed.
///
/// Reachable from `HomeScreen` via the AppBar icon keyed
/// `home-ble-diagnostics-button`.
class BleDiagnosticsScreen extends ConsumerStatefulWidget {
  const BleDiagnosticsScreen({super.key});

  @override
  ConsumerState<BleDiagnosticsScreen> createState() =>
      _BleDiagnosticsScreenState();
}

class _BleDiagnosticsScreenState extends ConsumerState<BleDiagnosticsScreen> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    // Land at the newest entry on first open, same as every later append.
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Jumps the list to its newest (bottom-most) entry once the frame that
  /// added it has been laid out -- scheduled via a post-frame callback so
  /// [ScrollController.position] is guaranteed to exist and already reflect
  /// the new content's extent.
  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  Future<void> _copy(List<String> lines) async {
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Copied BLE log to clipboard')));
  }

  void _clear() {
    ref.read(bleLogSinkProvider).clear();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final stateAsync = ref.watch(bleRadioStateProvider);
    final logAsync = ref.watch(bleLogProvider);
    final lines = logAsync.value ?? const <String>[];

    // Auto-scroll to the newest entry whenever the log changes (a line is
    // appended, or the buffer is cleared).
    ref.listen<AsyncValue<List<String>>>(bleLogProvider, (previous, next) {
      if (next.hasValue) _scrollToBottom();
    });

    return Scaffold(
      key: const Key('ble-diagnostics-screen'),
      appBar: AppBar(
        title: const Text('Bluetooth diagnostics'),
        actions: [
          IconButton(
            key: const Key('ble-diagnostics-copy-button'),
            icon: const Icon(Icons.copy),
            tooltip: 'Copy log',
            onPressed: () => _copy(lines),
          ),
          IconButton(
            key: const Key('ble-diagnostics-clear-button'),
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Clear log',
            onPressed: _clear,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(
                  Icons.bluetooth,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Status: ${_statusLabel(stateAsync.value)}',
                    key: const Key('ble-diagnostics-status'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: lines.isEmpty
                ? Center(
                    key: const Key('ble-diagnostics-empty-state'),
                    child: Text(
                      'No BLE log entries yet',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    key: const Key('ble-diagnostics-log-list'),
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    itemCount: lines.length,
                    itemBuilder: (context, index) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1),
                      child: Text(
                        lines[index],
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontFamilyFallback: const ['monospace'],
                          fontSize: 12,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Human-readable status label for the diagnostics screen's status row.
/// Deliberately independent of `HomeScreen`'s private banner strings (kept
/// simple, and this screen's audience is a developer/debugger, not the
/// end-user banner's audience).
String _statusLabel(BluetoothLowEnergyState? state) {
  return switch (state) {
    BluetoothLowEnergyState.poweredOn =>
      'Bluetooth on — searching for devices',
    BluetoothLowEnergyState.poweredOff => 'Bluetooth off',
    BluetoothLowEnergyState.unauthorized => 'Bluetooth permission needed',
    BluetoothLowEnergyState.unsupported =>
      'Bluetooth unsupported on this device',
    BluetoothLowEnergyState.unknown => 'Bluetooth state unknown',
    null => 'Bluetooth unavailable',
  };
}
