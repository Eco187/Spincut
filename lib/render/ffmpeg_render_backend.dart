import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/session.dart';

import '../edit_plan/edit_plan.dart';
import '../storage/clip_storage.dart';
import 'render_backend.dart';

/// Frame rate and frame count of a source, as FFmpeg will see them.
class MediaInfo {
  const MediaInfo({required this.frames, required this.fps});

  final int frames;
  final double fps;
}

/// Thrown when a plan cannot be rendered or the engine fails.
class RenderException implements Exception {
  const RenderException(this.message, {this.retryable = false});

  final String message;

  /// True for failures that are inherent to the plan rather than to the
  /// encoder, so the hardware-to-software fallback must not retry them.
  final bool retryable;

  @override
  String toString() => message;
}

/// Renders an [EditPlan] with FFmpeg.
///
/// One trimmed, scaled base stream is split N ways and concatenated back
/// together, each leg carrying its own frame rate and optional time-reversal,
/// so a reverse pass is guaranteed to match its forward twin frame for frame.
class FfmpegRenderBackend implements RenderBackend {
  const FfmpegRenderBackend();

  static const int _defaultFps = 30;

  /// The device's own H.264 encoder, bundled in the min-gpl FFmpeg build.
  static const String _hardwareCodec = 'h264_mediacodec';

  /// CPU encoder: the fallback when the device codec rejects the config.
  static const String _softwareCodec = 'libx264';

  @override
  Future<File> render(
    EditPlan plan, {
    RenderProgressCallback? onProgress,
  }) async {
    final source = File(plan.sourcePath);
    if (!await source.exists()) {
      throw RenderException('Source video not found: ${plan.sourcePath}');
    }

    final info = await probe(plan.sourcePath);
    final outputPath = await _outputPathFor(plan);

    try {
      return await _encode(
        plan,
        info: info,
        outputPath: outputPath,
        codec: _hardwareCodec,
        onProgress: onProgress,
      );
    } on RenderException catch (hardware) {
      // MediaCodec availability varies by device and Android version, so a
      // hardware failure is retried on the CPU path rather than surfaced. A
      // zero-byte output means FFmpeg exited cleanly but wrote nothing — the
      // same retry would hit that again, so it stays the user-facing error.
      if (hardware.retryable) rethrow;
      debugPrint('SpinCut: hardware encoder $_hardwareCodec failed; '
          'falling back to $_softwareCodec. ${hardware.message}');
      return await _encode(
        plan,
        info: info,
        outputPath: outputPath,
        codec: _softwareCodec,
        onProgress: onProgress,
      );
    }
  }

  Future<File> _encode(
    EditPlan plan, {
    required MediaInfo info,
    required String outputPath,
    required String codec,
    RenderProgressCallback? onProgress,
  }) async {
    final arguments = buildFfmpegArguments(
      plan,
      frames: info.frames,
      fps: info.fps,
      outputPath: outputPath,
      codec: codec,
    );
    final session = await _execute(
      arguments,
      expectedOutputMs: plan.estimatedOutputDurationMs,
      onProgress: onProgress,
    );
    return _verify(session, arguments);
  }

  /// Reads the source's real frame rate and count.
  ///
  /// Phone footage is often variable-frame-rate, so `nb_frames` is absent from
  /// the container metadata and has to be derived from duration instead.
  static Future<MediaInfo> probe(String path) async {
    final session = await FFprobeKit.getMediaInformation(path);
    final info = session.getMediaInformation();
    final streams = info?.getStreams().where((s) => s.getType() == 'video');
    final video = (streams == null || streams.isEmpty) ? null : streams.first;

    if (info == null || video == null) {
      throw RenderException('No video stream found in $path');
    }

    final fps = _parseFrameRate(video.getAverageFrameRate()) ??
        _parseFrameRate(video.getRealFrameRate()) ??
        _defaultFps.toDouble();
    final durationMs = double.tryParse(info.getDuration() ?? '') ?? 0;
    final declaredFrames = int.tryParse(
      video.getStringProperty('nb_frames') ?? '',
    );
    final frames = declaredFrames ?? (durationMs * fps / 1000).round();

    if (frames <= 0) {
      throw RenderException('Source video reports no decodable frames.');
    }
    return MediaInfo(frames: frames, fps: fps);
  }

  /// Pure command construction, separated from execution so the frame math is
  /// testable without a device or the native binary.
  static List<String> buildFfmpegArguments(
    EditPlan plan, {
    required int frames,
    required double fps,
    required String outputPath,
    String codec = _softwareCodec,
  }) {
    if (fps <= 0) {
      throw RenderException('Source video reports an invalid frame rate.');
    }

    // trimEndMs is exclusive and FFmpeg's end_frame is too, so the converted
    // indices pass straight through. Clamping keeps a stale plan from naming a
    // frame the source does not contain.
    final startFrame =
        (plan.trimStartMs / 1000.0 * fps).floor().clamp(0, frames).toInt();
    final endFrame =
        (plan.trimEndMs / 1000.0 * fps).ceil().clamp(0, frames).toInt();
    if (endFrame <= startFrame) {
      throw RenderException('Trim range selects no frames from this source.');
    }

    final passes = plan.passes;
    if (passes.isEmpty) {
      throw RenderException('The plan selects no passes to render.');
    }
    // Labels for the split outputs and the concat inputs, without List.toString
    // separators leaking into the filtergraph.
    final legs = [for (var i = 0; i < passes.length; i++) _label(i)];
    final legOuts = [for (var i = 0; i < passes.length; i++) _label(i, 'out')];

    final size = '${plan.outputWidth}x${plan.outputHeight}';
    // One trimmed, scaled base at the source rate. Speed is folded into each
    // leg's frame-rate stage rather than a setpts stretch: `fps=N/speed`
    // resamples to fewer or more frames, which keeps every pass on whole-frame
    // boundaries and leaves a reverse leg frame-identical to its forward twin.
    final baseChain = <String>[
      'trim=start_frame=$startFrame:end_frame=$endFrame',
      'setpts=PTS-STARTPTS',
      'scale=$size:force_original_aspect_ratio=increase',
      // crop takes named dimensions; a bare WxH is read as an expression for
      // the width and fails with "Invalid chars 'x1920'".
      'crop=w=${plan.outputWidth}:h=${plan.outputHeight}',
      'format=yuv420p',
    ];

    final graph = StringBuffer();
    if (passes.length == 1) {
      // A single pass needs no split/concat; its speed rides in the base chain.
      final pass = passes.single;
      graph.write(
        '[0:v]${[...baseChain, 'fps=${_roundFps(fps / pass.speedFactor)}'].join(',')}[base];',
      );
      graph.write(pass.reverse ? '[base]reverse[outv]' : '[base]null[outv]');
    } else {
      graph.write('[0:v]${baseChain.join(',')}[base];');
      // [base] must be consumed by the split itself: a `;` before split leaves
      // its input pad unlabeled and FFmpeg aborts with "Cannot find a matching
      // stream for unlabeled input pad 0".
      graph.write('[base]split=${passes.length}${legs.map(_bracketed).join()};');
      for (var i = 0; i < passes.length; i++) {
        final pass = passes[i];
        final stages = <String>['fps=${_roundFps(fps / pass.speedFactor)}'];
        if (pass.reverse) stages.add('reverse');
        graph.write('${_bracketed(legs[i])}${stages.join(',')}${_bracketed(legOuts[i])};');
      }
      graph.write(
        '${legOuts.map(_bracketed).join()}concat=n=${passes.length}:v=1:a=0[outv]',
      );
    }

    return [
      '-y',
      '-i',
      plan.sourcePath,
      '-filter_complex',
      graph.toString(),
      '-map',
      '[outv]',
      '-an',
      '-c:v',
      codec,
      // MediaCodec has no CRF; it takes an average bitrate instead. The CPU
      // path keeps quality-based encoding.
      if (codec == _softwareCodec) ...[
        '-preset', 'veryfast', '-crf', '23',
      ] else ...[
        '-b:v', '${_hardwareBitrate(plan)}k',
      ],
      '-pix_fmt',
      'yuv420p',
      '-movflags',
      '+faststart',
      outputPath,
    ];
  }

  /// Pad filter labels so concat receives its inputs in pass order.
  static String _label(int index, [String suffix = '']) => 'p$index$suffix';

  static String _bracketed(String label) => '[$label]';

  /// Rough target for the hardware encoder, scaled with pixel count at the
  /// output frame rate. MediaCodec honours an average bitrate rather than a
  /// quality factor, so the source's variable rate is not what it encodes at.
  static int _hardwareBitrate(EditPlan plan) {
    final pixels = plan.outputWidth * plan.outputHeight;
    final kbps = (pixels * _defaultFps / 1000 * 0.09).round();
    return kbps.clamp(2000, 16000);
  }

  static double? _parseFrameRate(String? value) {
    if (value == null || value.isEmpty || value == '0/0') return null;
    final parts = value.split('/');
    final num = double.tryParse(parts.first);
    final den = parts.length > 1 ? double.tryParse(parts[1]) : 1.0;
    if (num == null || den == null || den <= 0) return null;
    final rate = num / den;
    return rate.isFinite && rate > 0 ? rate : null;
  }

  static String _roundFps(double fps) {
    final rounded = fps.round();
    return rounded <= 0 ? '$_defaultFps' : '$rounded';
  }

  static Future<String> _outputPathFor(EditPlan plan) async {
    final dir = await ClipStorage.rendersPath();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    return '$dir${Platform.pathSeparator}spincut_render_$stamp.mp4';
  }

  static Future<Session> _execute(
    List<String> arguments, {
    required int expectedOutputMs,
    RenderProgressCallback? onProgress,
  }) async {
    if (onProgress == null) {
      return FFmpegKit.executeWithArguments(arguments);
    }

    // Statistics.getTime() is output milliseconds already, so dividing by the
    // planned output length gives a 0..1 fraction directly.
    FFmpegKitConfig.enableStatisticsCallback((stats) {
      if (expectedOutputMs <= 0) return;
      final fraction = stats.getTime() / expectedOutputMs;
      onProgress(fraction > 0.99 ? 0.99 : fraction);
    });

    try {
      return await FFmpegKit.executeWithArguments(arguments);
    } finally {
      FFmpegKitConfig.enableStatisticsCallback(null);
    }
  }

  static Future<File> _verify(Session session, List<String> arguments) async {
    final code = await session.getReturnCode();
    if (!ReturnCode.isSuccess(code)) {
      // getAllLogsAsString carries the filter-parse errors; getFailStackTrace
      // carries the crash that follows them (OOM during `reverse` allocation,
      // unsupported codec). Neither reaches logcat, so this is the only way a
      // user can report what actually broke.
      final details = [
        _failureLines(await session.getAllLogsAsString() ?? ''),
        _failureLines(await session.getFailStackTrace() ?? ''),
      ].where((part) => part.isNotEmpty).join('\n');
      throw RenderException(
        'FFmpeg failed (${code?.getValue()}).\n$_oomHint$details'.trim(),
      );
    }

    final output = File(arguments.last);
    if (!await output.exists() || await output.length() == 0) {
      throw RenderException(
        'FFmpeg reported success but wrote no output file.',
        retryable: true,
      );
    }
    // A killed encoder can still leave a multi-megabyte `ftyp free mdat` shell
    // and exit 0. Size alone would call that a finished spin; the player finds
    // nothing to index. `+faststart` writes moov first, so scan only the head.
    if (!await _hasMoovBox(output)) {
      await output.delete();
      throw RenderException(
        'The render was interrupted and left an unplayable file.',
        retryable: true,
      );
    }
    return output;
  }

  /// Whether [file] starts with an MP4 header that carries its `moov` index.
  static Future<bool> _hasMoovBox(File file) async {
    const magic = [0x6d, 0x6f, 0x6f, 0x76]; // 'moov'
    RandomAccessFile? raf;
    try {
      if (await file.length() < 16) return false;
      raf = await file.open();
      final head = await raf.read(256 * 1024);
      for (var i = 0; i + magic.length <= head.length; i++) {
        if (head[i] == magic[0] &&
            head[i + 1] == magic[1] &&
            head[i + 2] == magic[2] &&
            head[i + 3] == magic[3]) {
          return true;
        }
      }
      return false;
    } on FileSystemException {
      return false;
    } finally {
      await raf?.close();
    }
  }

  /// The last few meaningful lines of an FFmpeg log, skipping progress spam.
  /// The banner is ~20 lines of version noise; the actionable line (filter
  /// parse errors, missing codecs) comes after it.
  static String _failureLines(String log) {
    final lines = log
        .split('\n')
        .where((line) =>
            line.trim().isNotEmpty &&
            !line.contains('frame=') &&
            !line.startsWith('  configuration:') &&
            !line.startsWith('  lib'))
        .toList(growable: false);
    return lines.length <= 6
        ? lines.join('\n')
        : lines.sublist(lines.length - 6).join('\n');
  }

  /// `reverse` holds a whole leg in RAM, so multi-reverse spins are the one
  /// path where FFmpeg runs out of memory instead of failing to parse. Naming
  /// the cause turns an opaque exit code 1 into something the user can act on.
  static const _oomHint = 'This render may have run out of memory. '
      'Try a shorter clip or fewer reverse passes.\n';
}
