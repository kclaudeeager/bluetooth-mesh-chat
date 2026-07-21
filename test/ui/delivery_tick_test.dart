import 'package:bluetooth_chat/ui/widgets/delivery_tick.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pure widget tests for [DeliveryTick]: each `Message.status` must map to
/// exactly the expected icon, with no provider/BuildContext dependency
/// beyond a [MaterialApp] (for [Theme]).
void main() {
  Future<void> pumpTick(
    WidgetTester tester,
    String status, {
    VoidCallback? onRetry,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeliveryTick(status: status, onRetry: onRetry),
        ),
      ),
    );
  }

  testWidgets('sending renders a clock/schedule icon', (tester) async {
    await pumpTick(tester, 'sending');

    expect(find.byKey(const Key('delivery-tick-sending')), findsOneWidget);
    expect(find.byIcon(Icons.schedule), findsOneWidget);
  });

  testWidgets('sent renders a single check icon', (tester) async {
    await pumpTick(tester, 'sent');

    expect(find.byKey(const Key('delivery-tick-sent')), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  testWidgets('delivered renders a double-check icon', (tester) async {
    await pumpTick(tester, 'delivered');

    expect(find.byKey(const Key('delivery-tick-delivered')), findsOneWidget);
    expect(find.byIcon(Icons.done_all), findsOneWidget);
  });

  testWidgets('failed renders an error icon and reports a tap via onRetry', (
    tester,
  ) async {
    var retried = false;
    await pumpTick(tester, 'failed', onRetry: () => retried = true);

    expect(find.byKey(const Key('delivery-tick-failed')), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);

    await tester.tap(find.byKey(const Key('delivery-tick-failed')));
    expect(retried, isTrue);
  });

  testWidgets('an unrecognized status renders an empty placeholder rather than '
      'crashing', (tester) async {
    await pumpTick(tester, 'received');

    expect(find.byKey(const Key('delivery-tick-unknown')), findsOneWidget);
  });
}
