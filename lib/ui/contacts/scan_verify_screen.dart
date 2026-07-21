import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../app/providers.dart';
import '../../data/drift_contact_store.dart';
import '../../services/contact_verification.dart';

/// "Scan to verify": points the camera at another device's "My code" QR,
/// parses+verifies it (spec §5), and shows the result.
///
/// ## Camera isolation (so this is widget-testable without a real camera)
///
/// [scannerBuilder] defaults to a real [MobileScanner] wired to
/// [_handleCode], but is an injectable constructor parameter -- exactly the
/// seam a widget test needs. `mobile_scanner` talks to platform channels
/// that don't exist under `flutter test`'s host platform, so instantiating
/// the real `MobileScanner` widget in a test is not viable (this project's
/// own `test/support/fake_ble_permissions.dart` pattern -- inject a fake
/// backend rather than touch the real plugin -- guided this). A widget test
/// overrides [scannerBuilder] with a trivial widget (e.g. a button) that
/// calls the same `onCode` callback the real camera would call with a
/// detected barcode's raw value, so the ENTIRE production code path from
/// "a string came in" through [verifyScannedCode] to the rendered result is
/// exercised -- only the camera preview pixel-pushing is swapped out. The
/// real `MobileScanner` widget itself is exercised only on-device.
class ScanVerifyScreen extends ConsumerStatefulWidget {
  const ScanVerifyScreen({super.key, Widget Function(ValueChanged<String> onCode)? scannerBuilder})
      : scannerBuilder = scannerBuilder ?? _defaultScanner;

  /// Builds the camera preview widget, given the callback to invoke with
  /// each detected code's raw string value.
  final Widget Function(ValueChanged<String> onCode) scannerBuilder;

  static Widget _defaultScanner(ValueChanged<String> onCode) {
    return MobileScanner(
      onDetect: (capture) {
        for (final barcode in capture.barcodes) {
          final value = barcode.rawValue;
          if (value != null) {
            onCode(value);
            return;
          }
        }
      },
    );
  }

  @override
  ConsumerState<ScanVerifyScreen> createState() => _ScanVerifyScreenState();
}

class _ScanVerifyScreenState extends ConsumerState<ScanVerifyScreen> {
  VerificationResult? _result;
  bool _busy = false;

  Future<void> _handleCode(String code) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // Read via contactStoreProvider (not chatSystemProvider directly) so
      // widget tests can override just the contact store -- the same
      // pattern `home_screen_test.dart` uses -- without needing to seed the
      // real composition root's database.
      final store = await ref.read(contactStoreProvider.future);
      final VerificationResult result;
      if (store is DriftContactStore) {
        result = await verifyScannedCode(code, contacts: store, writable: store);
      } else {
        // Never true in the real app (see contactVerificationProvider's
        // doc) -- a graceful fallback rather than a crash if it ever is.
        result = const VerificationResult(VerificationOutcome.malformed);
      }
      if (!mounted) return;
      setState(() {
        _result = result;
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _result = const VerificationResult(VerificationOutcome.malformed);
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('scan-verify-screen'),
      appBar: AppBar(title: const Text('Scan to verify')),
      body: Column(
        children: [
          Expanded(child: widget.scannerBuilder(_handleCode)),
          if (_busy) const LinearProgressIndicator(key: Key('scan-busy-indicator')),
          if (_result != null) VerificationResultBanner(result: _result!),
        ],
      ),
    );
  }
}

/// Renders the outcome of a [verifyScannedCode] call -- shared by
/// [ScanVerifyScreen] (a real scan) and its widget tests (a fake one), so
/// the message/coloring logic itself only lives in one place.
class VerificationResultBanner extends StatelessWidget {
  const VerificationResultBanner({super.key, required this.result});

  final VerificationResult result;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (icon, color, message) = switch (result.outcome) {
      VerificationOutcome.verified => (
          Icons.verified,
          colorScheme.tertiary,
          '${result.displayName ?? 'This contact'} is verified.',
        ),
      VerificationOutcome.unknownContact => (
          Icons.person_add_alt_1,
          colorScheme.tertiary,
          'Added and verified ${result.displayName ?? 'a new contact'}.',
        ),
      VerificationOutcome.keyMismatch => (
          Icons.warning_amber_rounded,
          colorScheme.error,
          "This code's key doesn't match what's on file for "
              '${result.displayName ?? 'this contact'}. Their key may have '
              'changed — verify in person before trusting it.',
        ),
      VerificationOutcome.malformed => (
          Icons.error_outline,
          colorScheme.error,
          "That code couldn't be read. Try again.",
        ),
    };

    return Container(
      key: const Key('verification-result-banner'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      color: colorScheme.surfaceContainerHighest,
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Text(message, key: const Key('verification-result-message')),
          ),
        ],
      ),
    );
  }
}
