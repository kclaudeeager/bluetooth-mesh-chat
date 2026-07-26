import 'dart:typed_data';

import 'package:bluetooth_chat/ui/chat/pre_send_media_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A minimal valid 1x1 PNG so the image preview's `Image.memory` has real
/// bytes to hold (the widget is in the tree immediately; we never await decode).
const _png = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, //
  0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00,
  0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x62,
  0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4,
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

void main() {
  Uint8List bytesOf(int n) =>
      Uint8List.fromList(List.generate(n, (i) => i % 256));

  testWidgets(
      'non-image: shows a file tile + caption field, and hides the view-once '
      'toggle when the mime does not support it', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PreSendMediaSheet(
          bytes: bytesOf(10),
          name: 'doc.bin',
          mime: 'application/octet-stream',
          canViewOnce: false,
          defaultViewOnce: true,
        ),
      ),
    ));

    expect(find.byKey(const Key('pre-send-file-tile')), findsOneWidget);
    expect(find.byKey(const Key('pre-send-caption-field')), findsOneWidget);
    expect(
        find.byKey(const Key('pre-send-view-once-toggle')), findsNothing);
    expect(find.byKey(const Key('pre-send-image-preview')), findsNothing);
  });

  testWidgets(
      'image: renders the image preview; view-once toggle is shown and '
      'defaults to the Settings value', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PreSendMediaSheet(
          bytes: Uint8List.fromList(_png),
          name: 'a.png',
          mime: 'image/png',
          canViewOnce: true,
          defaultViewOnce: true,
        ),
      ),
    ));

    expect(find.byKey(const Key('pre-send-image-preview')), findsOneWidget);
    final toggle = tester.widget<SwitchListTile>(
        find.byKey(const Key('pre-send-view-once-toggle')));
    expect(toggle.value, isTrue); // pre-filled from defaultViewOnce
  });

  testWidgets(
      'the toggle stays OFF when the Settings default is off, even for a '
      'view-once-capable mime', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PreSendMediaSheet(
          bytes: Uint8List.fromList(_png),
          name: 'a.png',
          mime: 'image/png',
          canViewOnce: true,
          defaultViewOnce: false,
        ),
      ),
    ));
    final toggle = tester.widget<SwitchListTile>(
        find.byKey(const Key('pre-send-view-once-toggle')));
    expect(toggle.value, isFalse);
  });

  testWidgets(
      'Send returns the chosen view-once flag + trimmed caption', (tester) async {
    PreSendResult? result;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await PreSendMediaSheet.show(
                context,
                bytes: bytesOf(10),
                name: 'a.pdf',
                mime: 'application/pdf',
                canViewOnce: true,
                defaultViewOnce: false,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Flip view-once on and type a padded caption.
    await tester.tap(find.byKey(const Key('pre-send-view-once-toggle')));
    await tester.pump();
    await tester.enterText(
        find.byKey(const Key('pre-send-caption-field')), '  hello  ');
    await tester.tap(find.byKey(const Key('pre-send-send')));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.viewOnce, isTrue);
    expect(result!.caption, 'hello'); // trimmed
  });

  testWidgets('Discard returns null', (tester) async {
    PreSendResult? result;
    var called = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              called = true;
              result = await PreSendMediaSheet.show(
                context,
                bytes: bytesOf(10),
                name: 'a.pdf',
                mime: 'application/pdf',
                canViewOnce: true,
                defaultViewOnce: false,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pre-send-discard')));
    await tester.pumpAndSettle();

    expect(called, isTrue);
    expect(result, isNull);
  });
}
