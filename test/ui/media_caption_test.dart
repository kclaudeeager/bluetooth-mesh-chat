import 'package:bluetooth_chat/ui/chat/media_caption.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, String? caption) => tester.pumpWidget(
        MaterialApp(home: Scaffold(body: MediaCaption(caption))),
      );

  testWidgets('renders the caption text when present', (tester) async {
    await pump(tester, 'a nice photo');
    expect(find.text('a nice photo'), findsOneWidget);
  });

  testWidgets('renders nothing when the caption is null', (tester) async {
    await pump(tester, null);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('renders nothing when the caption is blank/whitespace',
      (tester) async {
    await pump(tester, '   ');
    expect(find.byType(Text), findsNothing);
  });
}
