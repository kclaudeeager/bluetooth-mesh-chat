import 'dart:io';
import 'dart:typed_data';

import 'package:record/record.dart';

/// Injectable interface over an audio-recording engine, so the mic
/// recording UI (`_ChatInputRow` in `lib/ui/chat/chat_screen.dart`) and its
/// widget tests depend on this abstraction rather than the real `record`
/// plugin -- which isn't available under `flutter test`'s host platform.
///
/// The recorder owns the file lifecycle end to end: it picks its own temp
/// path in [start] and reads the recorded bytes back in [stop]. Keeping the
/// real `dart:io` file read INSIDE the (fakeable) recorder -- rather than in
/// the widget -- is deliberate: a real `File.readAsBytes()` future created
/// from a widget callback never completes under `flutter_test`'s fake-async
/// zone, so a widget that read the file itself couldn't be widget-tested
/// without touching disk. With the read behind this interface, tests
/// override the recorder with a fake that just returns bytes.
abstract class VoiceRecorder {
  /// Checks (and, per `record`'s own default, requests if not yet decided)
  /// microphone permission.
  Future<bool> hasPermission();

  /// Starts recording to a recorder-managed temp file (m4a/AAC).
  Future<void> start();

  /// Stops the current recording and returns its bytes (read back from the
  /// recorder's own file), or `null` if nothing was recording.
  Future<Uint8List?> stop();

  /// Stops and discards the current recording -- no file is left behind.
  Future<void> cancel();

  Future<bool> get isRecording;
}

/// [VoiceRecorder] implementation backed by the real `record` plugin's
/// [AudioRecorder], encoding to AAC-LC in an MPEG-4 container (the `.m4a` /
/// `audio/mp4` voice notes that `_ChatInputRow` sends via
/// `ChatService.sendFileDm`).
class RecordVoiceRecorder implements VoiceRecorder {
  RecordVoiceRecorder() : _recorder = AudioRecorder();

  final AudioRecorder _recorder;
  String? _path;

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<void> start() async {
    // A plain dart:io temp path -- deliberately not path_provider, so
    // nothing here depends on a platform channel beyond the recorder
    // plugin itself.
    _path = '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'bchat_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: _path!,
    );
  }

  @override
  Future<Uint8List?> stop() async {
    final path = await _recorder.stop();
    _path = null;
    if (path == null) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    // Best-effort cleanup of the recorder-managed temp file -- it's already
    // been read into [bytes] above (and persisted separately via
    // `ChatService.sendFileDm`'s own `FileStorage.saveBytes`, if sent), so
    // nothing else needs this temp copy; a failed delete must not break
    // stop() itself.
    try {
      await file.delete();
    } catch (_) {
      // Ignore -- leaking one stray temp file on a delete failure is far
      // better than throwing out of stop() after already having the bytes.
    }
    return bytes;
  }

  @override
  Future<void> cancel() => _recorder.cancel();

  @override
  Future<bool> get isRecording => _recorder.isRecording();
}
