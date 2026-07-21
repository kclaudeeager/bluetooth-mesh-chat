import 'package:flutter/material.dart';

import 'root_gate.dart';

/// The app's root widget: a Material 3 [MaterialApp] that follows the
/// system light/dark setting and mounts [RootGate] as `home` — the single
/// place identity/onboarding state decides what screen the user sees.
class App extends StatelessWidget {
  const App({super.key});

  static const _seedColor = Colors.teal;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bluetooth Chat',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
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
