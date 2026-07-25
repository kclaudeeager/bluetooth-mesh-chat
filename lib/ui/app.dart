import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/preferences.dart';
import 'root_gate.dart';

/// The app's root widget: a Material 3 [MaterialApp] that follows the
/// persisted theme-mode preference and mounts [RootGate] as `home` — the
/// single place identity/onboarding state decides what screen the user
/// sees.
class App extends ConsumerWidget {
  const App({super.key});

  static const _seedColor = Colors.teal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'Bluetooth Chat',
      debugShowCheckedModeBanner: false,
      themeMode: ref.watch(themeModeProvider),
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: _seedColor),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _seedColor,
          brightness: Brightness.dark,
        ),
      ),
      home: const RootGate(),
    );
  }
}
