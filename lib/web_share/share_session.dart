/// A single file offered by a [ShareSession].
///
/// [readBytes] is a factory (not the bytes themselves) so a large file can be
/// read from disk lazily, only when actually downloaded -- `WebShareService`
/// calls it once per `GET /s/<token>/f/<index>` request.
class ShareFile {
  final String name;
  final String mime;
  final int size;
  final Future<List<int>> Function() readBytes;

  ShareFile({
    required this.name,
    required this.mime,
    required this.size,
    required this.readBytes,
  });
}

/// Lifecycle of a [ShareSession].
///
/// `serving` -> `expired` (TTL elapsed, via `WebShareService`'s internal
/// timer) or `serving` -> `stopped` (explicit `WebShareService.stop()`).
/// There is no path back to `serving` -- a new share starts a new session.
enum ShareSessionState { serving, expired, stopped }

/// A live (or formerly live) `WebShareService` share: the token-scoped URL,
/// the files being offered, and mutable state (`state`, `downloadCount`)
/// that `WebShareService` updates in place and republishes via its
/// `updates` stream.
///
/// This is a plain value/record type -- all the serving logic (binding,
/// routing, expiry) lives in `WebShareService`; this class only knows how to
/// describe itself (`baseUrl`, `urlFor`).
class ShareSession {
  final String id;
  final String token;

  /// The bound server's port. Mutable because `WebShareService.start()`
  /// only learns the real port (the OS-assigned one, when `portPicker`
  /// defaults to 0) once the server has actually bound -- it patches this
  /// field in place on the very same [ShareSession] the request handler
  /// closes over, rather than constructing a second, disconnected instance.
  int port;
  final String host;
  final List<ShareFile> files;
  ShareSessionState state;
  int downloadCount;

  ShareSession({
    required this.id,
    required this.token,
    required this.port,
    required this.host,
    required this.files,
    this.state = ShareSessionState.serving,
    this.downloadCount = 0,
  });

  /// The download-page URL: `http://<host>:<port>/s/<token>`.
  Uri get baseUrl => Uri(scheme: 'http', host: host, port: port, path: '/s/$token');

  /// The direct-download URL for `files[index]`:
  /// `http://<host>:<port>/s/<token>/f/<index>`.
  Uri urlFor(int index) => baseUrl.replace(path: '${baseUrl.path}/f/$index');
}
