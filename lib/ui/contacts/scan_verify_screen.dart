import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../app/providers.dart';
import '../../data/drift_contact_store.dart';
import '../../services/contact_verification.dart';
import 'fingerprint_format.dart';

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

  /// Set only for a [VerificationOutcome.unknownContact] result, while the
  /// user is being asked to confirm the scanned display name + fingerprint.
  /// Nothing has been written to the contact store yet -- see
  /// [contact_verification.confirmAddVerified] -- so as long as this is
  /// non-null, scanning is paused (further codes are ignored) until the
  /// user taps "Add & verify" or "Cancel".
  VerificationResult? _pendingUnknown;
  DriftContactStore? _pendingStore;

  Future<void> _handleCode(String code) async {
    if (_busy || _pendingUnknown != null) return;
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
      if (result.outcome == VerificationOutcome.unknownContact) {
        // Deliberately NOT shown as a final result yet -- verifyScannedCode
        // withheld the write; only an explicit "Add & verify" tap commits
        // it (see _confirmAddVerified).
        setState(() {
          _pendingUnknown = result;
          _pendingStore = store is DriftContactStore ? store : null;
          _busy = false;
        });
      } else {
        setState(() {
          _result = result;
          _busy = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _result = const VerificationResult(VerificationOutcome.malformed);
        _busy = false;
      });
    }
  }

  Future<void> _confirmAddVerified() async {
    final pending = _pendingUnknown;
    final store = _pendingStore;
    if (pending?.payload == null || store == null) return;
    setState(() => _busy = true);
    await confirmAddVerified(pending!.payload!, writable: store);
    if (!mounted) return;
    setState(() {
      _result = pending;
      _pendingUnknown = null;
      _pendingStore = null;
      _busy = false;
    });
  }

  void _cancelPendingUnknown() {
    setState(() {
      _pendingUnknown = null;
      _pendingStore = null;
    });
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
          if (_pendingUnknown != null)
            UnknownContactConfirmation(
              result: _pendingUnknown!,
              onAddAndVerify: _confirmAddVerified,
              onCancel: _cancelPendingUnknown,
            ),
          if (_result != null) VerificationResultBanner(result: _result!),
        ],
      ),
    );
  }
}

/// Shown instead of [VerificationResultBanner] while a
/// [VerificationOutcome.unknownContact] scan is awaiting the user's explicit
/// confirmation -- nothing has been added or verified yet. This is the
/// actual security control: a scanned QR can claim any display name, so the
/// user must see that name (and the fingerprint it's tied to) and knowingly
/// choose "Add & verify" before it becomes a trusted contact.
class UnknownContactConfirmation extends StatelessWidget {
  const UnknownContactConfirmation({
    super.key,
    required this.result,
    required this.onAddAndVerify,
    required this.onCancel,
  });

  final VerificationResult result;
  final VoidCallback onAddAndVerify;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final name = result.displayName ?? 'this contact';
    final fingerprint = result.contactId == null
        ? ''
        : groupedFingerprint(result.contactId!.hex);

    return Container(
      key: const Key('unknown-contact-confirmation'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      color: colorScheme.surfaceContainerHighest,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            "This is a new contact: $name.",
            key: const Key('unknown-contact-name'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            fingerprint,
            key: const Key('unknown-contact-fingerprint'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: const Key('unknown-contact-cancel'),
                onPressed: onCancel,
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('unknown-contact-confirm'),
                onPressed: onAddAndVerify,
                child: const Text('Add & verify'),
              ),
            ],
          ),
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
