import 'share_session.dart';

/// Builds the mobile-friendly HTML page a recipient (no app required, any
/// browser) sees at `GET /s/<token>` -- lists each shared file's name,
/// human-readable size, and a direct download link (`/s/<token>/f/<index>`).
///
/// A pure function of [files] + [token] (no I/O, no server) so it's fully
/// unit-testable as a plain string. All external input (filenames) is
/// HTML-escaped, and the page has NO external asset references -- no CDN
/// scripts/stylesheets/fonts, everything needed to render is inlined -- so it
/// renders correctly even to a browser with no other network access.
String buildDownloadPageHtml({
  required List<ShareFile> files,
  required String token,
}) {
  final safeToken = _escapeHtml(token);
  final items = StringBuffer();
  for (var i = 0; i < files.length; i++) {
    final file = files[i];
    items.writeln(
      '<li><a href="/s/$safeToken/f/$i">${_escapeHtml(file.name)}</a> '
      '<span class="size">(${_formatBytes(file.size)})</span></li>',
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
body { font-family: sans-serif; margin: 2rem; color: #222; }
h1 { font-size: 1.4rem; }
ul { padding-left: 1.25rem; }
li { margin-bottom: 0.75rem; }
.size { color: #666; }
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

/// Formats [bytes] as a short human-readable size (e.g. `"512 B"`,
/// `"1.2 KB"`, `"3.4 MB"`). Files aren't expected to run past a few hundred
/// MB for this share flow, so MB is the largest unit used.
String _formatBytes(int bytes) {
  const kb = 1024;
  const mb = kb * 1024;
  if (bytes < kb) return '$bytes B';
  if (bytes < mb) return '${(bytes / kb).toStringAsFixed(1)} KB';
  return '${(bytes / mb).toStringAsFixed(1)} MB';
}

/// Minimal HTML escaping so a filename (or, in principle, a token) can't
/// break out of the page markup -- e.g. a filename of `"><script>alert(1)
/// </script>` renders as inert text, not a live `<script>` tag.
String _escapeHtml(String value) {
  return value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
