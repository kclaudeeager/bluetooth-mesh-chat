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
