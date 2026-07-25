# F3 — Settings + Profile Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A gear icon on Home opens a Settings screen (storage usage/clear, theme mode, privacy toggles, danger zone) with a Profile page (edit display name, device QR, fingerprint).

**Architecture:** `shared_preferences` is exposed through a `sharedPreferencesProvider` overridden in `main()` (async init before `runApp`). Three small `Notifier` providers (`themeModeProvider`, `typingIndicatorsEnabledProvider`, `viewOnceDefaultProvider`) read/persist through it; `App` watches `themeModeProvider`. Data-layer gains net-new delete/usage primitives (`MessageRepository.deleteAllChats`, `FileStorage.clearReceived`+`receivedBytesUsed`, `FileRepository.clearLocalPaths`) with drift tests. Two new screens under `lib/ui/settings/` reuse `IdentityStore.setDisplayName` and `MyCodeDialog`'s QR content.

**Tech Stack:** Flutter/Dart ^3.11, Riverpod `Notifier`, `shared_preferences`, drift, `qr_flutter` (existing).

## Global Constraints

- Dart SDK ^3.11.0; match surrounding style (dot-shorthands in use).
- `flutter analyze` clean and full `flutter test` green after every task (baseline = whatever F2 left green; do not proceed on red).
- ONLY ONE `flutter test` invocation at a time (exit 144 ⇒ kill stray flutter_tester, re-run).
- Run all commands from the project root. Branch: `feat/chat-ux-batch`.
- Widget tests never touch real plugins: `SharedPreferences.setMockInitialValues({})` in tests; everything else via existing fakes/overrides (see `test/ui/test_harness.dart`).
- Preference keys (exact strings): `pref.themeMode` (`'system'|'light'|'dark'`), `pref.typingIndicators` (bool), `pref.viewOnceDefault` (bool).
- Commit per task with the `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>` trailer.

---

### Task 1: Preferences providers + theme wiring

**Files:**
- Create: `lib/app/preferences.dart`
- Modify: `lib/main.dart`, `lib/ui/app.dart`, `pubspec.yaml`
- Test: `test/app/preferences_test.dart`

**Interfaces:**
- Produces (all in `lib/app/preferences.dart`):
  - `final sharedPreferencesProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError('overridden in main()/tests'));`
  - `final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);` — `ThemeModeNotifier.build()` reads `pref.themeMode` (default `ThemeMode.system`); `Future<void> set(ThemeMode mode)` updates state + persists the enum's `.name`.
  - `final typingIndicatorsEnabledProvider = NotifierProvider<TypingIndicatorsEnabledNotifier, bool>(...)` — key `pref.typingIndicators`, default `true`, `Future<void> set(bool)`.
  - `final viewOnceDefaultProvider = NotifierProvider<ViewOnceDefaultNotifier, bool>(...)` — key `pref.viewOnceDefault`, default `false`, `Future<void> set(bool)`.
- Consumed later by: F4 (typing toggle), F5 (view-once default), Task 4's settings UI.

- [ ] **Step 1: Add dependency**

Run: `flutter pub add shared_preferences`

- [ ] **Step 2: Write the failing tests**

Create `test/app/preferences_test.dart`:

```dart
import 'package:bluetooth_chat/app/preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> containerWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('themeMode defaults to system and persists set()', () async {
    final container = await containerWith({});
    expect(container.read(themeModeProvider), ThemeMode.system);

    await container.read(themeModeProvider.notifier).set(ThemeMode.dark);
    expect(container.read(themeModeProvider), ThemeMode.dark);
    expect(
      container.read(sharedPreferencesProvider).getString('pref.themeMode'),
      'dark',
    );
  });

  test('themeMode restores a persisted value', () async {
    final container = await containerWith({'pref.themeMode': 'light'});
    expect(container.read(themeModeProvider), ThemeMode.light);
  });

  test('a corrupt persisted themeMode falls back to system', () async {
    final container = await containerWith({'pref.themeMode': 'purple'});
    expect(container.read(themeModeProvider), ThemeMode.system);
  });

  test('typingIndicators defaults true; viewOnceDefault defaults false',
      () async {
    final container = await containerWith({});
    expect(container.read(typingIndicatorsEnabledProvider), isTrue);
    expect(container.read(viewOnceDefaultProvider), isFalse);

    await container
        .read(typingIndicatorsEnabledProvider.notifier)
        .set(false);
    await container.read(viewOnceDefaultProvider.notifier).set(true);
    expect(container.read(typingIndicatorsEnabledProvider), isFalse);
    expect(container.read(viewOnceDefaultProvider), isTrue);
    expect(
      container.read(sharedPreferencesProvider).getBool('pref.typingIndicators'),
      isFalse,
    );
    expect(
      container.read(sharedPreferencesProvider).getBool('pref.viewOnceDefault'),
      isTrue,
    );
  });
}
```

- [ ] **Step 3: Run to verify failure**

Run: `flutter test test/app/preferences_test.dart`
Expected: FAIL — file doesn't exist.

- [ ] **Step 4: Implement**

Create `lib/app/preferences.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app's [SharedPreferences] instance.
///
/// Deliberately `throw`-by-default: `main()` awaits
/// `SharedPreferences.getInstance()` before `runApp` and overrides this
/// with the real instance (tests override it with a mock-backed one via
/// `SharedPreferences.setMockInitialValues`). Reading it without an
/// override is a wiring bug, not a recoverable state.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError(
    'sharedPreferencesProvider must be overridden in main()/tests',
  ),
);

/// Persisted theme mode (`pref.themeMode`), defaulting to system.
final themeModeProvider =
    NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  static const _key = 'pref.themeMode';

  @override
  ThemeMode build() {
    final raw = ref.watch(sharedPreferencesProvider).getString(_key);
    // Unknown/corrupt value degrades to system rather than throwing.
    return ThemeMode.values.asNameMap()[raw] ?? ThemeMode.system;
  }

  Future<void> set(ThemeMode mode) async {
    state = mode;
    await ref.read(sharedPreferencesProvider).setString(_key, mode.name);
  }
}

/// Whether this device SENDS typing/recording indicators (privacy toggle,
/// `pref.typingIndicators`). Receiving/displaying is not gated.
final typingIndicatorsEnabledProvider =
    NotifierProvider<TypingIndicatorsEnabledNotifier, bool>(
        TypingIndicatorsEnabledNotifier.new);

class TypingIndicatorsEnabledNotifier extends Notifier<bool> {
  static const _key = 'pref.typingIndicators';

  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(_key) ?? true;

  Future<void> set(bool enabled) async {
    state = enabled;
    await ref.read(sharedPreferencesProvider).setBool(_key, enabled);
  }
}

/// Whether newly-sent media defaults to view-once (`pref.viewOnceDefault`).
final viewOnceDefaultProvider =
    NotifierProvider<ViewOnceDefaultNotifier, bool>(
        ViewOnceDefaultNotifier.new);

class ViewOnceDefaultNotifier extends Notifier<bool> {
  static const _key = 'pref.viewOnceDefault';

  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(_key) ?? false;

  Future<void> set(bool enabled) async {
    state = enabled;
    await ref.read(sharedPreferencesProvider).setBool(_key, enabled);
  }
}
```

Update `lib/main.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/preferences.dart';
import 'ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const App(),
    ),
  );
}
```

Update `lib/ui/app.dart`: `App` becomes a `ConsumerWidget`; `themeMode: ThemeMode.system` becomes `themeMode: ref.watch(themeModeProvider)` (import `../app/preferences.dart`; add `flutter_riverpod` import; keep everything else identical).

- [ ] **Step 5: Fix any test-harness fallout**

Widget tests that pump `App`/`RootGate` (e.g. `test/ui/root_gate_test.dart` via `test_harness.dart`) now need the prefs override. Add to `test/ui/test_harness.dart`'s `testOverrides()` (or its equivalent list):

```dart
    sharedPreferencesProvider.overrideWithValue(prefs),
```

where `prefs` comes from `SharedPreferences.setMockInitialValues({})` + `getInstance()` — make `testOverrides()` async or precompute in each test's setup, whichever the harness's existing shape makes cleaner (report which).

- [ ] **Step 6: Run tests, full suite + analyze, commit**

Run: `flutter test test/app/preferences_test.dart && flutter analyze && flutter test`

```bash
git add pubspec.yaml pubspec.lock lib/app/preferences.dart lib/main.dart lib/ui/app.dart test/app/preferences_test.dart test/ui/test_harness.dart
git commit -m "feat(settings): persisted preferences (theme, typing, view-once default)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Data-layer delete/usage primitives

**Files:**
- Modify: `lib/data/message_repository.dart`, `lib/data/file_repository.dart`, `lib/data/file_storage.dart`
- Test: append to `test/data/message_repository_test.dart` (create if absent), `test/data/file_repository_test.dart`, `test/data/file_storage_test.dart`

**Interfaces:**
- Produces:
  - `MessageRepository`: `Future<void> deleteAllChats()` — deletes ALL rows from `messages` and `conversations` (files/contacts untouched) in one drift transaction.
  - `FileRepository`: `Future<void> clearLocalPaths()` — sets `localPath` to null on every row (rows/metadata kept for history).
  - `FileStorage`: `Future<int> receivedBytesUsed()` — total size of files under `baseDir/received/` (0 if dir missing); `Future<void> clearReceived()` — deletes every file under `received/` (dir itself may remain; missing dir is a no-op).

- [ ] **Step 1: Write the failing tests**

`test/data/file_storage_test.dart` (append, matching its existing temp-dir fixture style):

```dart
  test('receivedBytesUsed sums saved files; clearReceived empties the dir',
      () async {
    // <existing FileStorage-over-temp-dir fixture>
    await storage.saveBytes(id: 'aa', name: 'a.bin', bytes: Uint8List(10));
    await storage.saveBytes(id: 'bb', name: 'b.bin', bytes: Uint8List(30));

    expect(await storage.receivedBytesUsed(), 40);

    await storage.clearReceived();
    expect(await storage.receivedBytesUsed(), 0);

    // Idempotent / missing dir is a no-op.
    await storage.clearReceived();
    expect(await storage.receivedBytesUsed(), 0);
  });
```

`test/data/file_repository_test.dart` (append):

```dart
    test('clearLocalPaths nulls every localPath but keeps rows', () async {
      // seed two rows with localPath via saveOutgoingCopy (existing style)
      await repo.saveOutgoingCopy(
          id: 'a1', name: 'a', mime: 'x', size: 1, localPath: '/tmp/a');
      await repo.saveOutgoingCopy(
          id: 'b1', name: 'b', mime: 'x', size: 1, localPath: '/tmp/b');

      await repo.clearLocalPaths();

      expect((await repo.byId('a1'))!.localPath, isNull);
      expect((await repo.byId('b1'))!.localPath, isNull);
      expect((await repo.byId('b1'))!.name, 'b'); // row itself preserved
    });
```

`test/data/message_repository_test.dart` (append; if the file doesn't exist, create it with the standard in-memory-drift fixture used by file_repository_test):

```dart
    test('deleteAllChats wipes messages and conversations only', () async {
      // seed: one dm conversation + message, one files row
      final convo = await repo.ensureNearby();
      await repo.appendIncoming(
        messageId: 'm1',
        conversationId: convo.id,
        senderId: 'aa',
        kind: 'text',
        body: 'hi',
        createdAt: 1000,
      );
      await db.into(db.files).insert(FilesCompanion.insert(
          id: 'f1', name: 'n', mime: 'x', size: 1,
          sha256: '', direction: 'incoming', state: 'complete'));

      await repo.deleteAllChats();

      expect(await db.select(db.messages).get(), isEmpty);
      expect(await db.select(db.conversations).get(), isEmpty);
      expect(await db.select(db.files).get(), hasLength(1)); // untouched
    });
```

(Adapt `appendIncoming`'s exact named params to its real signature — check the class; assertions stay.)

- [ ] **Step 2: Run to verify failure**

Run: `flutter test test/data/ 2>&1 | tail -20`
Expected: FAIL — methods undefined.

- [ ] **Step 3: Implement**

`MessageRepository` (end of class):

```dart
  /// Deletes every message and conversation (the "delete all chats" danger
  /// action). Files metadata/contacts are deliberately untouched — clearing
  /// received files is a separate storage action (see FileStorage).
  Future<void> deleteAllChats() {
    return _db.transaction(() async {
      await _db.delete(_db.messages).go();
      await _db.delete(_db.conversations).go();
    });
  }
```

`FileRepository` (end of class):

```dart
  /// Nulls `localPath` on every row — used by the storage "clear received
  /// files" action after the bytes are deleted from disk, so no row points
  /// at a dangling path. Rows themselves are kept (transfer history).
  Future<void> clearLocalPaths() {
    return _db.update(_db.files).write(
          const FilesCompanion(localPath: Value(null)),
        );
  }
```

`FileStorage` (end of class; it already knows its `received/` dir — reuse the same private dir accessor `save`/`saveBytes` use):

```dart
  /// Total bytes currently stored under `received/` (0 if nothing saved).
  Future<int> receivedBytesUsed() async {
    final dir = Directory(_receivedDirPath);
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list()) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  /// Deletes every saved file under `received/`. Missing dir is a no-op.
  Future<void> clearReceived() async {
    final dir = Directory(_receivedDirPath);
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is File) {
        try {
          await entity.delete();
        } catch (_) {
          // Best-effort: a locked/vanished file must not abort the sweep.
        }
      }
    }
  }
```

(`_receivedDirPath` = whatever expression the existing save path uses for the `received` directory — extract it into a getter if it's currently inlined, and use it from `save`/`saveBytes` too so there's one source of truth.)

- [ ] **Step 4: Run tests, full suite + analyze, commit**

Run: `flutter test test/data/ && flutter analyze && flutter test`

```bash
git add lib/data/ test/data/
git commit -m "feat(data): delete-all-chats, clear-received-files, storage usage primitives

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: ProfileScreen

**Files:**
- Create: `lib/ui/settings/profile_screen.dart`
- Test: `test/ui/profile_screen_test.dart`

**Interfaces:**
- Consumes: `identityProvider`, `identityStoreProvider` (`setDisplayName`), `myCodeFor(identity)` + `groupedFingerprint(...)` (same as `MyCodeDialog` — see lib/ui/contacts/my_code_dialog.dart / fingerprint_format.dart), `qr_flutter`'s `QrImageView`.
- Produces: `class ProfileScreen extends ConsumerStatefulWidget` route-pushed from Settings. Keys: `profile-screen`, `profile-name-field`, `profile-save-name`, `profile-qr`, `profile-fingerprint`.
- On save: `await identityStore.setDisplayName(trimmed)` then `ref.invalidate(identityProvider)` (the announce path picks the new name up from the reloaded identity), SnackBar 'Name updated'. Empty/whitespace-only names disable save.

- [ ] **Step 1: Write the failing tests**

Create `test/ui/profile_screen_test.dart`, using the same override stack as `test/ui/root_gate_test.dart` / `test_harness.dart` (FakeSecureStorage seeded with an identity so `identityProvider` resolves; prefs override from Task 1 if the harness now includes it):

```dart
  testWidgets('shows current name, QR, and grouped fingerprint',
      (tester) async {
    // <pump ProfileScreen with harness overrides; seeded name 'Alice'>
    expect(find.byKey(const Key('profile-screen')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('profile-name-field')))
          .controller!
          .text,
      'Alice',
    );
    expect(find.byKey(const Key('profile-qr')), findsOneWidget);
    expect(find.byKey(const Key('profile-fingerprint')), findsOneWidget);
  });

  testWidgets('editing and saving the name persists via IdentityStore and '
      'confirms', (tester) async {
    // <same pump; keep a handle on the seeded FakeSecureStorage>
    await tester.enterText(
        find.byKey(const Key('profile-name-field')), 'Alicia');
    await tester.tap(find.byKey(const Key('profile-save-name')));
    await tester.pumpAndSettle();

    expect(find.text('Name updated'), findsOneWidget);
    // Persisted: the blob in fake storage now carries the new name.
    expect(storage.contents['identity.v1'], contains('Alicia'));
  });

  testWidgets('whitespace-only name cannot be saved', (tester) async {
    await tester.enterText(
        find.byKey(const Key('profile-name-field')), '   ');
    final button = tester.widget<FilledButton>(
        find.byKey(const Key('profile-save-name')));
    expect(button.onPressed, isNull);
  });
```

- [ ] **Step 2: Run to verify failure** — `flutter test test/ui/profile_screen_test.dart` → FAIL.

- [ ] **Step 3: Implement**

`lib/ui/settings/profile_screen.dart` — a `ConsumerStatefulWidget`:
- `identityProvider.when(...)`: data → body; loading → spinner; error → the app's standard friendly-error pattern (mirror `_FriendlyError` in home_screen.dart — small copy here is fine, or a plain centered error text; do NOT import a private class).
- Body: `TextField(key: 'profile-name-field', controller: _controller)` initialized from `identity.displayName` once (a `_seeded` flag so rebuilds don't clobber edits); `FilledButton(key: 'profile-save-name')` with `onPressed: _canSave ? _save : null` where `_canSave = _controller.text.trim().isNotEmpty` (listen to the controller with `setState`); the QR block lifted from `MyCodeDialog._MyCodeContent`'s approach: `FutureBuilder(future: myCodeFor(identity))` → white `Container` + `QrImageView(data: code.base64Payload, size: 220, ...)` with key `profile-qr` + `Text(groupedFingerprint(code.fingerprintHex), key: Key('profile-fingerprint'))`.
- `_save`: `await ref.read(identityStoreProvider).setDisplayName(trimmed); ref.invalidate(identityProvider); messenger.showSnackBar('Name updated');` (capture the messenger before the await).

- [ ] **Step 4: Run tests, full suite + analyze, commit**

```bash
git add lib/ui/settings/profile_screen.dart test/ui/profile_screen_test.dart
git commit -m "feat(settings): profile screen — edit name, device QR, fingerprint

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: SettingsScreen + Home entry point

**Files:**
- Create: `lib/ui/settings/settings_screen.dart`
- Modify: `lib/ui/home/home_screen.dart` (AppBar actions, ~line 38)
- Test: `test/ui/settings_screen_test.dart`; append one entry-point test to `test/ui/root_gate_test.dart`'s harness area or `home_screen`-covering test file if one exists (report where it landed)

**Interfaces:**
- Consumes: everything above + `chatSystemProvider` (for `messageRepository`/`fileRepository` access via existing convenience providers — check providers.dart for `messageRepositoryProvider`/`fileRepositoryProvider`; both exist per prior tasks), `fileStorageDirectoryProvider` + `FileStorage` for usage, `identityStoreProvider.reset()` + invalidates (mirror `identity_recovery_screen.dart` lines ~31-36).
- Produces: `SettingsScreen` with keys: `settings-screen`, `settings-profile-tile`, `settings-storage-usage`, `settings-clear-files`, `settings-theme-mode` (a `SegmentedButton<ThemeMode>`), `settings-typing-toggle`, `settings-view-once-toggle`, `settings-delete-chats`, `settings-reset-identity`. Home gains `home-settings-button` (gear icon, pushed route).
- Destructive actions each show a confirm `AlertDialog` (keys `confirm-clear-files`, `confirm-delete-chats`, `confirm-reset-identity`) with Cancel/Confirm; ONLY on confirm:
  - clear files: `await fileStorage.clearReceived(); await fileRepository.clearLocalPaths();` refresh usage.
  - delete chats: `await messageRepository.deleteAllChats();` (conversations list empties reactively).
  - reset identity: `await identityStore.reset(); ref.invalidate(identityProvider); ref.invalidate(onboardedProvider);` then `Navigator.popUntil(route.isFirst)` — RootGate lands on onboarding with a fresh identity.

- [ ] **Step 1: Write the failing tests**

`test/ui/settings_screen_test.dart` (harness overrides as usual; storage usage via a temp-dir `FileStorage` with a couple of saved files):

```dart
  testWidgets('renders all sections', (tester) async {
    // <pump SettingsScreen with overrides>
    for (final key in const [
      'settings-profile-tile', 'settings-storage-usage',
      'settings-clear-files', 'settings-theme-mode',
      'settings-typing-toggle', 'settings-view-once-toggle',
      'settings-delete-chats', 'settings-reset-identity',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget, reason: key);
    }
  });

  testWidgets('theme segmented button updates themeModeProvider',
      (tester) async {
    // tap the 'Dark' segment
    await tester.tap(find.text('Dark'));
    await tester.pump();
    expect(container.read(themeModeProvider), ThemeMode.dark);
  });

  testWidgets('clear files requires confirmation and then clears',
      (tester) async {
    await tester.tap(find.byKey(const Key('settings-clear-files')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-clear-files')), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(await storage.receivedBytesUsed(), 0);
  });

  testWidgets('delete chats: cancel does nothing', (tester) async {
    await tester.tap(find.byKey(const Key('settings-delete-chats')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    // seeded message still present
  });

  testWidgets('profile tile pushes ProfileScreen', (tester) async {
    await tester.tap(find.byKey(const Key('settings-profile-tile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-screen')), findsOneWidget);
  });
```

Home entry-point test (wherever home is pumpable — root_gate_test's onboarded path):

```dart
  testWidgets('gear icon on Home opens Settings', (tester) async {
    // <onboarded harness pump reaching HomeScreen>
    await tester.tap(find.byKey(const Key('home-settings-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-screen')), findsOneWidget);
  });
```

- [ ] **Step 2: RED** — run the two test files, expect FAIL.

- [ ] **Step 3: Implement**

`SettingsScreen` = `ConsumerWidget`, `ListView` of sections:
- Profile: `ListTile(key: 'settings-profile-tile', leading: person icon, title: current displayName via identityProvider.value?.displayName ?? 'Profile', subtitle: 'Name, QR code, fingerprint')` → push `ProfileScreen`.
- Storage: `ListTile(key: 'settings-storage-usage')` whose subtitle shows `'<X.X> MB used by received files'` from a small local `FutureProvider` (autoDispose) combining `fileStorageDirectoryProvider` + `FileStorage(...).receivedBytesUsed()`; refresh (`ref.invalidate`) after clearing. `ListTile(key: 'settings-clear-files', ...)` → confirm dialog (key `confirm-clear-files`, actions Cancel / `Clear`) → on confirm run the two clear calls above, invalidate the usage provider, SnackBar 'Received files cleared'.
- Appearance: `SegmentedButton<ThemeMode>(key: 'settings-theme-mode')` segments System/Light/Dark bound to `themeModeProvider`, `onSelectionChanged` → `notifier.set(...)`.
- Privacy: two `SwitchListTile`s bound to `typingIndicatorsEnabledProvider` (key `settings-typing-toggle`, title 'Send typing & recording indicators') and `viewOnceDefaultProvider` (key `settings-view-once-toggle`, title 'Send media as view-once by default').
- Danger zone (section header in error color): `ListTile(key: 'settings-delete-chats', title: 'Delete all chats')` → confirm (`confirm-delete-chats`, confirm label `Delete`) → `messageRepository.deleteAllChats()` + SnackBar. `ListTile(key: 'settings-reset-identity', title: 'Reset identity', subtitle: 'Deletes your keys — contacts must re-verify you')` → confirm (`confirm-reset-identity`, confirm label `Reset`) → the reset+invalidate+popUntil sequence from the Interfaces block.

Home: in `home_screen.dart`'s AppBar `actions` list add (first):

```dart
          IconButton(
            key: const Key('home-settings-button'),
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
```

- [ ] **Step 4: GREEN + gate + commit**

Run: `flutter test test/ui/settings_screen_test.dart test/ui/profile_screen_test.dart && flutter analyze && flutter test`

```bash
git add lib/ui/settings/ lib/ui/home/home_screen.dart test/ui/
git commit -m "feat(settings): settings screen with storage, appearance, privacy, danger zone

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: F3 verification

- [ ] Run `flutter analyze && flutter test` (full gate) and `flutter build ios --no-codesign 2>&1 | tail -3`.
- [ ] Report honestly (device-checkpoint items: theme switch look, QR scan-ability, actual reset flow end-to-end). Controller runs the whole-feature review.
