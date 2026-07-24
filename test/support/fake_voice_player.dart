import 'dart:async';

import 'package:bluetooth_chat/services/voice_player.dart';

/// Scriptable [VoicePlayer] fake for widget/unit tests that need a playback
/// backend without touching the real `just_audio` plugin (which isn't
/// available under `flutter test`'s host platform).
///
/// Mirrors [JustAudioVoicePlayer]'s "resume same path, restart different
/// path" semantics closely enough for `VoiceMessageBubble` tests: [play]
/// records the call and flips [currentPath]/[playingStream] to reflect
/// playing; [pause] flips [playingStream] to not-playing without touching
/// [currentPath] (so a later [play] with the SAME path is a "resume", same
/// as the real player).
class FakeVoicePlayer implements VoicePlayer {
  FakeVoicePlayer({this.duration = const Duration(seconds: 5)});

  int playCallCount = 0;
  int pauseCallCount = 0;
  int stopCallCount = 0;
  String? lastPlayedPath;

  /// If set, [play] throws this instead of succeeding -- lets a test
  /// exercise `VoiceMessageBubble`'s play/pause error handling (e.g. the
  /// underlying file at `path` is gone).
  Object? playError;

  /// If set, [pause] throws this instead of succeeding.
  Object? pauseError;

  @override
  Duration? duration;

  @override
  String? currentPath;

  /// What [probeDuration] resolves to.
  Duration? probeDurationResult;

  int probeDurationCallCount = 0;
  String? lastProbedPath;

  final _playingController = StreamController<bool>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();

  @override
  Future<void> play(String path) async {
    playCallCount++;
    lastPlayedPath = path;
    if (playError != null) throw playError!;
    currentPath = path;
    _playingController.add(true);
  }

  @override
  Future<void> pause() async {
    pauseCallCount++;
    if (pauseError != null) throw pauseError!;
    _playingController.add(false);
  }

  @override
  Future<void> stop() async {
    stopCallCount++;
    currentPath = null;
    _playingController.add(false);
  }

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  /// Test hook: pushes a position update (the real player would emit these
  /// continuously while playing).
  void emitPosition(Duration position) => _positionController.add(position);

  @override
  Future<Duration?> probeDuration(String path) async {
    probeDurationCallCount++;
    lastProbedPath = path;
    return probeDurationResult;
  }

  @override
  Future<void> dispose() async {
    await _playingController.close();
    await _positionController.close();
  }
}
