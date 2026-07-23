import 'package:bluetooth_chat/web_share/download_page.dart';
import 'package:bluetooth_chat/web_share/share_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ShareFile fileOf(String name, int size) {
    return ShareFile(
      name: name,
      mime: 'application/octet-stream',
      size: size,
      readBytes: () async => const [],
    );
  }

  test('contains every filename and a human-readable size for each', () {
    final html = buildDownloadPageHtml(
      files: [
        fileOf('photo.jpg', 1258291), // ~1.2 MB
        fileOf('notes.txt', 512), // < 1 KB
        fileOf('archive.zip', 2048), // exactly 2 KB
      ],
      token: 'tok123',
    );

    expect(html, contains('photo.jpg'));
    expect(html, contains('notes.txt'));
    expect(html, contains('archive.zip'));
    expect(html, contains('1.2 MB'));
    expect(html, contains('512 B'));
    expect(html, contains('2.0 KB'));
  });

  test('contains a correct per-file link for each index', () {
    final html = buildDownloadPageHtml(
      files: [fileOf('a.txt', 1), fileOf('b.txt', 2), fileOf('c.txt', 3)],
      token: 'abc',
    );

    expect(html, contains('/s/abc/f/0'));
    expect(html, contains('/s/abc/f/1'));
    expect(html, contains('/s/abc/f/2'));
  });

  test('escapes an adversarial filename instead of rendering it live', () {
    final html = buildDownloadPageHtml(
      files: [fileOf('"><script>alert(1)</script>.txt', 10)],
      token: 'tok',
    );

    expect(html, isNot(contains('<script>alert(1)</script>')));
    expect(html, contains('&lt;script&gt;'));
  });

  test('has no external asset references (no CDN/http(s) URLs)', () {
    final html = buildDownloadPageHtml(
      files: [fileOf('a.txt', 1)],
      token: 'tok',
    );

    expect(html, isNot(contains('http://')));
    expect(html, isNot(contains('https://')));
  });

  test('is a mobile-viewport page with a heading', () {
    final html = buildDownloadPageHtml(files: const [], token: 'tok');

    expect(html, contains('<h1>'));
    expect(html, contains('name="viewport"'));
  });
}
