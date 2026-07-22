import 'package:record/record.dart';

/// Injectable interface over an audio-recording engine, so the mic
/// recording UI (`_ChatInputRow` in `lib/ui/chat/chat_screen.dart`) and its
/// widget tests depend on this abstraction rather than the real `record`
/// plugin -- which isn't available under `flutter test`'s host platform.
abstract class VoiceRecorder {
  /// Checks (and, per `record`'s own default, requests if not yet decided)
  /// microphone permission.
  Future<bool> hasPermission();

  /// Starts recording to [path] (an m4a/AAC file). The caller is
  /// responsible for choosing a writable location -- e.g. a temp file via
  /// `dart:io`'s `Directory.systemTemp`, deliberately NOT `path_provider`,
  /// so choosing it stays free of any platform-channel dependency beyond
  /// the recorder itself (this is what keeps the recording UI's widget
  /// tests from ever touching a real plugin).
  Future<void> start(String path);

  /// Stops the current recording and returns the path it was written to
  /// (the same [path] passed to [start]), or `null` if nothing was
  /// recording.
  Future<String?> stop();

  /// Stops and discards the current recording -- no file is left behind.
  Future<void> cancel();

  Future<bool> get isRecording;
}

/// [VoiceRecorder] implementation backed by the real `record` plugin's
/// [AudioRecorder], encoding to AAC-LC in an MPEG-4 container (the `.m4a` /
/// `audio/mp4` voice notes ride to `ChatService.sendFileDm` as -- see
/// `_ChatInputRow` in chat_screen.dart).
class RecordVoiceRecorder implements VoiceRecorder {
  RecordVoiceRecorder() : _recorder = AudioRecorder();

  final AudioRecorder _recorder;

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<void> start(String path) {
    return _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: path,
    );
  }

  @override
  Future<String?> stop() => _recorder.stop();

  @override
  Future<void> cancel() => _recorder.cancel();

  @override
  Future<bool> get isRecording => _recorder.isRecording();
}
