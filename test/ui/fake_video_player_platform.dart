import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// In-memory stand-in for the video codec so widget tests can drive real
/// playback state. Registered as `VideoPlayerPlatform.instance`, which lets the
/// editor screen keep its production player wiring under test.
class FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  final Map<int, StreamController<VideoEvent>> _streams =
      <int, StreamController<VideoEvent>>{};
  final Map<int, bool> _playing = <int, bool>{};
  final Set<int> _looping = <int>{};
  int _nextId = 1;

  /// Last position each player was asked to seek to, or where fake playback has
  /// advanced to. Keyed by player id.
  final Map<int, Duration> positions = <int, Duration>{};

  /// How many players the app has created — and therefore how many times it has
  /// asked for a preview surface. The newest id is always this value.
  int get createdCount => _nextId - 1;

  /// Ids the app has asked to loop.
  Set<int> get loopingIds => _looping;

  /// Ids currently playing, so a test can tell "a player exists" apart from
  /// "the clip is actually moving".
  Set<int> get playingIds =>
      _playing.entries.where((e) => e.value).map((e) => e.key).toSet();

  /// Metadata every new player reports, mirroring what a codec would read off
  /// a real file. When null the player stays uninitialised.
  VideoEvent? initializedEvent;

  /// Playback advances once per [Duration] tick while a player is playing.
  static const Duration _frameStep = Duration(milliseconds: 100);

  void emit(int playerId, VideoEvent event) => _streams[playerId]?.add(event);

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final playerId = _nextId++;
    final stream = StreamController<VideoEvent>();
    _streams[playerId] = stream;
    positions[playerId] = Duration.zero;
    _playing[playerId] = false;
    final event = initializedEvent;
    if (event != null) {
      // Defer so the controller's listener is attached first, matching how a
      // real platform delivers its handshake after create() returns.
      scheduleMicrotask(() => stream.add(event));
    }
    return playerId;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _streams[playerId]!.stream;

  @override
  Future<void> play(int playerId) async {
    _playing[playerId] = true;
  }

  @override
  Future<void> pause(int playerId) async {
    _playing[playerId] = false;
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async {
    if (_playing[playerId] ?? false) {
      final next = positions[playerId] ?? Duration.zero;
      positions[playerId] = next + _frameStep;
    }
    return positions[playerId] ?? Duration.zero;
  }

  @override
  Future<void> dispose(int playerId) async {
    await _streams.remove(playerId)?.close();
    positions.remove(playerId);
    _playing.remove(playerId);
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    if (looping) {
      _looping.add(playerId);
    } else {
      _looping.remove(playerId);
    }
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.shrink();
}
