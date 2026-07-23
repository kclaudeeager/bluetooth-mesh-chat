import 'dart:typed_data';

import 'package:bluetooth_chat/services/voice_recorder.dart';

/// Scriptable [VoiceRecorder] fake for widget/unit tests that need a
/// recording backend without touching the real `record` plugin (which
/// isn't available under `flutter test`'s host platform) OR real disk I/O.
///
/// Every call is recorded so tests can assert on what the mic recording UI
/// (`_ChatInputRow` in `lib/ui/chat/chat_screen.dart`) actually did; [stop]
/// resolves to [stopBytes] -- the "recorded" audio bytes the widget then
/// hands to `ChatService.sendFileDm` -- with no file ever touched.
class FakeVoiceRecorder implements VoiceRecorder {
  FakeVoiceRecorder({this.hasPermissionResult = true, Uint8List? stopBytes})
      : stopBytes = stopBytes ?? Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);

  /// The value [hasPermission] resolves to.
  bool hasPermissionResult;

  /// The bytes [stop] resolves to (the "recorded" audio).
  Uint8List? stopBytes;

  int hasPermissionCallCount = 0;
  int startCallCount = 0;
  int stopCallCount = 0;
  int cancelCallCount = 0;
  bool _isRecording = false;

  /// If set, [start] awaits this before completing -- lets a test hold
  /// `start()` "in flight" to simulate a widget being disposed while it's
  /// still pending (the async-start race a `_ChatInputRow` dispose fix must
  /// guard against).
  Future<void>? startDelay;

  @override
  Future<bool> hasPermission() async {
    hasPermissionCallCount++;
    return hasPermissionResult;
  }

  @override
  Future<void> start() async {
    startCallCount++;
    if (startDelay != null) await startDelay;
    _isRecording = true;
  }

  @override
  Future<Uint8List?> stop() async {
    stopCallCount++;
    _isRecording = false;
    return stopBytes;
  }

  @override
  Future<void> cancel() async {
    cancelCallCount++;
    _isRecording = false;
  }

  @override
  Future<bool> get isRecording async => _isRecording;
}
