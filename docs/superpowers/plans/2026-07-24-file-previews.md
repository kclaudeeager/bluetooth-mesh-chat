# F2 — File Previews + Save Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tapping a completed file in chat opens a full-screen in-app viewer (images zoomable now; video/PDF on device), with a Save action that puts images/videos in the Photos app and hands other files to the share sheet.

**Architecture:** A new `MediaViewerScreen` (lib/ui/media/) dispatches on a pure `viewerKindFor(mime)` function to an image branch (`InteractiveViewer`, fully widget-tested), a video branch (`video_player`), and a PDF branch (`pdfx`) — the two plugin branches are device-verified, kept behind the pure dispatcher so tests never construct plugin controllers. `FileCard`'s complete state becomes tappable for viewable mimes and pushes the viewer. Saving goes through an injectable `MediaSaver` (`gal`-backed; faked in tests).

**Tech Stack:** Flutter/Dart ^3.11, Riverpod, `video_player`, `pdfx`, `gal`, existing `share_plus`.

## Global Constraints

- Dart SDK ^3.11.0; match surrounding style (dot-shorthands used in this codebase).
- `flutter analyze` clean and full `flutter test` green (baseline 402) after every task.
- ONLY ONE `flutter test` invocation at a time (exit 144 ⇒ kill stray flutter_tester, re-run).
- Run all commands from the project root. Branch: `feat/chat-ux-batch`.
- Widget tests never touch real plugins — `video_player`/`pdfx`/`gal` code paths must be unreachable under `flutter test` (pure dispatcher + fakes).
- Commit per task, conventional message + trailer: `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`.

---

### Task 1: `MediaViewerScreen` — dispatcher + image branch

**Files:**
- Create: `lib/ui/media/media_viewer_screen.dart`
- Test: `test/ui/media_viewer_screen_test.dart`

**Interfaces:**
- Produces:
  - `enum ViewerKind { image, video, pdf, unsupported }`
  - `ViewerKind viewerKindFor(String mime)` — pure: `image/*`→image, `video/*`→video, `application/pdf`→pdf, else unsupported.
  - `class MediaViewerScreen extends ConsumerWidget { const MediaViewerScreen({super.key, required this.path, required this.mime, required this.name, this.allowSave = true}); }` — `allowSave` exists now so F5 (view-once) can disable saving later.
  - Keys: `media-viewer`, `media-viewer-image`, `media-viewer-unsupported`.

- [ ] **Step 1: Write the failing tests**

Create `test/ui/media_viewer_screen_test.dart`:

```dart
import 'dart:io';

import 'package:bluetooth_chat/ui/media/media_viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('viewerKindFor', () {
    test('maps mimes to viewer kinds', () {
      expect(viewerKindFor('image/jpeg'), ViewerKind.image);
      expect(viewerKindFor('image/png'), ViewerKind.image);
      expect(viewerKindFor('video/mp4'), ViewerKind.video);
      expect(viewerKindFor('video/quicktime'), ViewerKind.video);
      expect(viewerKindFor('application/pdf'), ViewerKind.pdf);
      expect(viewerKindFor('audio/mp4'), ViewerKind.unsupported);
      expect(viewerKindFor('application/zip'), ViewerKind.unsupported);
    });
  });

  Future<void> pump(
    WidgetTester tester, {
    required String path,
    required String mime,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaViewerScreen(path: path, mime: mime, name: 'file'),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('image mime renders a zoomable image', (tester) async {
    // A real 1x1 PNG on disk so Image.file decodes in the test.
    final dir = Directory.systemTemp.createTempSync('viewer_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final png = File('${dir.path}/t.png')
      ..writeAsBytesSync(const [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00,
        0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00,
        0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x62,
        0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4,
        0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60,
        0x82,
      ]);

    await pump(tester, path: png.path, mime: 'image/png');

    expect(find.byKey(const Key('media-viewer')), findsOneWidget);
    expect(find.byKey(const Key('media-viewer-image')), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('unsupported mime shows the fallback, not a crash',
      (tester) async {
    await pump(tester, path: '/nonexistent', mime: 'application/zip');

    expect(find.byKey(const Key('media-viewer-unsupported')), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run to verify failure**

Run: `flutter test test/ui/media_viewer_screen_test.dart`
Expected: FAIL — file/class don't exist.

- [ ] **Step 3: Implement**

Create `lib/ui/media/media_viewer_screen.dart`:

```dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which in-app viewer (if any) can render a file of a given mime type.
enum ViewerKind { image, video, pdf, unsupported }

/// Pure dispatcher used by [MediaViewerScreen] AND by `FileCard` to decide
/// whether tapping a completed file opens the in-app viewer at all. Kept as
/// a top-level function (not a method) so it is trivially unit-testable and
/// so the plugin-backed branches ([ViewerKind.video]/[ViewerKind.pdf]) can
/// be chosen without constructing any plugin controller.
ViewerKind viewerKindFor(String mime) {
  if (mime.startsWith('image/')) return ViewerKind.image;
  if (mime.startsWith('video/')) return ViewerKind.video;
  if (mime == 'application/pdf') return ViewerKind.pdf;
  return ViewerKind.unsupported;
}

/// Full-screen viewer for a locally-saved chat file.
///
/// The image branch is pure Flutter (`InteractiveViewer` + `Image.file`) and
/// widget-tested. The video/PDF branches construct plugin-backed widgets
/// (`video_player`/`pdfx`, added in a later task) and are verified on
/// device — under `flutter test` those branches are never pumped (see
/// `viewerKindFor`'s unit tests + FileCard's routing tests).
///
/// [allowSave] gates the save/share action; F5 (view-once) passes false.
class MediaViewerScreen extends ConsumerWidget {
  const MediaViewerScreen({
    super.key,
    required this.path,
    required this.mime,
    required this.name,
    this.allowSave = true,
  });

  final String path;
  final String mime;
  final String name;
  final bool allowSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      key: const Key('media-viewer'),
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(name, overflow: TextOverflow.ellipsis),
      ),
      body: switch (viewerKindFor(mime)) {
        ViewerKind.image => Center(
            child: InteractiveViewer(
              maxScale: 8,
              child: Image.file(
                File(path),
                key: const Key('media-viewer-image'),
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) =>
                    _unsupported(),
              ),
            ),
          ),
        // Plugin-backed branches land in Task 3; until then they show the
        // same fallback so this screen is safe for any mime.
        ViewerKind.video || ViewerKind.pdf || ViewerKind.unsupported =>
          _unsupported(),
      },
    );
  }

  Widget _unsupported() {
    return Center(
      key: const Key('media-viewer-unsupported'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.insert_drive_file, color: Colors.white54, size: 48),
          const SizedBox(height: 12),
          Text(name, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 4),
          const Text(
            'No in-app preview for this file type',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
```

- [ ] **Step 4: Run tests**

Run: `flutter test test/ui/media_viewer_screen_test.dart`
Expected: PASS.

- [ ] **Step 5: Full suite + analyze, commit**

Run: `flutter analyze && flutter test`

```bash
git add lib/ui/media/media_viewer_screen.dart test/ui/media_viewer_screen_test.dart
git commit -m "feat(media): MediaViewerScreen with zoomable image branch

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: FileCard opens the viewer for viewable files

**Files:**
- Modify: `lib/ui/chat/file_card.dart` (`_complete`, ~line 178)
- Modify: `test/ui/file_card_test.dart` (append tests)

**Interfaces:**
- Consumes: `MediaViewerScreen`, `viewerKindFor` (Task 1).
- Produces: key `file-card-view-<messageId>` on the tappable complete-state row (only when viewable && localPath != null). Share button and its key are unchanged.

- [ ] **Step 1: Write the failing tests**

Append to `test/ui/file_card_test.dart` (reuse the file's existing pump/fixture helpers — it already builds `FileRow` fixtures and pumps `FileCard` inside a `MaterialApp`; follow the existing style; the image-row fixture needs a real temp PNG like Task 1's test if the existing tests don't already create one — check and reuse theirs first):

```dart
  testWidgets(
      'tapping a completed image file opens MediaViewerScreen with the '
      'file path and mime', (tester) async {
    // <existing complete-image fixture with a real temp png localPath>

    await tester.tap(find.byKey(const Key('file-card-view-$messageId')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('media-viewer')), findsOneWidget);
    expect(find.byKey(const Key('media-viewer-image')), findsOneWidget);
  });

  testWidgets(
      'a completed file with an unsupported-viewer mime has no view '
      'affordance (share only)', (tester) async {
    // <existing complete fixture with mime application/zip, localPath set>

    expect(find.byKey(const Key('file-card-view-$messageId')), findsNothing);
    expect(find.byKey(const Key('file-card-open-$messageId')), findsOneWidget);
  });
```

- [ ] **Step 2: Run to verify failure**

Run: `flutter test test/ui/file_card_test.dart`
Expected: FAIL — view key not found.

- [ ] **Step 3: Implement**

In `FileCard._complete`, wrap the existing `Row(...)` return value in a viewable-gated `InkWell`:

```dart
    final viewable = localPath != null &&
        viewerKindFor(row.mime) != ViewerKind.unsupported;

    final content = Row(
      // ... existing children untouched ...
    );

    if (!viewable) return content;
    return InkWell(
      key: Key('file-card-view-${message.id}'),
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MediaViewerScreen(
              path: localPath!,
              mime: row.mime,
              name: row.name,
            ),
          ),
        );
      },
      child: content,
    );
```

Add the import: `import '../media/media_viewer_screen.dart';`

- [ ] **Step 4: Run tests, full suite + analyze, commit**

Run: `flutter test test/ui/file_card_test.dart && flutter analyze && flutter test`

```bash
git add lib/ui/chat/file_card.dart test/ui/file_card_test.dart
git commit -m "feat(media): tap a completed file card to open the in-app viewer

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Video + PDF branches (plugin-backed, device-verified)

**Files:**
- Modify: `pubspec.yaml` (deps)
- Modify: `ios/Runner/Info.plist` (no new key needed for playback; verify)
- Modify: `lib/ui/media/media_viewer_screen.dart`
- Test: `test/ui/media_viewer_screen_test.dart` (dispatcher coverage already exists; add a guard test)

**Interfaces:**
- Consumes: `ViewerKind.video` / `ViewerKind.pdf` dispatch (Task 1).
- Produces: private `_VideoViewer(path)` / `_PdfViewer(path)` stateful widgets inside media_viewer_screen.dart. No new public API.

- [ ] **Step 1: Add dependencies**

Run: `flutter pub add video_player pdfx`
Expected: resolves latest compatible versions; `flutter pub get` clean. (If `pdfx` fails to resolve against this SDK, fall back to `flutter pub add pdfrx` and use its `PdfViewer.file(path)` widget instead — report which one landed.)

- [ ] **Step 2: Implement the two branches**

In `media_viewer_screen.dart`, replace the fallback dispatch for video/pdf:

```dart
        ViewerKind.video => _VideoViewer(path: path),
        ViewerKind.pdf => _PdfViewer(path: path),
        ViewerKind.unsupported => _unsupported(),
```

Add at the bottom of the file:

```dart
/// Plays a local video file with play/pause + a position slider. Kept
/// deliberately minimal (chat-attachment playback, not a media app).
/// Device-verified: never constructed under `flutter test` (the dispatcher
/// tests + FileCard routing tests only ever pump the image branch).
class _VideoViewer extends StatefulWidget {
  const _VideoViewer({required this.path});

  final String path;

  @override
  State<_VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<_VideoViewer> {
  late final VideoPlayerController _controller;
  bool _ready = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(File(widget.path));
    _controller.initialize().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      _controller.play();
    }).catchError((Object e) {
      if (!mounted) return;
      setState(() => _error = e);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return const Center(
        child: Text("Couldn't play this video",
            style: TextStyle(color: Colors.white70)),
      );
    }
    if (!_ready) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: [
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: _controller.value.aspectRatio,
              child: VideoPlayer(_controller),
            ),
          ),
        ),
        VideoProgressIndicator(_controller, allowScrubbing: true),
        SafeArea(
          top: false,
          child: IconButton(
            color: Colors.white,
            iconSize: 40,
            icon: Icon(_controller.value.isPlaying
                ? Icons.pause_circle_filled
                : Icons.play_circle_fill),
            onPressed: () {
              setState(() {
                _controller.value.isPlaying
                    ? _controller.pause()
                    : _controller.play();
              });
            },
          ),
        ),
      ],
    );
  }
}

/// Renders a local PDF with pdfx's page view. Device-verified — see
/// [_VideoViewer]'s note.
class _PdfViewer extends StatefulWidget {
  const _PdfViewer({required this.path});

  final String path;

  @override
  State<_PdfViewer> createState() => _PdfViewerState();
}

class _PdfViewerState extends State<_PdfViewer> {
  late final PdfControllerPinch _controller;

  @override
  void initState() {
    super.initState();
    _controller = PdfControllerPinch(
      document: PdfDocument.openFile(widget.path),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PdfViewPinch(controller: _controller);
  }
}
```

Add imports: `import 'package:video_player/video_player.dart';` and `import 'package:pdfx/pdfx.dart';`.

- [ ] **Step 3: Guard test — plugin branches stay out of test runs**

Append to `test/ui/media_viewer_screen_test.dart`:

```dart
  test(
      'GUARD: video/pdf are dispatched to plugin-backed branches (never '
      'pumped in widget tests -- device-verified)', () {
    expect(viewerKindFor('video/mp4'), ViewerKind.video);
    expect(viewerKindFor('application/pdf'), ViewerKind.pdf);
  });
```

- [ ] **Step 4: Verify build health**

Run: `flutter analyze && flutter test`
Expected: clean/green (402-baseline + new tests; no plugin construction under test).
Run: `flutter build ios --no-codesign 2>&1 | tail -3`
Expected: build succeeds (proves the plugin deps link on iOS).

- [ ] **Step 5: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/ui/media/media_viewer_screen.dart test/ui/media_viewer_screen_test.dart ios/
git commit -m "feat(media): video and PDF viewer branches (device-verified)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: Save to Photos / share from the viewer

**Files:**
- Create: `lib/services/media_saver.dart`
- Create: `test/support/fake_media_saver.dart`
- Modify: `pubspec.yaml` (`gal`), `ios/Runner/Info.plist` (photo-add permission), `android/app/src/main/AndroidManifest.xml` (legacy write permission)
- Modify: `lib/app/providers.dart` (mediaSaverProvider)
- Modify: `lib/ui/media/media_viewer_screen.dart` (app-bar action)
- Test: `test/ui/media_viewer_screen_test.dart`

**Interfaces:**
- Produces:
  - `abstract class MediaSaver { Future<void> saveImage(String path); Future<void> saveVideo(String path); }` + `class GalMediaSaver implements MediaSaver` (calls `Gal.putImage(path)` / `Gal.putVideo(path)`).
  - `final mediaSaverProvider = Provider<MediaSaver>((ref) => GalMediaSaver());` in providers.dart (near voicePlayerProvider).
  - `FakeMediaSaver` in test/support/: records `savedImagePaths`/`savedVideoPaths`, optional `Object? saveError` to throw.
  - Viewer app-bar action keys: `media-viewer-save` (image/video, `allowSave` only), `media-viewer-share` (all kinds when `allowSave`).

- [ ] **Step 1: Add dep + platform permissions**

Run: `flutter pub add gal`

`ios/Runner/Info.plist` — add inside the top-level `<dict>` (match the file's existing usage-description entries' style):

```xml
	<key>NSPhotoLibraryAddUsageDescription</key>
	<string>Save received photos and videos to your photo library.</string>
```

`android/app/src/main/AndroidManifest.xml` — add above the `<application>` tag:

```xml
    <!-- gal: saving media to the gallery needs the legacy write permission
         only on API <= 28; ignored on newer Android versions. -->
    <uses-permission
        android:name="android.permission.WRITE_EXTERNAL_STORAGE"
        android:maxSdkVersion="28" />
```

- [ ] **Step 2: Write the failing tests**

Append to `test/ui/media_viewer_screen_test.dart` (pump helper gains `MediaSaver? saver` → `ProviderScope(overrides: [if (saver != null) mediaSaverProvider.overrideWithValue(saver)], ...)`):

```dart
  testWidgets('save button saves an image via MediaSaver and confirms',
      (tester) async {
    final saver = FakeMediaSaver();
    // <temp png fixture as in the image test>
    await pump(tester, path: png.path, mime: 'image/png', saver: saver);

    await tester.tap(find.byKey(const Key('media-viewer-save')));
    await tester.pump();

    expect(saver.savedImagePaths, [png.path]);
    await tester.pump();
    expect(find.text('Saved to Photos'), findsOneWidget); // SnackBar
  });

  testWidgets('allowSave: false hides both save and share', (tester) async {
    // <temp png fixture>; pump with allowSave: false
    expect(find.byKey(const Key('media-viewer-save')), findsNothing);
    expect(find.byKey(const Key('media-viewer-share')), findsNothing);
  });

  testWidgets('a failing save shows an error snackbar, not a crash',
      (tester) async {
    final saver = FakeMediaSaver()..saveError = Exception('denied');
    // <temp png fixture>
    await tester.tap(find.byKey(const Key('media-viewer-save')));
    await tester.pump();
    await tester.pump();
    expect(find.text("Couldn't save — check Photos permission"),
        findsOneWidget);
  });
```

(For the `allowSave: false` case the `pump` helper gains an `allowSave` pass-through.)

- [ ] **Step 3: Run to verify failure**

Run: `flutter test test/ui/media_viewer_screen_test.dart`
Expected: FAIL.

- [ ] **Step 4: Implement**

`lib/services/media_saver.dart`:

```dart
import 'package:gal/gal.dart';

/// Injectable interface over "save this media file to the OS gallery", so
/// the media viewer and its widget tests depend on this abstraction rather
/// than the real `gal` plugin (unavailable under `flutter test`).
abstract class MediaSaver {
  /// Saves the image file at [path] to the photo library. Throws on
  /// failure (e.g. permission denied) — callers surface that in UI.
  Future<void> saveImage(String path);

  /// Saves the video file at [path] to the photo library. Same contract as
  /// [saveImage].
  Future<void> saveVideo(String path);
}

/// [MediaSaver] backed by the real `gal` plugin.
class GalMediaSaver implements MediaSaver {
  @override
  Future<void> saveImage(String path) => Gal.putImage(path);

  @override
  Future<void> saveVideo(String path) => Gal.putVideo(path);
}
```

`test/support/fake_media_saver.dart`:

```dart
import 'package:bluetooth_chat/services/media_saver.dart';

/// Scriptable [MediaSaver] fake — records calls, optionally throws.
class FakeMediaSaver implements MediaSaver {
  final savedImagePaths = <String>[];
  final savedVideoPaths = <String>[];

  /// If set, both save methods throw this instead of succeeding.
  Object? saveError;

  @override
  Future<void> saveImage(String path) async {
    if (saveError != null) throw saveError!;
    savedImagePaths.add(path);
  }

  @override
  Future<void> saveVideo(String path) async {
    if (saveError != null) throw saveError!;
    savedVideoPaths.add(path);
  }
}
```

`lib/app/providers.dart` — next to `voicePlayerProvider`:

```dart
/// Saves media files to the OS photo library (see [MediaSaver]). Widget
/// tests override this with `FakeMediaSaver`.
final mediaSaverProvider = Provider<MediaSaver>((ref) => GalMediaSaver());
```

(plus `import '../services/media_saver.dart';`)

`media_viewer_screen.dart` — AppBar gains actions:

```dart
        actions: [
          if (allowSave) ...[
            if (viewerKindFor(mime) == ViewerKind.image ||
                viewerKindFor(mime) == ViewerKind.video)
              IconButton(
                key: const Key('media-viewer-save'),
                icon: const Icon(Icons.download),
                tooltip: 'Save to Photos',
                onPressed: () => _save(context, ref),
              ),
            Builder(
              builder: (buttonContext) => IconButton(
                key: const Key('media-viewer-share'),
                icon: const Icon(Icons.ios_share),
                tooltip: 'Share',
                onPressed: () {
                  // Same iPad-popover anchoring as FileCard's share button.
                  final box =
                      buttonContext.findRenderObject() as RenderBox?;
                  final origin = (box != null && box.hasSize)
                      ? box.localToGlobal(Offset.zero) & box.size
                      : null;
                  unawaited(
                    SharePlus.instance.share(
                      ShareParams(
                        files: [XFile(path)],
                        sharePositionOrigin: origin,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
```

and the save handler on the class:

```dart
  Future<void> _save(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final saver = ref.read(mediaSaverProvider);
    try {
      if (viewerKindFor(mime) == ViewerKind.video) {
        await saver.saveVideo(path);
      } else {
        await saver.saveImage(path);
      }
      messenger.showSnackBar(
        const SnackBar(content: Text('Saved to Photos')),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text("Couldn't save — check Photos permission"),
        ),
      );
    }
  }
```

Imports to add there: `dart:async` (unawaited), `package:share_plus/share_plus.dart`, `../../app/providers.dart`.

- [ ] **Step 5: Run tests, full suite + analyze, iOS build check, commit**

Run: `flutter test test/ui/media_viewer_screen_test.dart && flutter analyze && flutter test`
Run: `flutter build ios --no-codesign 2>&1 | tail -3`

```bash
git add pubspec.yaml pubspec.lock lib/services/media_saver.dart test/support/fake_media_saver.dart lib/app/providers.dart lib/ui/media/media_viewer_screen.dart test/ui/media_viewer_screen_test.dart ios/Runner/Info.plist android/app/src/main/AndroidManifest.xml
git commit -m "feat(media): save images/videos to Photos via gal; share from viewer

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: F2 verification

**Files:** none

- [ ] **Step 1: Full gate**

Run: `flutter analyze && flutter test`
Expected: clean; all green.

- [ ] **Step 2: Report**

Report honestly, listing what is device-checkpoint-only (video playback, PDF rendering, actual Photos save, share sheet). Controller runs the whole-feature review.
