import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;

import '../core/crypto/random_bytes.dart';
import 'download_page.dart';
import 'share_session.dart';

/// Runs a temporary, token-scoped HTTP file server (via `package:shelf`) so a
/// user can share files with a device that does NOT have this app -- the
/// recipient opens `ShareSession.baseUrl` (typically via a QR code, added in
/// a later task) in any browser on the same network.
///
/// Routes (all 404 unless the token in the path matches the session's):
/// - `GET /s/<token>` -- an HTML page listing the offered files.
/// - `GET /s/<token>/f/<index>` -- streams `files[index]`'s bytes as an
///   attachment download; increments `downloadCount` and emits on [updates].
///
/// The session auto-expires after `ttl` (a `Timer`, not wall-clock polling);
/// past expiry every route responds 410 Gone and `ShareSession.state` flips
/// to `expired`. [stop] ends the share early (`state` -> `stopped`) and
/// closes the underlying server. There is at most one session per
/// `WebShareService` instance -- call [start] again on a fresh instance for
/// another share.
///
/// ## Single-download blob serving (F6)
///
/// [serveOneBlob] provides a separate mode for serving a single sealed
/// ciphertext blob at a random token, with single-download teardown. This
/// is used by the Wi-Fi HTTP file transfer path: the blob is served, the
/// receiver fetches it once, and the server is torn down immediately. The
/// existing public-share routes are not affected.
class WebShareService {
  HttpServer? _server;
  ShareSession? _session;
  Timer? _expiryTimer;
  final _updatesController = StreamController<ShareSession>.broadcast();
  Completer<void>? _blobServed;
  bool _blobConsumed = false;

  /// Emits the current [ShareSession] whenever it changes: a successful file
  /// download (`downloadCount` incremented), expiry, or an explicit [stop].
  Stream<ShareSession> get updates => _updatesController.stream;

  /// Binds a shelf server to `host:<port picked by [portPicker]>` (default:
  /// port 0, i.e. OS-assigned -- read back from the bound server so tests
  /// stay deterministic without racing real ports) and serves [files] under
  /// a fresh random token (default generator; inject [tokenGen] for
  /// deterministic tests). The session auto-expires after [ttl].
  Future<ShareSession> start({
    required String host,
    required List<ShareFile> files,
    Duration ttl = const Duration(minutes: 5),
    int Function()? portPicker,
    String Function()? tokenGen,
  }) async {
    // Self-guard against double-start on this instance: closes any prior
    // server and cancels any prior expiry timer first (idempotent -- a
    // no-op on a fresh instance with nothing running). The UI already
    // stops-before-start on the shared singleton, but this makes the
    // service safe on its own regardless of caller discipline.
    await stop();

    final token = (tokenGen ?? _defaultTokenGen)();
    final requestedPort = (portPicker ?? () => 0)();

    final session = ShareSession(
      id: _defaultTokenGen(),
      token: token,
      port: requestedPort,
      host: host,
      files: files,
    );

    final server = await shelf_io.serve(
      (request) => _handle(session, request),
      host,
      requestedPort,
    );
    _server = server;
    // Patch in the real (possibly OS-assigned, when requestedPort was 0)
    // port on the SAME session instance the handler above closes over.
    session.port = server.port;
    _session = session;

    _expiryTimer = Timer(ttl, () => unawaited(_expire()));

    return session;
  }

  /// Fires when [start]'s ttl elapses: flips `state` to `expired`, notifies
  /// listeners, and — crucially — CLOSES the HttpServer so its socket/port is
  /// released. Without the close, an expired session's server stayed bound
  /// (leaking a port per share) even though its handler 410'd every request.
  Future<void> _expire() async {
    final session = _session;
    if (session != null && session.state == ShareSessionState.serving) {
      session.state = ShareSessionState.expired;
      _updatesController.add(session);
    }
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  /// Ends the share early: cancels the expiry timer, closes the server
  /// (force-closes any in-flight connections), and flips `state` to
  /// `stopped`.
  Future<void> stop() async {
    _expiryTimer?.cancel();
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
    final session = _session;
    if (session != null && session.state == ShareSessionState.serving) {
      session.state = ShareSessionState.stopped;
      _updatesController.add(session);
    }
    if (_blobServed != null && !_blobServed!.isCompleted) {
      _blobServed!.complete();
    }
  }

  /// Starts an ephemeral HTTP server serving a single sealed blob at a
  /// random token. The blob is served once — the server tears down after
  /// the first successful GET (single-download semantics, critical for
  /// view-once). Returns the token and port so the caller can embed them
  /// in a `fileHttpOffer` signal.
  ///
  /// If the server is already running (e.g. from a prior [start] or
  /// [serveOneBlob]), it is stopped first.
  Future<({String token, int port})> serveOneBlob({
    required Uint8List blob,
    Duration ttl = const Duration(seconds: 30),
    int Function()? portPicker,
    String Function()? tokenGen,
  }) async {
    await stop();

    final token = (tokenGen ?? _defaultTokenGen)();
    final requestedPort = (portPicker ?? () => 0)();

    _blobServed = Completer<void>();
    _blobConsumed = false;

    final server = await shelf_io.serve(
      (request) => _handleBlob(token, blob, request),
      '0.0.0.0',
      requestedPort,
    );
    _server = server;

    _expiryTimer = Timer(ttl, () {
      if (_blobServed != null && !_blobServed!.isCompleted) {
        _blobServed!.complete();
      }
      unawaited(stop());
    });

    return (token: token, port: server.port);
  }

  /// Completes when the blob has been served or the server has stopped.
  Future<void> get blobServed => _blobServed?.future ?? Future.value();

  Future<shelf.Response> _handleBlob(
    String token,
    Uint8List blob,
    shelf.Request request,
  ) async {
    if (request.method != 'GET') {
      return shelf.Response(405, body: 'Method not allowed');
    }
    final segments = request.url.pathSegments;
    if (segments.length != 2 || segments[0] != 'b' || segments[1] != token) {
      return shelf.Response.notFound('Not found');
    }
    // Single-download: if already consumed, 410 Gone. The TTL timer will
    // close the server eventually.
    if (_blobConsumed) {
      return shelf.Response(410, body: 'Blob already served');
    }
    _blobConsumed = true;
    if (_blobServed != null && !_blobServed!.isCompleted) {
      _blobServed!.complete();
    }
    return shelf.Response.ok(
      blob,
      headers: {
        'content-type': 'application/octet-stream',
        'content-length': '${blob.length}',
      },
    );
  }

  Future<shelf.Response> _handle(ShareSession session, shelf.Request request) async {
    if (session.state != ShareSessionState.serving) {
      return shelf.Response(410, body: 'This share has ended.');
    }

    final segments = request.url.pathSegments;
    if (segments.length < 2 || segments[0] != 's' || segments[1] != session.token) {
      return shelf.Response.notFound('Not found');
    }

    if (segments.length == 2) {
      return shelf.Response.ok(
        buildDownloadPageHtml(files: session.files, token: session.token),
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    }

    if (segments.length == 4 && segments[2] == 'f') {
      final index = int.tryParse(segments[3]);
      if (index == null || index < 0 || index >= session.files.length) {
        return shelf.Response.notFound('Not found');
      }
      final file = session.files[index];
      final bytes = await file.readBytes();
      // note: counts on read, not confirmed delivery
      session.downloadCount++;
      _updatesController.add(session);
      return shelf.Response.ok(
        bytes,
        headers: {
          'content-type': file.mime,
          'content-disposition': 'attachment; filename="${_sanitizeHeaderValue(file.name)}"',
        },
      );
    }

    return shelf.Response.notFound('Not found');
  }
}

String _defaultTokenGen() {
  final bytes = randomBytes(18);
  return base64Url.encode(bytes).replaceAll('=', '');
}

/// Strips characters that could break out of the quoted
/// `Content-Disposition` filename or inject a header/line break: the double
/// quote (closes the quoted-string), the backslash (RFC quoted-string escape
/// char — a trailing `\` before the closing quote is malformed and can make
/// clients mis-parse the filename), and CR/LF (header injection). Finally,
/// replaces any code unit past 255 (e.g. CJK characters, emoji) with `_` --
/// `dart:io` writes header values as latin1, so an unstripped non-latin1
/// filename would throw and 500 that one download. This is a cheap,
/// always-safe ASCII fallback; full RFC 5987 `filename*=UTF-8''` (which
/// would preserve the original characters for clients that support it) is
/// deliberately not implemented here.
String _sanitizeHeaderValue(String value) {
  final stripped = value
      .replaceAll('\\', '')
      .replaceAll('"', "'")
      .replaceAll('\r', '')
      .replaceAll('\n', '');
  return String.fromCharCodes(
    stripped.codeUnits.map((unit) => unit > 255 ? 0x5F /* '_' */ : unit),
  );
}
