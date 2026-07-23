import 'dart:async';

import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/ui/share/share_screen.dart';
import 'package:bluetooth_chat/web_share/network_address.dart';
import 'package:bluetooth_chat/web_share/share_session.dart';
import 'package:bluetooth_chat/web_share/web_share_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_harness.dart';

/// Scriptable [WebShareService] stand-in for widget tests: never binds a
/// real socket. [start] returns [scriptedSession] (defaulting to a fixed,
/// deterministic session built from the caller's args) and records
/// [stopCallCount]; [emit] lets a test push a follow-up [ShareSession]
/// snapshot (e.g. an incremented `downloadCount`) onto [updates], mirroring
/// how the real service republishes the same mutated session on every
/// download.
class _FakeWebShareService implements WebShareService {
  ShareSession? scriptedSession;
  int stopCallCount = 0;
  int startCallCount = 0;
  final _controller = StreamController<ShareSession>.broadcast();

  @override
  Stream<ShareSession> get updates => _controller.stream;

  @override
  Future<ShareSession> start({
    required String host,
    required List<ShareFile> files,
    Duration ttl = const Duration(minutes: 5),
    int Function()? portPicker,
    String Function()? tokenGen,
  }) async {
    startCallCount++;
    return scriptedSession ??
        ShareSession(
          id: 'fixed-id',
          token: 'fixed-token',
          port: 8080,
          host: host,
          files: files,
        );
  }

  @override
  Future<void> stop() async {
    stopCallCount++;
  }

  void emit(ShareSession session) => _controller.add(session);

  void dispose() => _controller.close();
}

ShareFile _shareFile(String name, {int size = 3}) => ShareFile(
  name: name,
  mime: 'text/plain',
  size: size,
  readBytes: () async => List<int>.filled(size, 0),
);

void main() {
  testWidgets(
    'no usable network shows the guidance panel; Retry re-checks the '
    'network and, once it is usable, advances to the sharing view',
    (tester) async {
      final fakeNetwork = FakeNetworkAddressProvider(null);
      final fakeService = _FakeWebShareService();
      addTearDown(fakeService.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...testOverrides(),
            networkAddressProvider.overrideWithValue(fakeNetwork),
            webShareServiceProvider.overrideWithValue(fakeService),
          ],
          child: MaterialApp(
            home: ShareScreen(
              debugPickShareFiles: () async => [_shareFile('report.txt')],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('share-screen')), findsOneWidget);
      expect(find.byKey(const Key('share-pick-button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('share-pick-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('share-no-network')), findsOneWidget);
      expect(find.byKey(const Key('share-retry-button')), findsOneWidget);
      expect(find.byKey(const Key('share-qr')), findsNothing);

      // Network becomes usable -- Retry should now advance to sharing.
      fakeNetwork.result = const NetworkAddress(
        ip: '192.168.1.23',
        kind: NetworkKind.wifi,
      );

      await tester.tap(find.byKey(const Key('share-retry-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('share-no-network')), findsNothing);
      expect(find.byKey(const Key('share-qr')), findsOneWidget);
      expect(fakeService.startCallCount, 1);
    },
  );

  testWidgets(
    'a usable wifi address starts a share and shows QR + URL + file list + '
    'a live download counter; an emitted session update refreshes the '
    'counter; Stop calls the service stop and returns to the pick view',
    (tester) async {
      final fakeNetwork = FakeNetworkAddressProvider(
        const NetworkAddress(ip: '10.0.0.9', kind: NetworkKind.wifi),
      );
      final fakeService = _FakeWebShareService();
      addTearDown(fakeService.dispose);
      final scriptedSession = ShareSession(
        id: 'sess-1',
        token: 'tok-1',
        port: 9000,
        host: '10.0.0.9',
        files: [_shareFile('photo.jpg', size: 2048)],
      );
      fakeService.scriptedSession = scriptedSession;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...testOverrides(),
            networkAddressProvider.overrideWithValue(fakeNetwork),
            webShareServiceProvider.overrideWithValue(fakeService),
          ],
          child: MaterialApp(
            home: ShareScreen(
              debugPickShareFiles: () async => [_shareFile('photo.jpg')],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('share-pick-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('share-qr')), findsOneWidget);
      expect(
        find.byKey(const Key('share-url')),
        findsOneWidget,
      );
      expect(
        find.text(scriptedSession.baseUrl.toString()),
        findsOneWidget,
      );
      expect(find.text('photo.jpg'), findsOneWidget);
      expect(find.byKey(const Key('share-download-count')), findsOneWidget);
      expect(find.text('0 downloads'), findsOneWidget);
      expect(find.byKey(const Key('share-stop-button')), findsOneWidget);
      // stop() was called once before start() (the shared-service
      // stop-before-start posture), not zero times.
      expect(fakeService.stopCallCount, 1);

      // Simulate a download: the real service mutates downloadCount in
      // place and re-emits the SAME session; mirror that here.
      scriptedSession.downloadCount = 2;
      fakeService.emit(scriptedSession);
      await tester.pumpAndSettle();

      expect(find.text('2 downloads'), findsOneWidget);

      await tester.tap(find.byKey(const Key('share-stop-button')));
      await tester.pumpAndSettle();

      expect(fakeService.stopCallCount, 2);
      expect(find.byKey(const Key('share-pick-button')), findsOneWidget);
      expect(find.byKey(const Key('share-qr')), findsNothing);
    },
  );
}
