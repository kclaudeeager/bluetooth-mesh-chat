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

/// Whether to attempt sending media files over local HTTP (same LAN) before
/// falling back to Bluetooth (`pref.sendMediaOverWifi`, default OFF).
final sendMediaOverWifiProvider =
    NotifierProvider<SendMediaOverWifiNotifier, bool>(
        SendMediaOverWifiNotifier.new);

class SendMediaOverWifiNotifier extends Notifier<bool> {
  static const _key = 'pref.sendMediaOverWifi';

  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(_key) ?? false;

  Future<void> set(bool enabled) async {
    state = enabled;
    await ref.read(sharedPreferencesProvider).setBool(_key, enabled);
  }
}
