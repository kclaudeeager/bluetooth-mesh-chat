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
