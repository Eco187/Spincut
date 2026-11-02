import '../render/ffmpeg_render_backend.dart';

/// Duration and frame rate of a clip, read once when the editor opens it.
class ClipMetadata {
  const ClipMetadata({required this.durationMs, required this.fps});

  final int durationMs;
  final double fps;
}

/// Wraps FFprobe so the editor never guesses at a clip's length.
Future<ClipMetadata> probeClip(String path) async {
  final info = await FfmpegRenderBackend.probe(path);
  return ClipMetadata(
    durationMs: (info.frames / info.fps * 1000).round(),
    fps: info.fps,
  );
}
