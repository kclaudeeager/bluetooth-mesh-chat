import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;

import '../core/crypto/random_bytes.dart';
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
class WebShareService {
  HttpServer? _server;
  ShareSession? _session;
  Timer? _expiryTimer;
  final _updatesController = StreamController<ShareSession>.broadcast();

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
        _renderPage(session),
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

  String _renderPage(ShareSession session) {
    final items = StringBuffer();
    for (var i = 0; i < session.files.length; i++) {
      final file = session.files[i];
      items.writeln(
        '<li><a href="${_escapeHtml(session.urlFor(i).path)}">'
        '${_escapeHtml(file.name)}</a> (${file.size} bytes)</li>',
      );
    }
    return '''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Shared files</title>
<style>
body { font-family: sans-serif; margin: 2rem; }
li { margin-bottom: 0.75rem; }
</style>
</head>
<body>
<h1>Shared files</h1>
<ul>
$items</ul>
</body>
</html>
''';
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
/// clients mis-parse the filename), and CR/LF (header injection).
String _sanitizeHeaderValue(String value) {
  return value
      .replaceAll('\\', '')
      .replaceAll('"', "'")
      .replaceAll('\r', '')
      .replaceAll('\n', '');
}

/// Minimal HTML escaping so a filename like `"><script>` can't break out of
/// the page markup.
String _escapeHtml(String value) {
  return value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
