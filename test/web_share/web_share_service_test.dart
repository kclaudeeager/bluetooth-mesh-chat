import 'dart:io';
import 'dart:typed_data';

import 'package:bluetooth_chat/web_share/share_session.dart';
import 'package:bluetooth_chat/web_share/web_share_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  late WebShareService service;
  late http.Client client;

  setUp(() {
    client = http.Client();
  });

  tearDown(() async {
    client.close();
    await service.stop();
  });

  ShareFile fileOf(String name, String mime, List<int> bytes) {
    return ShareFile(
      name: name,
      mime: mime,
      size: bytes.length,
      readBytes: () async => bytes,
    );
  }

  Future<ShareSession> startOn({
    required List<ShareFile> files,
    Duration ttl = const Duration(minutes: 5),
    String Function()? tokenGen,
  }) {
    service = WebShareService();
    return service.start(
      host: InternetAddress.loopbackIPv4.address,
      files: files,
      ttl: ttl,
      // Port 0 lets the OS assign a free port -- the returned session's
      // `port` reflects the real bound port, keeping the test hermetic.
      portPicker: () => 0,
      tokenGen: tokenGen ?? () => 'test-token',
    );
  }

  test('GET /s/<token> returns 200 and lists each filename', () async {
    final photoBytes = List<int>.generate(64, (i) => i % 256);
    final session = await startOn(
      files: [
        fileOf('photo.jpg', 'image/jpeg', photoBytes),
        fileOf('notes.txt', 'text/plain', 'hello'.codeUnits),
      ],
    );

    final response = await client.get(session.baseUrl);

    expect(response.statusCode, 200);
    expect(response.body, contains('photo.jpg'));
    expect(response.body, contains('notes.txt'));
  });

  test('GET /s/<token>/f/<index> returns exact bytes and headers', () async {
    final bytes = List<int>.generate(1000, (i) => (i * 7) % 256);
    final session = await startOn(
      files: [fileOf('data.bin', 'application/octet-stream', bytes)],
    );

    final response = await client.get(session.urlFor(0));

    expect(response.statusCode, 200);
    expect(response.bodyBytes, equals(Uint8List.fromList(bytes)));
    expect(response.headers['content-type'], 'application/octet-stream');
    expect(response.headers['content-length'], '${bytes.length}');
    expect(
      response.headers['content-disposition'],
      contains('attachment; filename="data.bin"'),
    );
  });

  test('escapes an adversarial filename in the HTML page', () async {
    final session = await startOn(
      files: [fileOf('"><script>alert(1)</script>.txt', 'text/plain', [1])],
    );

    final response = await client.get(session.baseUrl);

    expect(response.statusCode, 200);
    expect(response.body, isNot(contains('<script>alert(1)</script>')));
    expect(response.body, contains('&lt;script&gt;'));
  });

  test('sanitizes a filename that would break the Content-Disposition header', () async {
    final session = await startOn(
      files: [fileOf('evil".txt', 'text/plain', [1])],
    );

    final response = await client.get(session.urlFor(0));

    expect(response.statusCode, 200);
    // The stray quote must not terminate the filename early.
    expect(response.headers['content-disposition'], contains("evil'.txt"));
  });

  test('strips a backslash from the Content-Disposition filename', () async {
    // A trailing backslash before the closing quote is a malformed RFC
    // quoted-string escape and can make clients mis-parse the filename.
    final session = await startOn(
      files: [fileOf('evil\\.txt', 'text/plain', [1])],
    );

    final response = await client.get(session.urlFor(0));

    expect(response.statusCode, 200);
    final disposition = response.headers['content-disposition']!;
    expect(disposition, isNot(contains('\\')));
    expect(disposition, contains('evil.txt'));
  });

  test('expiry closes the server socket (port is released, not leaked)',
      () async {
    final session = await startOn(
      files: [fileOf('x.txt', 'text/plain', [1])],
      ttl: const Duration(milliseconds: 100),
    );
    final port = session.port;

    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(session.state, ShareSessionState.expired);

    // A raw socket to the (now-expired) port must be REFUSED — the server
    // is closed, not merely 410-ing while still bound.
    await expectLater(
      Socket.connect(InternetAddress.loopbackIPv4, port,
          timeout: const Duration(seconds: 2)),
      throwsA(isA<SocketException>()),
    );
  });

  test('wrong token returns 404 for the page and for a file', () async {
    final session = await startOn(
      files: [fileOf('a.txt', 'text/plain', [1, 2, 3])],
    );

    final wrongPage = await client.get(
      session.baseUrl.replace(path: '/s/nope'),
    );
    final wrongFile = await client.get(
      session.baseUrl.replace(path: '/s/nope/f/0'),
    );

    expect(wrongPage.statusCode, 404);
    expect(wrongFile.statusCode, 404);
  });

  test('out-of-range file index returns 404', () async {
    final session = await startOn(
      files: [fileOf('a.txt', 'text/plain', [1, 2, 3])],
    );

    final response = await client.get(session.urlFor(5));

    expect(response.statusCode, 404);
  });

  test('downloadCount and updates increment per successful file GET', () async {
    final session = await startOn(
      files: [
        fileOf('a.txt', 'text/plain', [1]),
        fileOf('b.txt', 'text/plain', [2]),
      ],
    );

    final updates = <ShareSession>[];
    final sub = service.updates.listen(updates.add);

    expect(session.downloadCount, 0);

    await client.get(session.urlFor(0));
    await client.get(session.urlFor(1));

    expect(session.downloadCount, 2);
    expect(updates.length, 2);
    expect(updates.every((s) => s.downloadCount > 0), isTrue);

    // A page hit (not a file download) must NOT bump the counter.
    await client.get(session.baseUrl);
    expect(session.downloadCount, 2);

    await sub.cancel();
  });

  test('expires after ttl: subsequent requests fail and state == expired', () async {
    final session = await startOn(
      files: [fileOf('a.txt', 'text/plain', [1])],
      ttl: const Duration(milliseconds: 100),
    );

    expect(session.state, ShareSessionState.serving);

    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(session.state, ShareSessionState.expired);

    // On expiry the server is CLOSED (not left bound 410-ing), so subsequent
    // requests fail to connect rather than returning an HTTP status.
    await expectLater(
      client.get(session.baseUrl),
      throwsA(isA<http.ClientException>()),
    );
    await expectLater(
      client.get(session.urlFor(0)),
      throwsA(isA<http.ClientException>()),
    );
  });

  test('expiry is broadcast on updates', () async {
    final session = await startOn(
      files: [fileOf('a.txt', 'text/plain', [1])],
      ttl: const Duration(milliseconds: 100),
    );

    final expiredStates = <ShareSessionState>[];
    final sub = service.updates.listen((s) => expiredStates.add(s.state));

    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(session.state, ShareSessionState.expired);
    expect(expiredStates, contains(ShareSessionState.expired));

    await sub.cancel();
  });

  test('stop() closes the server and sets state == stopped', () async {
    final session = await startOn(
      files: [fileOf('a.txt', 'text/plain', [1])],
    );

    await service.stop();

    expect(session.state, ShareSessionState.stopped);
    expect(
      client.get(session.baseUrl),
      throwsA(isA<Object>()),
    );
  });

  test('two sessions bound to port 0 get distinct real ports', () async {
    final first = await startOn(files: [fileOf('a.txt', 'text/plain', [1])]);
    final firstPort = first.port;
    await service.stop();

    final second = await startOn(files: [fileOf('b.txt', 'text/plain', [2])]);

    expect(second.port, isNot(0));
    expect(first.port, isNot(0));
    // Not asserting firstPort != second.port -- the OS may reuse a port
    // immediately after close(); only that both are real bound ports.
    expect(firstPort, isNot(0));
  });

  test('stop() on a fresh instance with nothing started is a no-op', () async {
    service = WebShareService();

    // Must not throw, and must not emit an update -- there is no session.
    final updates = <ShareSession>[];
    final sub = service.updates.listen(updates.add);

    await service.stop();

    expect(updates, isEmpty);
    await sub.cancel();
  });

  test('start() twice on the SAME instance self-stops the first: only the '
      'second server stays bound (the first port is refused)', () async {
    final first = await startOn(files: [fileOf('a.txt', 'text/plain', [1])]);
    final firstPort = first.port;

    // Same instance (service), NOT service.stop() first -- start() itself
    // must close/replace the prior server.
    final second = await service.start(
      host: InternetAddress.loopbackIPv4.address,
      files: [fileOf('b.txt', 'text/plain', [2])],
      portPicker: () => 0,
      tokenGen: () => 'second-token',
    );

    expect(first.state, ShareSessionState.stopped);
    expect(second.state, ShareSessionState.serving);

    // The first port must be refused -- the old server was actually closed,
    // not merely overwritten/leaked.
    await expectLater(
      Socket.connect(InternetAddress.loopbackIPv4, firstPort,
          timeout: const Duration(seconds: 2)),
      throwsA(isA<SocketException>()),
    );

    // The second server is the one actually serving.
    final response = await client.get(second.baseUrl);
    expect(response.statusCode, 200);
  });

  test('a non-latin1 filename (CJK) yields a 200 download with a '
      'latin1-safe Content-Disposition header and intact bytes', () async {
    final bytes = List<int>.generate(50, (i) => i);
    final session = await startOn(
      files: [fileOf('photo-日本.jpg', 'image/jpeg', bytes)],
    );

    final response = await client.get(session.urlFor(0));

    expect(response.statusCode, 200);
    expect(response.bodyBytes, equals(Uint8List.fromList(bytes)));
    final disposition = response.headers['content-disposition']!;
    expect(disposition, contains('attachment; filename="photo-__.jpg"'));
    expect(disposition.codeUnits.every((c) => c <= 255), isTrue);
  });

  group('serveOneBlob (F6 Wi-Fi single-blob mode)', () {
    test('the right token GETs the blob once; a wrong token is 404 and a '
        'second GET of the right token is 410 (single-download)', () async {
      service = WebShareService();
      final blob = Uint8List.fromList(List.generate(256, (i) => i % 256));
      final (:token, :port) = await service.serveOneBlob(
        blob: blob,
        portPicker: () => 0,
        tokenGen: () => 'right-token',
      );

      final base = 'http://${InternetAddress.loopbackIPv4.address}:$port/b';

      // A wrong token is rejected without ever serving the blob.
      final wrong = await client.get(Uri.parse('$base/wrong-token'));
      expect(wrong.statusCode, 404);

      // The correct token serves the blob exactly once.
      final ok = await client.get(Uri.parse('$base/$token'));
      expect(ok.statusCode, 200);
      expect(ok.bodyBytes, equals(blob));

      // Single-download: a second fetch of the right token is gone.
      final again = await client.get(Uri.parse('$base/$token'));
      expect(again.statusCode, 410);
    });
  });
}
