import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffprobe_kit.dart';

import '../render/ffmpeg_render_backend.dart';

/// Duration and frame rate of a clip, read once when the editor opens it.
class ClipMetadata {
  const ClipMetadata({
    required this.durationMs,
    required this.fps,
    this.width = 0,
    this.height = 0,
  });

  final int durationMs;
  final double fps;
  final int width;
  final int height;
}

/// Wraps FFprobe so the editor never guesses at a clip's length.
Future<ClipMetadata> probeClip(String path) async {
  final info = await FfmpegRenderBackend.probe(path);
  return ClipMetadata(
    durationMs: (info.frames / info.fps * 1000).round(),
    fps: info.fps,
    width: info.width,
    height: info.height,
  );
}

/// Length of an audio file in milliseconds, for the music trim sliders.
///
/// Returns 0 when FFprobe cannot read it — the UI treats that as "still
/// loading" rather than offering sliders over an unknown range.
Future<int> probeAudioDuration(String path) async {
  final session = await FFprobeKit.getMediaInformation(path);
  final seconds = double.tryParse(
    session.getMediaInformation()?.getDuration() ?? '',
  );
  return seconds == null ? 0 : (seconds * 1000).round();
}
