import 'package:flutter/material.dart';

/// Minimal placeholder for the app's home screen, shown once identity is
/// loaded and onboarding is complete.
///
/// This is intentionally bare — Phase 2b Task 4 fills it in with the real
/// Chats/Nearby tabs (`conversationsProvider`-backed list, delivery state,
/// unread counts, a link into the Nearby broadcast channel). For now it
/// only proves the [RootGate] wiring reaches "logged in" state and can
/// display the device's own display name.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.displayName});

  /// This device's display name (from the loaded [Identity]), shown as the
  /// app bar title.
  final String displayName;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('home-screen'),
      appBar: AppBar(title: Text(displayName)),
      body: const Center(child: Text('No chats yet')),
    );
  }
}
