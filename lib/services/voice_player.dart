import 'package:just_audio/just_audio.dart';

/// Injectable interface over an audio-playback engine, so
/// `VoiceMessageBubble` (`lib/ui/chat/voice_message_bubble.dart`) and its
/// widget tests depend on this abstraction rather than the real
/// `just_audio` plugin -- which isn't available under `flutter test`'s host
/// platform. Deliberately small: just enough for a play/pause + progress
/// UI, not a general media-player API.
abstract class VoicePlayer {
  /// Loads [path] (a local file) if it isn't already the active one, then
  /// plays/resumes from wherever [pause] last left it (or the beginning, if
  /// nothing was played yet, or a different [path] was last active).
  Future<void> play(String path);

  /// Pauses playback in place; a following [play] with the SAME path
  /// resumes rather than restarting.
  Future<void> pause();

  /// Stops playback and resets position to the beginning; [currentPath]
  /// becomes `null`.
  Future<void> stop();

  /// The path most recently passed to [play] (i.e. the "loaded"/active
  /// file), or `null` if nothing has been played yet or [stop] was called.
  ///
  /// A single [VoicePlayer] instance is shared across every
  /// `VoiceMessageBubble` in the chat (only one voice note plays at a
  /// time, matching typical chat-app UX) -- each bubble compares this
  /// against its own message's `localPath` to decide whether IT is the one
  /// currently showing live position/playing state.
  String? get currentPath;

  /// Emits the current playback position as it advances.
  Stream<Duration> get positionStream;

  /// Emits whether playback is currently active.
  Stream<bool> get playingStream;

  /// The duration of the currently-loaded file, if known yet.
  Duration? get duration;

  /// Reads the total duration of the audio file at [path] WITHOUT touching
  /// the shared playback state ([currentPath]/streams) -- implementations
  /// use a throwaway decoder. Returns null if the duration can't be
  /// determined (missing/corrupt file).
  Future<Duration?> probeDuration(String path);

  Future<void> dispose();
}

/// [VoicePlayer] implementation backed by the real `just_audio` plugin's
/// [AudioPlayer].
class JustAudioVoicePlayer implements VoicePlayer {
  JustAudioVoicePlayer() : _player = AudioPlayer();

  final AudioPlayer _player;
  String? _currentPath;

  @override
  Future<void> play(String path) async {
    if (_currentPath != path) {
      await _player.setFilePath(path);
      _currentPath = path;
    }
    await _player.play();
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.stop();
    _currentPath = null;
  }

  @override
  String? get currentPath => _currentPath;

  @override
  Stream<Duration> get positionStream => _player.positionStream;

  @override
  Stream<bool> get playingStream => _player.playingStream;

  @override
  Duration? get duration => _player.duration;

  @override
  Future<Duration?> probeDuration(String path) async {
    final probe = AudioPlayer();
    try {
      return await probe.setFilePath(path);
    } catch (_) {
      return null;
    } finally {
      await probe.dispose();
    }
  }

  @override
  Future<void> dispose() => _player.dispose();
}
