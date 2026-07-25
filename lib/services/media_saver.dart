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
