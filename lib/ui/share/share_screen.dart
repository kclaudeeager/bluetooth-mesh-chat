import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/providers.dart';
import '../../web_share/network_address.dart';
import '../../web_share/share_session.dart';
import '../../web_share/web_share_service.dart';
import '../chat/chat_screen.dart' show mimeTypeForFileName;

/// Which of [ShareScreen]'s three mutually-exclusive views is showing.
///
/// `pick` -> (tap "Pick files", network usable) -> `sharing` -> (Stop) ->
/// `pick`; or `pick` -> (tap "Pick files", no network) -> `noNetwork` ->
/// (Retry, network now usable) -> `sharing`; or `pick`/`noNetwork` -> (the
/// server fails to start) -> `error` -> (Retry) -> `sharing`.
enum _ShareView { pick, noNetwork, sharing, error }

/// "Share to anyone" (P4 Task 4): pick one or more files and serve them over
/// a temporary, token-scoped local HTTP server (`WebShareService`) so a
/// device that does NOT have this app can download them via a QR code/URL
/// in any browser on the same Wi-Fi/hotspot network.
///
/// Three states (see [_ShareView]):
/// - **pick** (initial): a single "Pick files to share" button.
/// - **sharing**: the QR code + URL + file list + a live download counter +
///   a Stop button, once a [ShareSession] is up.
/// - **noNetwork**: guidance (join the same Wi-Fi, or turn on Personal
///   Hotspot) + a Retry button, shown when [NetworkAddressProvider] finds no
///   usable address.
class ShareScreen extends ConsumerStatefulWidget {
  const ShareScreen({super.key, this.debugPickShareFiles});

  /// Test-only seam: when set, replaces the real `file_picker` call (which
  /// isn't available under `flutter test`'s host platform, and is therefore
  /// deliberately NOT widget-tested -- see `_pickFilesFromDevice`) so a
  /// widget test can drive the full pick -> network-check -> share flow by
  /// injecting already-built [ShareFile]s instead. `null` (the production
  /// default) uses the real device file picker.
  @visibleForTesting
  final Future<List<ShareFile>> Function()? debugPickShareFiles;

  @override
  ConsumerState<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends ConsumerState<ShareScreen> {
  _ShareView _view = _ShareView.pick;

  /// The files from the most recent pick, kept around so "Retry" (from the
  /// no-network panel) can re-attempt sharing them without asking the user
  /// to pick again.
  List<ShareFile>? _pendingFiles;
  ShareSession? _session;
  bool _busy = false;

  /// Set when [_checkNetworkAndShare]'s `_service.start(...)` throws (e.g. a
  /// stale/changed Wi-Fi address the OS now refuses to bind, or an iOS
  /// local-network permission not yet granted) -- shown by the `error` view.
  /// Cleared on the next successful [_checkNetworkAndShare].
  String? _error;

  /// Captured in [initState] (NOT read inside [dispose] itself) -- `ref` is
  /// backed by this element's `BuildContext` and is unsafe to use once the
  /// widget is deactivated/unmounted, which is exactly when [dispose] runs.
  /// Stashing the resolved service up front is the standard Riverpod
  /// workaround for needing a provider's value during teardown.
  late final WebShareService _service;

  @override
  void initState() {
    super.initState();
    _service = ref.read(webShareServiceProvider);
  }

  @override
  void dispose() {
    // The WebShareService backing webShareServiceProvider is ONE app-wide
    // shared instance (see providers.dart) -- if this screen leaves a
    // session bound (the user backed out instead of tapping Stop), stop it
    // here so the server doesn't stay up past the screen that started it.
    // Harmless (a no-op) if nothing is currently serving.
    unawaited(_service.stop());
    super.dispose();
  }

  /// Thin, device-tested glue (mirrors `ChatScreen._attach`): picks files via
  /// the real `file_picker` plugin, so this is NOT widget-tested directly --
  /// [widget.debugPickShareFiles] is the widget-tested seam instead.
  ///
  /// `allowMultiple` is left at its (deprecated-but-still-`true`-by-default)
  /// default rather than passed explicitly, and each file's bytes are read
  /// lazily via [PlatformFile.readAsBytes] (matching `ChatScreen._attach`'s
  /// non-deprecated `picked.readAsBytes()`) rather than eagerly via the
  /// deprecated `withData`/`.bytes` -- `ShareFile.readBytes` is a factory
  /// already, so nothing forces the bytes into memory here.
  Future<List<ShareFile>> _pickFilesFromDevice() async {
    final result = await FilePicker.pickFiles();
    final platformFiles = result?.files ?? const [];
    return [
      for (final file in platformFiles)
        ShareFile(
          name: file.name,
          mime: mimeTypeForFileName(file.name),
          size: file.size,
          readBytes: file.readAsBytes,
        ),
    ];
  }

  Future<void> _pickAndShare() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final pick = widget.debugPickShareFiles ?? _pickFilesFromDevice;
      final files = await pick();
      if (files.isEmpty) return;
      _pendingFiles = files;
      await _checkNetworkAndShare();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Resolves the current network address and either starts a share (usable
  /// address) or shows the no-network guidance panel -- shared by the
  /// initial pick and by "Retry" from that panel, both of which reuse
  /// [_pendingFiles].
  Future<void> _checkNetworkAndShare() async {
    final files = _pendingFiles;
    if (files == null) return;

    final address = await ref.read(networkAddressProvider).currentIpv4();
    if (!mounted) return;

    if (address == null || address.kind == NetworkKind.none) {
      setState(() => _view = _ShareView.noNetwork);
      return;
    }

    try {
      // Shared app-wide instance -- always stop any prior session before
      // starting a new one (see class doc + providers.dart).
      await _service.stop();
      final session = await _service.start(host: address.ip, files: files);
      if (!mounted) return;
      setState(() {
        _session = session;
        _error = null;
        _view = _ShareView.sharing;
      });
    } catch (e) {
      // `_service.start()` binds a real socket and can throw (e.g. a
      // stale/changed IP the OS now refuses -- EADDRNOTAVAIL, or an iOS
      // local-network permission not yet granted). Left uncaught, this ran
      // as an unhandled error on an un-awaited Future from a button's
      // onPressed -- the user was silently dumped back on the pick view
      // with no explanation and no way to retry. Show a recoverable error
      // state instead.
      if (!mounted) return;
      setState(() {
        _error = 'Could not start sharing: $e';
        _view = _ShareView.error;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_error!)),
      );
    }
  }

  Future<void> _retry() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _checkNetworkAndShare();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _service.stop();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _session = null;
          _pendingFiles = null;
          _view = _ShareView.pick;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('share-screen'),
      appBar: AppBar(title: const Text('Share to anyone')),
      body: switch (_view) {
        _ShareView.pick => _PickView(busy: _busy, onPick: _pickAndShare),
        _ShareView.noNetwork => _NoNetworkView(
          busy: _busy,
          onRetry: _retry,
        ),
        _ShareView.sharing => _SharingView(
          session: _session!,
          onStop: _stop,
        ),
        _ShareView.error => _ErrorView(
          message: _error ?? 'Could not start sharing.',
          busy: _busy,
          onRetry: _retry,
        ),
      },
    );
  }
}

class _PickView extends StatelessWidget {
  const _PickView({required this.busy, required this.onPick});

  final bool busy;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FilledButton.icon(
        key: const Key('share-pick-button'),
        onPressed: busy ? null : onPick,
        icon: const Icon(Icons.file_upload_outlined),
        label: const Text('Pick files to share'),
      ),
    );
  }
}

class _NoNetworkView extends StatelessWidget {
  const _NoNetworkView({required this.busy, required this.onRetry});

  final bool busy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      key: const Key('share-no-network'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.wifi_off,
              size: 40,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              'No network found. Connect both devices to the same Wi-Fi, '
              'or turn on your Personal Hotspot and have the other device '
              'join it, then retry.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('share-retry-button'),
              onPressed: busy ? null : onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown when [_ShareScreenState._checkNetworkAndShare]'s `_service.start()`
/// throws -- a recoverable error state (not a crash/silent drop) with a way
/// to try again.
class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.message,
    required this.busy,
    required this.onRetry,
  });

  final String message;
  final bool busy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      key: const Key('share-error'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 40,
              color: colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('share-retry-button'),
              onPressed: busy ? null : onRetry,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown by [_SharingView] once the streamed [ShareSession.state] is no
/// longer `serving` (expired after its TTL, or stopped early) -- replaces
/// the (now-dead) QR/URL/download-count so the screen doesn't keep showing
/// a share that has actually ended.
class _EndedView extends StatelessWidget {
  const _EndedView({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      key: const Key('share-expired'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.timer_off_outlined,
              size: 40,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            const Text(
              'This share has ended.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('share-back-button'),
              onPressed: onBack,
              child: const Text('Back'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SharingView extends ConsumerWidget {
  const _SharingView({required this.session, required this.onStop});

  final ShareSession session;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final service = ref.read(webShareServiceProvider);

    return StreamBuilder<ShareSession>(
      stream: service.updates,
      initialData: session,
      builder: (context, snapshot) {
        final current = snapshot.data ?? session;

        // The server auto-expires after its TTL (or was ended early via
        // Stop) -- `state` flips off `serving` on the SAME streamed
        // session, but until now this view kept showing the (now-dead)
        // QR/URL/download-count as if still live. Render an ended state
        // instead once that happens.
        if (current.state != ShareSessionState.serving) {
          return _EndedView(onBack: onStop);
        }

        final url = current.baseUrl.toString();

        return SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              QrImageView(
                key: const Key('share-qr'),
                data: url,
                size: 200,
                backgroundColor: Colors.white,
              ),
              const SizedBox(height: 16),
              SelectableText(key: const Key('share-url'), url),
              const SizedBox(height: 16),
              Card(
                child: Column(
                  key: const Key('share-file-list'),
                  children: [
                    for (final file in current.files)
                      ListTile(
                        leading: const Icon(Icons.insert_drive_file_outlined),
                        title: Text(file.name),
                        subtitle: Text(_humanSize(file.size)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '${current.downloadCount} '
                '${current.downloadCount == 1 ? 'download' : 'downloads'}',
                key: const Key('share-download-count'),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.tonalIcon(
                key: const Key('share-stop-button'),
                onPressed: onStop,
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text('Stop sharing'),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Short human-readable file size for the on-screen file list (e.g.
/// `"512 B"`, `"1.2 KB"`, `"3.4 MB"`) -- a display-only counterpart to
/// `download_page.dart`'s private `_formatBytes`, which formats sizes for
/// the served HTML page instead.
String _humanSize(int bytes) {
  const kb = 1024;
  const mb = kb * 1024;
  if (bytes < kb) return '$bytes B';
  if (bytes < mb) return '${(bytes / kb).toStringAsFixed(1)} KB';
  return '${(bytes / mb).toStringAsFixed(1)} MB';
}
