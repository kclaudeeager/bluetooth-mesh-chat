import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/transport/ble/ble_log.dart';
import 'package:bluetooth_chat/ui/diagnostics/ble_diagnostics_screen.dart';
import 'package:bluetooth_low_energy/bluetooth_low_energy.dart'
    show BluetoothLowEnergyState;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_harness.dart';

/// Widget tests for the on-screen Bluetooth diagnostics panel
/// (`lib/ui/diagnostics/ble_diagnostics_screen.dart`).
///
/// [bleLogSinkProvider] is always overridden with a fresh, pre-seeded
/// [BleLogSink] instance (never the process-wide [BleLogSink.instance]), so
/// these tests are hermetic and never depend on -- or leak state into --
/// the real singleton. [bleRadioStateProvider] is likewise overridden
/// directly with a fixed value, exactly like `home_screen_test.dart`'s
/// "Bluetooth status banner" group -- neither `transportProvider` nor a
/// real `BleTransport` is ever constructed here.
void main() {
  Future<BleLogSink> pumpDiagnostics(
    WidgetTester tester, {
    List<String> seedLines = const [],
    BluetoothLowEnergyState? state = BluetoothLowEnergyState.poweredOn,
  }) async {
    final sink = BleLogSink();
    for (final line in seedLines) {
      sink.add(line);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...await testOverrides(),
          bleLogSinkProvider.overrideWithValue(sink),
          bleRadioStateProvider.overrideWith((ref) => Stream.value(state)),
        ],
        child: const MaterialApp(home: BleDiagnosticsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return sink;
  }

  testWidgets(
    'renders the current status and every seeded log line',
    (tester) async {
      await pumpDiagnostics(
        tester,
        seedLines: ['[start] entered', '[central] peripheral discovered: abc'],
      );

      expect(find.byKey(const Key('ble-diagnostics-screen')), findsOneWidget);
      expect(
        find.textContaining('Bluetooth on — searching for devices'),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.data?.contains('[start] entered') ?? false),
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.data?.contains(
                    '[central] peripheral discovered: abc',
                  ) ??
                  false),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('ble-diagnostics-empty-state')), findsNothing);
    },
  );

  testWidgets('shows an empty state when the log has no lines', (
    tester,
  ) async {
    await pumpDiagnostics(tester);

    expect(find.byKey(const Key('ble-diagnostics-empty-state')), findsOneWidget);
  });

  testWidgets(
    'Copy button copies every seeded log line to the clipboard',
    (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (methodCall) async {
          if (methodCall.method == 'Clipboard.setData') {
            copiedText = (methodCall.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      await pumpDiagnostics(
        tester,
        seedLines: ['[start] entered', '[start] both managers poweredOn'],
      );

      expect(find.byKey(const Key('ble-diagnostics-copy-button')), findsOneWidget);
      await tester.tap(find.byKey(const Key('ble-diagnostics-copy-button')));
      await tester.pumpAndSettle();

      expect(copiedText, isNotNull);
      expect(copiedText, contains('[start] entered'));
      expect(copiedText, contains('[start] both managers poweredOn'));
    },
  );

  testWidgets('Clear button empties the log', (tester) async {
    final sink = await pumpDiagnostics(
      tester,
      seedLines: ['[start] entered'],
    );

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text && (widget.data?.contains('[start] entered') ?? false),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('ble-diagnostics-clear-button')));
    await tester.pumpAndSettle();

    expect(sink.lines, isEmpty);
    expect(find.byKey(const Key('ble-diagnostics-empty-state')), findsOneWidget);
  });
}
