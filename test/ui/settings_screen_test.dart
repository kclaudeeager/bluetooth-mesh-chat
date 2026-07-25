import 'dart:async';
import 'dart:io';

import 'package:bluetooth_chat/app/preferences.dart';
import 'package:bluetooth_chat/app/providers.dart';
import 'package:bluetooth_chat/services/identity_store.dart';
import 'package:bluetooth_chat/ui/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_secure_storage.dart';
import 'test_harness.dart';

/// `IdentityStore`'s private secure-storage key -- duplicated the same way
/// `test/ui/root_gate_test.dart` does, to assert a reset really replaced
/// the blob.
const _identityKey = 'identity.v1';

/// A [FakeSecureStorage] whose [delete] calls block on a [Completer] until
/// [releaseDelete] is called.
///
/// [IdentityStore.reset] is nothing but two sequential `delete` calls, so
/// gating this one method deterministically parks `_confirmResetIdentity`'s
/// `await ref.read(identityStoreProvider).reset()` mid-flight -- letting a
/// test unmount `SettingsScreen` while that await is still pending, without
/// any real `Future.delayed` sleep or timing-dependent race.
class _GatedResetStorage extends FakeSecureStorage {
  final Completer<void> _gate = Completer<void>();

  void releaseDelete() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await _gate.future;
    return super.delete(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }
}

/// Widget tests for [SettingsScreen]: profile entry point, storage usage +
/// clear, appearance (theme mode), privacy toggles, and the danger-zone
/// destructive actions (each gated behind a confirm dialog).
void main() {
  Future<FakeSecureStorage> seededStorage({String name = 'Alice'}) async {
    final storage = FakeSecureStorage();
    final store = IdentityStore(storage);
    await store.loadOrCreate(defaultDisplayName: () => name);
    return storage;
  }

  late Directory filesDir;

  setUp(() {
    filesDir = Directory.systemTemp.createTempSync('settings_screen_test');
  });

  tearDown(() {
    if (filesDir.existsSync()) filesDir.deleteSync(recursive: true);
  });

  /// Plants [size] zero-bytes as a fake received file, synchronously (all
  /// test-side disk I/O here is sync so nothing awaits real I/O inside the
  /// widget-test zone), matching `FileStorage`'s on-disk layout
  /// (`<base>/received/<file>`).
  void seedReceivedFile(String name, int size) {
    final received = Directory(
      '${filesDir.path}${Platform.pathSeparator}received',
    )..createSync(recursive: true);
    File(
      '${received.path}${Platform.pathSeparator}$name',
    ).writeAsBytesSync(List.filled(size, 0));
  }

  /// Sync mirror of `FileStorage.receivedBytesUsed`.
  int receivedBytesOnDisk() {
    final received = Directory(
      '${filesDir.path}${Platform.pathSeparator}received',
    );
    if (!received.existsSync()) return 0;
    var total = 0;
    for (final entity in received.listSync()) {
      if (entity is File) total += entity.lengthSync();
    }
    return total;
  }

  /// Real `dart:io` futures started inside the widget-test FakeAsync zone
  /// (the storage-usage provider's directory scan, the clear action's
  /// deletions) never complete on their own: their completions arrive on
  /// the real event loop, but the continuations land in the fake zone's
  /// microtask queue, which only [WidgetTester.pump] flushes. Alternating
  /// [WidgetTester.runAsync] (lets the real event loop turn) with a pump
  /// (flushes the fake queue) walks such an I/O chain to completion, one
  /// or more hops per cycle.
  Future<void> flushRealAsync(WidgetTester tester, [int cycles = 30]) async {
    for (var i = 0; i < cycles; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump();
    }
  }

  Future<ProviderContainer> pumpScreen(
    WidgetTester tester,
    FakeSecureStorage storage,
  ) async {
    // The full settings list is taller than the default 800x600 test
    // viewport, and ListView only builds visible children -- so the
    // danger-zone tiles at the bottom would neither be found nor tappable
    // without a taller view.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: await testOverrides(
        storage: storage,
        fileStorageDir: filesDir,
      ),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('renders all sections', (tester) async {
    final storage = await seededStorage();
    await pumpScreen(tester, storage);

    for (final key in const [
      'settings-profile-tile',
      'settings-storage-usage',
      'settings-clear-files',
      'settings-theme-mode',
      'settings-typing-toggle',
      'settings-view-once-toggle',
      'settings-delete-chats',
      'settings-reset-identity',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget, reason: key);
    }
  });

  testWidgets('storage usage subtitle reflects bytes already on disk', (
    tester,
  ) async {
    seedReceivedFile('file.bin', 1024 * 1024); // exactly 1 MiB
    final storage = await seededStorage();
    await pumpScreen(tester, storage);

    // Walk the usage provider's real disk I/O to completion (see
    // flushRealAsync), then the rebuilt subtitle shows the figure.
    await flushRealAsync(tester);
    await tester.pumpAndSettle();

    expect(find.text('1.0 MB used by received files'), findsOneWidget);
  });

  testWidgets('theme segmented button updates themeModeProvider', (
    tester,
  ) async {
    final storage = await seededStorage();
    final container = await pumpScreen(tester, storage);

    expect(container.read(themeModeProvider), ThemeMode.system);

    await tester.tap(find.text('Dark'));
    await tester.pump();

    expect(container.read(themeModeProvider), ThemeMode.dark);
  });

  testWidgets(
    'typing indicators toggle updates typingIndicatorsEnabledProvider',
    (tester) async {
      final storage = await seededStorage();
      final container = await pumpScreen(tester, storage);

      expect(container.read(typingIndicatorsEnabledProvider), isTrue);

      await tester.tap(find.byKey(const Key('settings-typing-toggle')));
      await tester.pump();

      expect(container.read(typingIndicatorsEnabledProvider), isFalse);
    },
  );

  testWidgets('view-once default toggle updates viewOnceDefaultProvider', (
    tester,
  ) async {
    final storage = await seededStorage();
    final container = await pumpScreen(tester, storage);

    expect(container.read(viewOnceDefaultProvider), isFalse);

    await tester.tap(find.byKey(const Key('settings-view-once-toggle')));
    await tester.pump();

    expect(container.read(viewOnceDefaultProvider), isTrue);
  });

  testWidgets('clear files requires confirmation and then clears', (
    tester,
  ) async {
    seedReceivedFile('file.bin', 2048);
    final storage = await seededStorage();
    final container = await pumpScreen(tester, storage);

    // Pre-compose the chat system so the confirm flow's only remaining
    // real-async work is the (fast) disk deletion itself.
    await container.read(fileRepositoryProvider.future);
    await tester.pumpAndSettle();

    expect(receivedBytesOnDisk(), 2048);

    await tester.tap(find.byKey(const Key('settings-clear-files')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('confirm-clear-files')), findsOneWidget);

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    // The post-confirm flow crosses real disk I/O (clearReceived's
    // exists/list/delete hops) -- walk it to completion.
    await flushRealAsync(tester);
    await tester.pumpAndSettle();

    expect(receivedBytesOnDisk(), 0);
    expect(find.text('Received files cleared'), findsOneWidget);
    // The usage subtitle must re-render to zero (no stale figure) — the
    // clear handler invalidates settingsStorageUsageProvider.
    expect(find.text('0.0 MB used by received files'), findsOneWidget);
  });

  testWidgets('clear files: cancel leaves files untouched', (tester) async {
    seedReceivedFile('file.bin', 2048);
    final storage = await seededStorage();
    await pumpScreen(tester, storage);

    await tester.tap(find.byKey(const Key('settings-clear-files')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(receivedBytesOnDisk(), 2048);
  });

  testWidgets('delete chats: cancel does nothing', (tester) async {
    final storage = await seededStorage();
    final container = await pumpScreen(tester, storage);

    final messageRepository = await container.read(
      messageRepositoryProvider.future,
    );
    final convo = await messageRepository.ensureNearby();
    final seeded = await messageRepository.appendOutgoing(
      conversationId: convo.id,
      senderId: 'me',
      kind: 'text',
      body: 'hi',
    );

    await tester.tap(find.byKey(const Key('settings-delete-chats')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-delete-chats')), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(await messageRepository.messageById(seeded.id), isNotNull);
  });

  testWidgets('delete chats: confirm deletes all messages', (tester) async {
    final storage = await seededStorage();
    final container = await pumpScreen(tester, storage);

    final messageRepository = await container.read(
      messageRepositoryProvider.future,
    );
    final convo = await messageRepository.ensureNearby();
    final seeded = await messageRepository.appendOutgoing(
      conversationId: convo.id,
      senderId: 'me',
      kind: 'text',
      body: 'hi',
    );

    await tester.tap(find.byKey(const Key('settings-delete-chats')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(await messageRepository.messageById(seeded.id), isNull);
  });

  testWidgets('reset identity requires confirmation and then resets storage', (
    tester,
  ) async {
    final storage = await seededStorage();
    await pumpScreen(tester, storage);

    final originalBlob = storage.contents[_identityKey];
    expect(originalBlob, isNotNull);

    await tester.tap(find.byKey(const Key('settings-reset-identity')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-reset-identity')), findsOneWidget);

    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();

    // The reset deleted the old blob; the still-watching identityProvider
    // then regenerated a brand-new identity (same as RootGate would), so
    // the key may exist again -- what matters is the OLD identity is gone.
    expect(storage.contents[_identityKey], isNot(originalBlob));
  });

  testWidgets('reset identity: cancel leaves the identity untouched', (
    tester,
  ) async {
    final storage = await seededStorage();
    await pumpScreen(tester, storage);

    final originalBlob = storage.contents[_identityKey];

    await tester.tap(find.byKey(const Key('settings-reset-identity')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(storage.contents[_identityKey], originalBlob);
  });

  testWidgets(
    'reset identity: unmounting SettingsScreen mid-reset does not throw '
    '(mounted guard after the reset() await skips the disposed-ref invalidate)',
    (tester) async {
      // _GatedResetStorage parks IdentityStore.reset()'s first delete on a
      // Completer, so we can unmount the screen while that await is pending
      // -- deterministically, no real sleeps.
      final storage = _GatedResetStorage();
      await IdentityStore(
        storage,
      ).loadOrCreate(defaultDisplayName: () => 'Alice');

      await pumpScreen(tester, storage);

      await tester.tap(find.byKey(const Key('settings-reset-identity')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset'));
      // NOT pumpAndSettle: reset() is now parked on the gated delete.
      await tester.pump();

      // Unmount SettingsScreen (and its provider scope) while reset() is
      // still awaiting -- this disposes the widget's ref, so a later
      // ref.invalidate would throw StateError without the mounted guard.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );
      await tester.pump();

      // Let the parked reset() finish now that the screen is gone. The
      // guard after the reset() await must return before touching ref, so
      // NO exception escapes here.
      storage.releaseDelete();
      await tester.pumpAndSettle();

      // The reset still completed durably (blob deleted on disk).
      expect(storage.contents[_identityKey], isNull);
    },
  );

  testWidgets('profile tile pushes ProfileScreen', (tester) async {
    final storage = await seededStorage();
    await pumpScreen(tester, storage);

    await tester.tap(find.byKey(const Key('settings-profile-tile')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('profile-screen')), findsOneWidget);
  });
}
