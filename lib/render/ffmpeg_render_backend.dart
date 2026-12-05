import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/session.dart';

import '../edit_plan/edit_plan.dart';
import '../edit_plan/effects.dart';
import '../edit_plan/frame_math.dart';
import '../edit_plan/motion_sequence.dart';
import '../edit_plan/style.dart';
import '../storage/clip_storage.dart';
import 'render_backend.dart';

/// Frame rate and frame count of a source, as FFmpeg will see them.
class MediaInfo {
  const MediaInfo({
    required this.frames,
    required this.fps,
    this.width = 0,
    this.height = 0,
  });

  final int frames;
  final double fps;
  final int width;
  final int height;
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

/// One FFmpeg invocation of a multi-part render.
///
/// [partName] is the file this part writes inside the output directory; it is
/// empty for a single-graph plan that writes the finished spin itself.
/// [durationMs] is how much of the final video the part contributes, used to
/// weight progress across the sequence.
class RenderPart {
  const RenderPart({
    required this.partName,
    required this.durationMs,
    required this.arguments,
  });

  final String partName;
  final double durationMs;
  final List<String> arguments;

  /// The filter graph, pulled out of the command line for tests and logs.
  String get graph => arguments[arguments.indexOf('-filter_complex') + 1];
}

/// Renders an [EditPlan] with FFmpeg.
///
/// Speed rides in each leg's `fps` stage rather than a `setpts` stretch, so a
/// reverse twin stays frame-identical to its forward sibling.
///
/// Reversal is the expensive part. FFmpeg's `reverse` filter buffers every
/// frame of its input in RAM — measured at ~3.7 MB per 1080x1920 frame, so a
/// whole 15-second leg needs 1.7 GB and lmkd kills the app on a 3.7 GB phone.
/// Reversing inside one graph does not help either: forking a leg into a pad
/// per frame with `segment` + `select` + `concat` crashes libavfilter while it
/// parses the graph, at any window size. So a reversed leg is cut into windows
/// of at most [reversalWindow] frames, each window reversed by its own process,
/// and the finished legs are stitched by a lossless copy pass. Peak memory then
/// depends on the window size instead of the clip length.
class FfmpegRenderBackend implements RenderBackend {
  const FfmpegRenderBackend();

  static const int _defaultFps = 30;

  /// The device's own H.264 encoder, bundled in the min-gpl FFmpeg build.
  static const String _hardwareCodec = 'h264_mediacodec';

  /// CPU encoder. Every video part uses it.
  static const String _softwareCodec = 'libx264';

  /// Whether parts are encoded with the phone's MediaCodec. Off on purpose:
  /// MediaCodec is handed planar yuv420p by FFmpeg, but many phone encoders
  /// expect semi-planar NV12 and need 16-aligned strides, so 1080-wide frames
  /// came out with a green band across the top. libx264 has none of that. The
  /// hardware path is kept for devices known to be clean.
  static const bool useHardwareEncoder = false;

  /// Encoder for the music/frame mux pass. That pass always re-encodes — the
  /// frame overlay lives in its filter graph — and it runs once over the whole
  /// spin, so a plain CPU encode avoids the MediaCodec variants' quirks with
  /// mixed stream inputs (an Annex-B part list plus an MP4 audio input).
  static const String _muxCodec = _softwareCodec;

  /// Sample rate every audio stage is forced to. Mixing streams from different
  /// sources requires one rate everywhere; 44.1 kHz is the AAC/SWRePack safe.
  static const int _audioSampleRate = 44100;

  /// Frames per reversal window. `reverse` holds each of them in RAM, so this is
  /// the memory budget: at 1080x1920 a frame costs ~3.7 MB, which puts a window
  /// near 220 MB — inside what lmkd leaves a foreground app on a 3.7 GB phone,
  /// where the old whole-leg buffer reached 1.7 GB and got the process killed.
  /// Legs no longer than one window still reverse in a single process.
  static const int reversalWindow = 60;

  @override
  Future<File> render(
    EditPlan plan, {
    RenderProgressCallback? onProgress,
  }) async {
    final source = File(plan.sourcePath);
    if (!await source.exists()) {
      throw RenderException('Source video not found: ${plan.sourcePath}');
    }

    // Music, banner and frame are optional extras. A spin with none of them is
    // the default; when the event names one it is added, and when the named
    // file has since vanished the spin still renders without it rather than
    // failing the whole render.
    if (plan.music != null && !await File(plan.music!.sourcePath).exists()) {
      plan = plan.copyWith(music: EditPlan.clearOptional);
    }
    if (!plan.overlay.isNone && !await File(plan.overlay.sourcePath).exists()) {
      plan = plan.copyWith(overlay: OverlayStyle.none);
    }

    final info = await probe(plan.sourcePath);
    final outputPath = await _outputPathFor(plan);

    final firstCodec = useHardwareEncoder ? _hardwareCodec : _softwareCodec;
    try {
      return await _encode(
        plan,
        info: info,
        outputPath: outputPath,
        codec: firstCodec,
        onProgress: onProgress,
      );
    } on RenderException catch (hardware) {
      // Nothing to fall back to when the CPU encoder itself was the one used.
      if (firstCodec == _softwareCodec) rethrow;
      // MediaCodec availability varies by device and Android version, so a
      // hardware failure is retried on the CPU path rather than surfaced. A
      // zero-byte output means FFmpeg exited cleanly but wrote nothing — the
      // same retry would hit that again, so it stays the user-facing error.
      if (hardware.retryable) rethrow;
      debugPrint(
        'SpinCut: hardware encoder $_hardwareCodec failed; '
        'falling back to $_softwareCodec. ${hardware.message}',
      );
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
    final parts = buildRenderParts(
      plan,
      frames: info.frames,
      fps: info.fps,
      outputPath: outputPath,
      codec: codec,
    );

    // One number for the whole spin: the parts' own frame counts when they are
    // stitched separately, the probed estimate when a single graph writes it all.
    final durationMs = plan.estimatedOutputDurationMs(info.frames, info.fps);

    // Impact whooshes are laid in the same once-only pass as the music, so a
    // turn never restarts the soundtrack. Their timestamps come from the same
    // segment walk that produced the parts.
    final whooshes = _whooshTimes(plan, info.frames, info.fps);

    if (parts.length == 1 && parts.single.partName.isEmpty) {
      // Nothing to stitch: the single graph writes the finished spin and its
      // own output clock drives the progress bar.
      final session = await _execute(
        parts.single.arguments,
        expectedOutputMs: durationMs,
        onProgress: onProgress,
      );
      return _verify(session, parts.single.arguments.last);
    }

    final dir = _directoryOf(outputPath);
    final listFile = File(_join(dir, 'spincut_concat.txt'));
    // The frame border rides inside each part, so a plain stitch stays a
    // stream copy. The parts are MPEG-TS with their durations pinned in the
    // playlist: MPEG-PS reports a short final frame, and a mixed-rate tail
    // makes that error larger, both of which used to pull later parts earlier.
    // Music, the logo and the impact whooshes cannot ride the concat demuxer
    // (it splices video-only streams), so when any is on the parts land in a
    // silent intermediate and a second pass lays the track under, and the image
    // over, the whole spin — once, so none of them restarts at a leg boundary.
    // That pass copies the video unless it has to draw the logo over it, which
    // removes a full-resolution re-encode from the common music-only render.
    final needsMux =
        plan.music != null || !plan.overlay.isNone || whooshes.isNotEmpty;
    final silentVideo = needsMux ? _join(dir, 'spin_stitched.mp4') : null;
    final totalMs =
        parts.fold<double>(0, (sum, p) => sum + p.durationMs) +
        (needsMux ? durationMs.toDouble() : 0);
    var doneMs = 0.0;
    try {
      await listFile.writeAsString(concatListFor(parts));
      for (final part in parts) {
        await _run(
          part,
          onProgress: (fraction) {
            // Each part encodes only its own slice, so its progress counts
            // against the whole spin in proportion to its duration.
            onProgress?.call(
              ((doneMs + fraction * part.durationMs) / totalMs).clamp(
                0.0,
                0.99,
              ),
            );
          },
        );
        doneMs += part.durationMs;
      }
      final stitched = silentVideo ?? outputPath;
      final concat = _concatArguments(listFile.path, stitched);
      final joined = await _execute(
        concat,
        expectedOutputMs: durationMs,
        // The copy pass runs at many times real time; forwarding it would send
        // the bar back toward zero after the per-part ramp.
        onProgress: null,
      );
      await _verify(joined, stitched);
      if (!needsMux) return File(stitched);

      final muxed = await _execute(
        _muxArguments(plan, info, stitched, outputPath, whooshes: whooshes),
        expectedOutputMs: durationMs,
        onProgress: (fraction) => onProgress?.call(
          ((doneMs + fraction * durationMs) / totalMs).clamp(0.0, 0.99),
        ),
      );
      return await _verify(muxed, outputPath);
    } finally {
      for (final part in parts) {
        await _deleteQuietly(File(_join(dir, part.partName)));
      }
      await _deleteQuietly(listFile);
      if (silentVideo != null) {
        await _deleteQuietly(File(silentVideo));
      }
    }
  }

  Future<void> _run(
    RenderPart part, {
    RenderProgressCallback? onProgress,
  }) async {
    final session = await _execute(
      part.arguments,
      expectedOutputMs: part.durationMs.round(),
      onProgress: onProgress,
    );
    await _verify(session, part.arguments.last);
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

    final fps =
        _parseFrameRate(video.getAverageFrameRate()) ??
        _parseFrameRate(video.getRealFrameRate()) ??
        _defaultFps.toDouble();
    final durationMs = (double.tryParse(info.getDuration() ?? '') ?? 0) * 1000;
    // FFprobe reports width/height as JSON numbers and nb_frames as a string.
    // getStringProperty casts to String and throws "int is not a subtype of
    // String" on the numbers, so read the raw map and stringify every value.
    final props = video.getAllProperties();
    int? intProp(String key) => int.tryParse('${props?[key] ?? ''}');
    final declaredFrames = intProp('nb_frames');
    final frames = declaredFrames ?? (durationMs * fps / 1000).round();
    final width = intProp('width') ?? 0;
    final height = intProp('height') ?? 0;

    if (frames <= 0) {
      throw RenderException('Source video reports no decodable frames.');
    }
    return MediaInfo(frames: frames, fps: fps, width: width, height: height);
  }

  /// Pure command construction, separated from execution so the frame math is
  /// testable without a device or the native binary.
  ///
  /// Returns one part when no pass reverses — the whole spin in a single graph
  /// — otherwise one part per pass, each writing a raw H.264 elementary stream
  /// next to [outputPath] for [_encode] to concatenate.
  static List<RenderPart> buildRenderParts(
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
    final selection = selectionFrames(
      plan.trimStartMs,
      plan.trimEndMs,
      fps,
      frames,
    );
    if (selection.end <= selection.start) {
      throw RenderException('Trim range selects no frames from this source.');
    }

    // An authored sequence owns its own frame mapping, so it bypasses the
    // pass/slice maths entirely.
    final sequence = plan.sequence;
    if (sequence != null) {
      return _sequenceParts(plan, sequence, selection, fps, outputPath, codec);
    }

    final passes = plan.passes;
    if (passes.isEmpty) {
      throw RenderException('The plan selects no passes to render.');
    }

    // Each pass names the source frames it owns. A ramp splits the selection
    // into disjoint slices so the footage plays once; a plain boomerang has both
    // passes cover it whole, which is what makes the return leg a mirror.
    final slices = [
      for (final pass in passes)
        passFrames(pass, selection.start, selection.end, fps),
    ];
    for (final slice in slices) {
      if (slice.end <= slice.start) {
        throw RenderException('A pass of this effect selects no frames.');
      }
    }

    // A music track must be laid once across the whole spin, so any plan with
    // more than one leg — or a reversed single leg, whose graph is already the
    // multi-process stitch path — splits into silent parts and gets its audio
    // from the mux pass in [_encode]. Only forward-only spins have a one-graph
    // form that can carry an audio input.
    //
    // A logo follows the same once-only rule. A forward-only spin can composite
    // it in its own graph, unless music already requires the stitch path. A
    // reversed leg always uses the final mux so windows do not each decode it.
    // The frame border no longer forces a mux: it is baked into every part, so
    // a border-only spin is stitched and copied with no second encode.
    final oneProcess = !passes.any((p) => p.reverse);
    final needsMux =
        (plan.music != null && passes.length > 1) ||
        (!oneProcess && !plan.overlay.isNone);

    if (oneProcess && !needsMux) {
      // This graph writes the finished spin itself, so its output clock is what
      // drives the progress bar and its audio cap. Both need the *probed* frame
      // count: a plan built by the UI has never seen the probe, and estimating
      // without it falls back to milliseconds, which drifts off the renderer's
      // whole-frame boundaries.
      final durationMs = plan.estimatedOutputDurationMs(frames, fps);
      final info = MediaInfo(frames: frames, fps: fps);
      return [
        RenderPart(
          partName: '',
          durationMs: durationMs.toDouble(),
          arguments: _forwardOnlyArguments(
            plan,
            passes,
            slices,
            info,
            durationMs,
            outputPath,
            codec,
          ),
        ),
      ];
    }

    final dir = _directoryOf(outputPath);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final parts = <RenderPart>[];
    // Styling is applied once in the final mux pass. Baking it into each part
    // and then muxing music or a logo would draw the same border twice.
    for (var i = 0; i < passes.length; i++) {
      final pass = passes[i];
      final slice = slices[i];
      final stages = _legStages(
        plan,
        slice.start,
        slice.end,
        pass.speedFactor,
        fps,
      );
      // A forward leg buffers nothing on the way through, so it stays one part
      // and keeps the exact single-chain graph that renders correctly today.
      // A reversed leg is windowed after the speed resample, so each process only
      // ever feeds `reverse` a bounded number of frames — that bound, not the
      // clip length, sets peak memory.
      //
      // The frame count and its rate come from the same helper the plan's
      // duration estimate uses, so the two can never disagree about how long
      // this leg runs. `framesOut` is what the chain actually holds *before*
      // the apex drop, which is also what the leg's own fps stage was given —
      // only the window list below skips the duplicated turnaround frame.
      final leg = resampledFrameCount(
        slice.end - slice.start,
        fps,
        pass.speedFactor,
      );
      // The turnaround: a reversed leg opens on the frame the previous leg just
      // played. Emitting it again holds the picture for one extra frame exactly
      // where the spin changes direction, which reads as a hitch. Dropping that
      // frame makes the join 2N-1 instead of 2N.
      //
      // Windows are emitted newest-first, so the *last* part written holds the
      // leg's opening frames; skipping its first input frame removes the apex
      // without touching the forward twin's identical leg. The window bounds
      // index the chain's output, which still contains that frame, so the drop
      // belongs here rather than in the total above.
      final dropApex = pass.reverse && i > 0 && leg.frames > 1;
      var framesOut = leg.frames;
      final windows = pass.reverse ? (framesOut / reversalWindow).ceil() : 1;
      for (var w = 0; w < windows; w++) {
        // Newest window first — reading a leg back-to-front is the reversal.
        var from = pass.reverse ? (windows - 1 - w) * reversalWindow : 0;
        var size = pass.reverse
            ? (framesOut - from).clamp(1, reversalWindow)
            : framesOut;
        if (dropApex && w == windows - 1) {
          from += 1;
          size -= 1;
        }
        final name =
            'spin_${stamp}_${parts.length}'
            '${pass.reverse ? 'r' : 'f'}.ts';
        parts.add(
          RenderPart(
            partName: name,
            durationMs: size / leg.outFps * 1000,
            arguments: _encodeArguments(
              plan,
              pass.reverse
                  ? _windowGraph(plan, stages, from, size)
                  : '[0:v]${stages.join(',')}${_frameTail(plan)}[outv]',
              _join(dir, name),
              codec,
            ),
          ),
        );
      }
    }
    return parts;
  }

  /// Builds the parts for an authored [MotionSequence].
  ///
  /// One part per forward phase; a reversed phase is cut into reversal windows
  /// exactly like a catalogue pass, because `reverse` still buffers every frame
  /// it sees. The only new thing here is the join: the first part of a phase
  /// that changes direction carries the blur/punch transition, so the effect
  /// lands at the cut the viewer sees and never at an internal window boundary.
  static List<RenderPart> _sequenceParts(
    EditPlan plan,
    MotionSequence sequence,
    ({int start, int end}) selection,
    double fps,
    String outputPath,
    String codec,
  ) {
    final segments = sequence.segmentsToFrames(
      selection.start,
      selection.end,
      fps,
    );
    if (segments.isEmpty) {
      throw RenderException(
        'The motion sequence selects no footage from this clip.',
      );
    }

    final dir = _directoryOf(outputPath);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final parts = <RenderPart>[];
    final wantedJoin = transitionFrameCount(sequence, fps);
    final spec = motionStyleSpec(sequence.style);

    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];

      if (segment.hold) {
        final name = 'spin_${stamp}_${parts.length}h.ts';
        parts.add(
          RenderPart(
            partName: name,
            durationMs: segment.holdDurationMs.toDouble(),
            arguments: _encodeArguments(
              plan,
              _sequenceHoldGraph(plan, segment, fps),
              _join(dir, name),
              codec,
            ),
          ),
        );
        continue;
      }

      // A hold carries the direction it froze, so a real turn out of a freeze
      // still gets the join on the next moving leg.
      final changingDirection =
          i > 0 && segments[i - 1].reverse != segment.reverse;
      final joinFrames = changingDirection
          ? _joinFrameBudget(
              wantedJoin,
              segments[i - 1].outputFrames(fps),
              segment.outputFrames(fps),
            )
          : 0;

      // Ramp the tail of a leg that is about to turn. The body and the tail are
      // separate parts because FFmpeg's fps stage is fixed for a graph; making
      // the tail its own graph is cheaper and clearer than a piecewise setpts.
      final turnsNext =
          i + 1 < segments.length &&
          !segments[i + 1].hold &&
          segments[i + 1].reverse != segment.reverse;
      final ramp = turnsNext && spec.rampSpeed > 1
          ? math.min(spec.rampFrames, math.max(0, segment.frames - 1))
          : 0;

      // Playback order ends at the high frames of a forward leg and at the low
      // frames of a reverse leg, so the tail sits on opposite edges.
      final bodyStart = segment.reverse
          ? segment.startFrame + ramp
          : segment.startFrame;
      final bodyEnd = segment.reverse
          ? segment.endFrame
          : segment.endFrame - ramp;
      final bodyFrames = bodyEnd - bodyStart;
      final bodyStages = _legStages(plan, bodyStart, bodyEnd, 1.0, fps);

      if (!segment.reverse) {
        final name = 'spin_${stamp}_${parts.length}f.ts';
        parts.add(
          RenderPart(
            partName: name,
            durationMs: bodyFrames / fps * 1000,
            arguments: _encodeArguments(
              plan,
              _sequenceVideoGraph(
                plan,
                sequence,
                bodyStages,
                0,
                bodyFrames,
                reverse: false,
                joinFrames: joinFrames,
                travel: 1,
                fps: fps,
              ),
              _join(dir, name),
              codec,
            ),
          ),
        );
      } else {
        final windows = (bodyFrames / reversalWindow).ceil();
        for (var w = 0; w < windows; w++) {
          // Newest window first — reading a leg back-to-front is the reversal.
          final from = (windows - 1 - w) * reversalWindow;
          final size = (bodyFrames - from).clamp(1, reversalWindow).toInt();
          final name = 'spin_${stamp}_${parts.length}r.ts';
          parts.add(
            RenderPart(
              partName: name,
              durationMs: size / fps * 1000,
              arguments: _encodeArguments(
                plan,
                _sequenceVideoGraph(
                  plan,
                  sequence,
                  bodyStages,
                  from,
                  size,
                  reverse: true,
                  // The segment's opening frames are in the first part emitted,
                  // which is the newest window. The join budget was chosen from
                  // the *whole* leg, so an internal window cannot shorten it.
                  joinFrames: w == 0 ? math.min(joinFrames, size) : 0,
                  travel: -1,
                  fps: fps,
                ),
                _join(dir, name),
                codec,
              ),
            ),
          );
        }
      }

      if (ramp > 0) {
        final tailStart = segment.reverse
            ? segment.startFrame
            : segment.endFrame - ramp;
        final tailEnd = segment.reverse
            ? segment.startFrame + ramp
            : segment.endFrame;
        final tailLeg = resampledFrameCount(ramp, fps, spec.rampSpeed);
        final tailStages = _legStages(
          plan,
          tailStart,
          tailEnd,
          spec.rampSpeed,
          fps,
        );
        final name = 'spin_${stamp}_${parts.length}t.ts';
        parts.add(
          RenderPart(
            partName: name,
            durationMs: tailLeg.frames / tailLeg.outFps * 1000,
            arguments: _encodeArguments(
              plan,
              _sequenceVideoGraph(
                plan,
                sequence,
                tailStages,
                0,
                tailLeg.frames,
                reverse: segment.reverse,
                joinFrames: 0,
                travel: segment.reverse ? -1 : 1,
                fps: fps,
              ),
              _join(dir, name),
              codec,
            ),
          ),
        );
      }
    }
    return parts;
  }

  /// Caps the join at a third of the shorter leg.
  ///
  /// A seven-frame splice inside a nine-frame phase leaves almost no footage on
  /// either side of the cut, so the transition stops reading as a transition
  /// and starts reading as the shot. Two frames is the floor because a single
  /// frame cannot show a change over time.
  static int _joinFrameBudget(int wanted, int before, int after) {
    final shortLeg = math.min(before, after);
    final cap = math.max(2, shortLeg ~/ 3);
    return math.max(2, math.min(wanted, cap));
  }

  /// The video chain for one sequence part, with the direction-change
  /// transition spliced onto its opening frames.
  ///
  /// The transition is its own `trim` + `concat` rather than a timeline-enabled
  /// filter: `zoompan` has no `enable`, and a timeline option that a build
  /// silently lacked would fail the whole render. Splitting is boring and
  /// always works.
  static String _sequenceVideoGraph(
    EditPlan plan,
    MotionSequence sequence,
    List<String> stages,
    int from,
    int size, {
    required bool reverse,
    required int joinFrames,
    required int travel,
    required double fps,
  }) {
    final chain =
        '[0:v]${stages.join(',')},'
        'trim=start_frame=$from:end_frame=${from + size},'
        'setpts=PTS-STARTPTS'
        '${reverse ? ',reverse' : ''}';
    final tail = _frameTail(plan);

    final filters = joinFrames > 0
        ? _transitionFilters(
            sequence,
            joinFrames,
            plan.outputWidth,
            plan.outputHeight,
            fps,
            // The incoming leg's direction sets both the whip's sign and the
            // zoom's polarity: slamming into reverse punches in, releasing into
            // forward pulls out.
            travel: travel,
            zoomIn: reverse,
          )
        : '';
    if (filters.isEmpty) return '$chain$tail[outv]';

    // The freeze accent replaces the first frames of the join with a held
    // frame, then trims back to the authored join length so the cut does not
    // get longer.
    final freeze = _freezeStage(sequence, joinFrames, fps);
    final join = freeze.isEmpty ? filters : '$freeze,$filters';

    if (joinFrames >= size) return '$chain,$join$tail[outv]';

    return '$chain[leg];'
        '[leg]split=2[ta][tb];'
        '[ta]trim=start_frame=0:end_frame=$joinFrames,'
        'setpts=PTS-STARTPTS,$join[t];'
        '[tb]trim=start_frame=$joinFrames,setpts=PTS-STARTPTS[b];'
        '[t][b]concat=n=2:v=1:a=0$tail[outv]';
  }

  /// Holds the join's first frame for [freezeFrames] frames, then trims the
  /// result back to the original join length. `tpad` clones the frame at the
  /// head; the following `trim` discards the same number of frames from the
  /// tail, so the beat costs no output time.
  static String _freezeStage(MotionSequence sequence, int frames, double fps) {
    if (fps <= 0) return '';
    final spec = motionStyleSpec(sequence.style);
    final strength = sequence.intensity.clamp(0.0, 1.0);
    final hold = (spec.freezeFrames * strength).round();
    final holdFrames = math.min(hold, math.max(0, frames - 1));
    if (holdFrames <= 0) return '';
    return 'tpad=start_mode=clone:'
        'start_duration=${(holdFrames / fps).toStringAsFixed(4)},'
        'trim=duration=${(frames / fps).toStringAsFixed(4)},'
        'setpts=PTS-STARTPTS';
  }

  /// A hold phase's part: one source frame cloned for the authored duration.
  ///
  /// `tpad` repeats the frame at the clip's own rate and the trailing `trim`
  /// caps it to the exact hold, so a hold is measured in time rather than in
  /// whatever the source frame rate happens to be.
  static String _sequenceHoldGraph(
    EditPlan plan,
    MotionSegment segment,
    double fps,
  ) {
    final seconds = segment.holdDurationMs / 1000.0;
    final size = '${plan.outputWidth}x${plan.outputHeight}';
    return '[0:v]'
        'trim=start_frame=${segment.startFrame}:'
        'end_frame=${segment.startFrame + 1},'
        'setpts=PTS-STARTPTS,'
        'scale=$size:force_original_aspect_ratio=increase,'
        'crop=w=${plan.outputWidth}:h=${plan.outputHeight},'
        'setsar=1,'
        'format=yuv420p,'
        'fps=${_roundFps(fps)},'
        'tpad=stop_mode=clone:stop_duration=${seconds.toStringAsFixed(3)},'
        'trim=duration=${seconds.toStringAsFixed(3)},'
        'setpts=PTS-STARTPTS${_frameTail(plan)}[outv]';
  }

  /// Directional blur, a snap punch, a travel whip, an impact flash and an RGB
  /// split that decay back to the original framing over [frames].
  ///
  /// `avgblur` is anisotropic on purpose: `sizeY=1` blurs along the direction of
  /// travel, which reads as speed, while an isotropic `gblur` reads as a focus
  /// pull. The punch and whip live in `zoompan`'s `x`/`y` so they ride on the
  /// same filter instead of needing a second scaled canvas to crop into.
  ///
  /// [travel] is +1 for a leg playing forward and -1 for one playing backward.
  /// [zoomIn] chooses whether the punch slams in (turning into reverse) or
  /// releases out (turning back into forward), so two turns in one routine do
  /// not feel like the same cut twice.
  static String _transitionFilters(
    MotionSequence sequence,
    int frames,
    int outW,
    int outH,
    double fps, {
    required int travel,
    required bool zoomIn,
  }) {
    final spec = motionStyleSpec(sequence.style);
    final strength = sequence.intensity.clamp(0.0, 1.0);
    if (strength <= 0) return '';

    final blur = (spec.blurPx * strength).round().clamp(0, 200);
    final punch = spec.punch * strength;
    final shake = spec.shakePx * strength;
    final whip = spec.whipRatio * outW * strength;
    final stages = <String>[];
    if (blur > 0) stages.add('avgblur=sizeX=$blur:sizeY=1');
    // At 50 fps or more there are spare frames inside the join, so a two-frame
    // blend reads as filmic motion blur instead of a ghost. At 30 fps it would
    // smear every frame of the cut, which is why it stays off.
    if (fps >= 50) stages.add('tmix=frames=2');

    // The split runs after the blur so the channels separate, not smear back
    // together into a grey fringe.
    final split = (spec.rgbSplit * strength).round();
    if (split > 0) stages.add('rgbashift=rh=$split:bh=-$split');

    // A flash shorter than one frame would do nothing but cost a filter.
    final flash = spec.flashMs * strength / 1000;
    if (flash > 0 && flash * fps >= 1) {
      stages.add('fade=t=in:st=0:d=${flash.toStringAsFixed(3)}:color=white');
    }

    if (punch > 0 || shake >= 0.5 || whip >= 0.5) {
      final period = math.max(frames - 1, 1);
      final t = 'on/$period';
      final snap = spec.snap.clamp(0.1, 2.0);
      // Shake keeps the symmetric sine: it should be still at both ends.
      final wave = 'sin(PI*$t)';
      // The zoom is a hit, not a swell: it is at full punch on the first frame
      // of the new leg, exactly where the direction changes, then eases back to
      // the normal framing by the last frame of the join. A lower [snap] makes
      // the release steeper. Turning back into forward punches a little less
      // than slamming into reverse, so a routine does not repeat one cut.
      final decay = (1 + 1 / snap).toStringAsFixed(3);
      final hit = punch * (zoomIn ? 1.0 : 0.75);
      // A decaying second sine lets the framing dip just under the base before
      // it locks in; `max(1, ...)` keeps the source rectangle inside the frame.
      final overshoot = spec.overshoot * strength;
      final bounce = overshoot > 0
          ? '+${overshoot.toStringAsFixed(4)}*sin(2*PI*$t)*(1-$t)'
          : '';
      final zoom = 'max(1,1+${hit.toStringAsFixed(4)}*pow(1-$t,$decay)$bounce)';
      final xBase = 'iw/2-(iw/zoom/2)';
      final yBase = 'ih/2-(ih/zoom/2)';
      final whipWave = 'sin(PI*pow($t,0.45))';
      final whipSign = travel >= 0 ? '+' : '-';
      final x =
          'clip('
          '$xBase'
          '${whip >= 0.5 ? '$whipSign${whip.toStringAsFixed(2)}*$whipWave' : ''}'
          '${shake >= 0.5 ? '+${shake.toStringAsFixed(2)}*sin(on*2.1)*$wave' : ''}'
          ',0,iw-iw/zoom)';
      final y =
          'clip('
          '$yBase'
          '${shake >= 0.5 ? '+${shake.toStringAsFixed(2)}*cos(on*2.7)*$wave' : ''}'
          ',0,ih-ih/zoom)';
      stages.add(
        "zoompan=z='$zoom':x='$x':y='$y':d=1:"
        's=${outW}x$outH:fps=${_roundFps(fps)}',
      );
      // zoompan resets the sample aspect; every branch of the join must match
      // the untouched leg it is concatenated with.
      stages.add('setsar=1');
    }
    return stages.join(',');
  }

  /// Stages shared by every leg: trim, resize, then the speed resample.
  ///
  /// Speed is folded into a frame-rate stage rather than a `setpts` stretch:
  /// `fps=N/speed` resamples to fewer or more frames, which keeps every pass on
  /// whole-frame boundaries and leaves a reverse leg frame-identical to its
  /// forward twin.
  static List<String> _legStages(
    EditPlan plan,
    int startFrame,
    int endFrame,
    double speed,
    double fps,
  ) {
    final size = '${plan.outputWidth}x${plan.outputHeight}';
    return <String>[
      'trim=start_frame=$startFrame:end_frame=$endFrame', 'setpts=PTS-STARTPTS',
      'scale=$size:force_original_aspect_ratio=increase',
      // crop takes named dimensions; a bare WxH is read as an expression for
      // the width and fails with "Invalid chars 'x1920'".
      'crop=w=${plan.outputWidth}:h=${plan.outputHeight}',
      // Every part must agree on pixel aspect: the concat demuxer splices them
      // byte-for-byte, so a leg that silently kept the camera's SAR would make
      // the joined stream disagree with the others.
      'setsar=1',
      'format=yuv420p',
      'fps=${_roundFps(fps / speed)}',
    ];
  }

  /// The frame's stages as a comma-suffixed fragment, or empty when the plan
  /// has no frame.
  ///
  /// Styling is baked into every part rather than applied once in the mux pass.
  /// That lets a spin whose only extra is a border be stitched and copied with
  /// no second full-resolution encode — the mux used to decode and re-encode
  /// the whole video just to draw the border.
  static String _frameTail(EditPlan plan) => frameOverlayStages(
    plan.frame,
    plan.outputWidth,
    plan.outputHeight,
  ).map((stage) => ',$stage').join();

  /// Video stages that wrap the sized footage in the frame's border colour and
  /// draw a hairline at the inner edge. Appended after the leg's own chain.
  static List<String> frameOverlayStages(FrameStyle frame, int outW, int outH) {
    if (frame.isNone) return const [];
    final longEdge = outW >= outH ? outW : outH;
    final w = (longEdge * frame.thicknessRatio).round();
    // Both pairs are forced even so the padded canvas and the footage keep the
    // same aspect ratio — `pad` would otherwise shift the content off-centre
    // by a pixel when one dimension rounds differently.
    final border = w - (w % 2);
    final footageW = outW - 2 * border;
    final footageH = outH - 2 * border;
    final outline = frame.outline
        ? 'drawbox=x=$border:y=$border:'
              'w=$footageW:h=$footageH:'
              'color=${_contrastingOutline(frame)}:t=2'
        : null;
    return [
      'scale=${footageW}x$footageH:force_original_aspect_ratio=increase',
      'crop=w=$footageW:h=$footageH',
      'pad=w=$outW:h=$outH:x=$border:y=$border:'
          'color=${_hexColor(frame)}',
      'setsar=1',
      ?outline,
    ];
  }

  /// A black line on a light frame, white on a dark one.
  static String _contrastingOutline(FrameStyle frame) =>
      frame.luminance > 0.5 ? '0x141414' : '0xffffff';

  static String _hexColor(FrameStyle frame) =>
      '0x${frame.rgbInt.toRadixString(16).padLeft(6, '0')}';

  /// The `-i` slot the logo image occupies, or null when the plan has none.
  ///
  /// It is always index 1 because it is the first optional input added after
  /// the source. Keeping that fixed means a plan that gains a logo cannot
  /// silently move the music onto the image's slot.
  @visibleForTesting
  static int? logoInputIndex(EditPlan plan) => plan.overlay.isNone ? null : 1;

  /// The `-i` slot of the imported song: 2 once a logo has taken 1, otherwise
  /// the same 1 it used before overlays existed.
  @visibleForTesting
  static int musicInputIndex(EditPlan plan) => plan.overlay.isNone ? 1 : 2;

  /// Legacy fragment form of the logo composite. It is NOT valid FFmpeg filter
  /// syntax when appended to a chain (an overlay needs two labelled inputs), so
  /// the renderer no longer uses it; see [logoGraph]. Kept only so existing
  /// callers and tests still compile.
  @visibleForTesting
  static String logoFilterChain(
    OverlayStyle overlay,
    int inputIndex,
    int outW,
    int outH,
  ) {
    if (overlay.isNone) return '';
    final geometry = overlay.geometry(outW, outH);
    final position = overlay.position(outW, outH);
    final opacity = overlay.opacity.clamp(0.0, 1.0).toStringAsFixed(3);
    return ',format=yuv420p,'
        '[$inputIndex:v]scale=${geometry.imgW}x${geometry.imgH},'
        'format=rgba,colorchannelmixer=aa=$opacity[wm],'
        'overlay=x=${position.x}:y=${position.y}:eof_action=pass';
  }

  /// A complete, valid logo composite: scales the image input, dims it to the
  /// requested opacity, and overlays it on the labelled video stream [base],
  /// writing the result to the label [out].
  ///
  /// The box and its offset come from [OverlayStyle.geometry] and
  /// [OverlayStyle.position] — the same two calls the editor's live preview
  /// paints — so the rendered placement equals the one the user aimed at.
  ///
  /// The image is a one-frame input; `overlay` repeats its last frame by
  /// default, so the logo stays on screen for the whole spin and the output
  /// ends when the footage does.
  @visibleForTesting
  static String logoGraph(
    OverlayStyle overlay,
    String base,
    int logoIndex,
    int outW,
    int outH,
    String out,
  ) {
    final geometry = overlay.geometry(outW, outH);
    final position = overlay.position(outW, outH);
    final opacity = overlay.opacity.clamp(0.0, 1.0).toStringAsFixed(3);
    // A PNG's alpha survives `format=rgba`; a JPEG arrives opaque, so alpha has
    // to be opened before colorchannelmixer can dim it.
    return '[$logoIndex:v]scale=${geometry.imgW}x${geometry.imgH},'
        'format=rgba,colorchannelmixer=aa=$opacity[wm];'
        '[$base][wm]overlay=x=${position.x}:y=${position.y},'
        'format=yuv420p[$out]';
  }

  /// Audio stages placed before any `[outa]` label: position the selection,
  /// loop it if asked, extend it to the video length, set the volume.
  ///
  /// `aloop` loops the trimmed window seamlessly; `apad` fills whatever time
  /// remains so a short song never truncates the video. The trailing `atrim`
  /// caps the padded stream at the planned output length — apad alone would
  /// stretch forever and leave the mux relying on `-shortest`.
  @visibleForTesting
  static List<String> audioChainStages(AudioTrack track, int durationMs) {
    final loop = track.loop && durationMs > 0
        ? ',aloop=loop=-1:size=${(durationMs * _audioSampleRate / 1000).ceil()}'
        : '';
    final fadeIn = track.fadeInMs > 0
        ? ',afade=t=in:st=0:d=${track.fadeInMs / 1000.0}'
        : '';
    final remaining = durationMs - track.fadeOutMs;
    final fadeOut = track.fadeOutMs > 0 && remaining > 0
        ? ',afade=t=out:st=${remaining / 1000.0}:d=${track.fadeOutMs / 1000.0}'
        : '';
    return [
      'atrim=start=${track.trimStartMs / 1000.0}:end=${track.trimEndMs / 1000.0}',
      'asetpts=PTS-STARTPTS',
      'aresample=$_audioSampleRate$loop',
      'apad',
      'atrim=end=${durationMs / 1000.0}',
      'volume=${track.volume.toStringAsFixed(3)}$fadeIn$fadeOut',
    ];
  }

  /// The second pass used when legs are stitched separately: composite the logo
  /// and lay the music under the joined spin, once, across the whole finished
  /// duration. Doing both here instead of per part means the music never
  /// restarts at a leg boundary and the audio runs one time.
  ///
  /// The frame border is already baked into every part, so this pass never
  /// redraws it. When there is no logo it copies the video stream instead of
  /// re-encoding it, which removes a full-resolution encode from the common
  /// music-only render.
  ///
  /// [whooshes] are output timestamps for synthesized impact sounds. They are
  /// mixed into the same pass for the same reason: one timeline, one encode.
  static List<String> _muxArguments(
    EditPlan plan,
    MediaInfo info,
    String stitchedPath,
    String outputPath, {
    List<int> whooshes = const [],
  }) {
    final hasMusic = plan.music != null;
    final hasWhoosh = whooshes.isNotEmpty;
    final hasAudio = hasMusic || hasWhoosh;
    final durationMs = plan.estimatedOutputDurationMs(info.frames, info.fps);
    final graph = StringBuffer();
    // The logo is composited here rather than per leg: the parts are already
    // stitched into one file, so the image lands once over the finished spin and
    // never has to survive an Annex-B splice. A logo is the only thing that
    // still needs a video re-encode; without one the video is copied.
    if (!plan.overlay.isNone) {
      // `null` is FFmpeg's pass-through filter, so the composite always has a
      // labelled `[vbase]` chain to read from.
      graph.write('[0:v]null[vbase];');
      graph.write(
        logoGraph(
          plan.overlay,
          'vbase',
          logoInputIndex(plan)!,
          plan.outputWidth,
          plan.outputHeight,
          'outv',
        ),
      );
    }
    if (hasMusic) {
      // The stitched file is an MP4 whose duration can be off after an
      // Annex-B copy splice, so the music chain pads and trims to the planned
      // output length instead of guessing from the container.
      if (graph.isNotEmpty) graph.write(';');
      graph.write(
        '[${musicInputIndex(plan)}:a]'
        '${audioChainStages(plan.music!, durationMs).join(',')}'
        '${hasWhoosh ? '[mus]' : '[outa]'}',
      );
    }
    if (hasWhoosh) {
      final spec = motionStyleSpec(plan.sequence!.style);
      final strength = plan.sequence!.intensity.clamp(0.0, 1.0);
      final seconds = (math.min(spec.whooshMs, durationMs) / 1000).clamp(
        0.05,
        2.0,
      );
      final inputBase = 1 + (plan.overlay.isNone ? 0 : 1) + (hasMusic ? 1 : 0);
      final labels = <String>[];
      if (hasMusic) labels.add('[mus]');
      if (graph.isNotEmpty) graph.write(';');
      for (var i = 0; i < whooshes.length; i++) {
        if (i > 0) graph.write(';');
        // A short band-passed noise burst with a slow release reads as air
        // being pushed, which is the sound of the whip already on screen.
        graph.write(
          '[${inputBase + i}:a]'
          'highpass=f=260,lowpass=f=2200,'
          'afade=t=in:st=0:d=0.020,'
          'afade=t=out:st=${math.max(0.0, seconds - 0.140).toStringAsFixed(3)}'
          ':d=0.140,'
          'volume=${(spec.whooshVolume * strength).toStringAsFixed(3)},'
          'adelay=${whooshes[i]}[w$i]',
        );
        labels.add('[w$i]');
      }
      graph.write(';');
      graph.write(
        '${labels.join()}amix=inputs=${labels.length}:duration=longest:'
        'normalize=0,apad,atrim=end=${durationMs / 1000.0},'
        'alimiter=limit=0.95[outa]',
      );
    }

    return [
      '-y',
      '-i',
      stitchedPath,
      if (!plan.overlay.isNone) ...['-i', plan.overlay.sourcePath],
      if (hasMusic) ...['-i', plan.music!.sourcePath],
      for (var i = 0; i < whooshes.length; i++) ...[
        '-f',
        'lavfi',
        '-t',
        ((math.min(
                  motionStyleSpec(plan.sequence!.style).whooshMs,
                  durationMs,
                )) /
                1000)
            .clamp(0.05, 2.0)
            .toStringAsFixed(3),
        '-i',
        'anoisesrc=color=pink:amplitude=1:sample_rate=$_audioSampleRate',
      ],
      if (graph.isNotEmpty) ...['-filter_complex', graph.toString()],
      '-map',
      if (plan.overlay.isNone) '0:v' else '[outv]',
      if (hasAudio) ...[
        '-map',
        // A filter-graph output must be mapped by its bracketed label; a bare
        // `outa` is read as a stream specifier and matches nothing.
        '[outa]',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-ar',
        '$_audioSampleRate',
      ] else
        '-an',
      // A logo is the only remaining reason to touch the pixels. Everything
      // else — music, whooshes, the baked-in border — rides a stream copy, so
      // the joined video is never decoded and encoded a second time.
      if (plan.overlay.isNone) ...[
        '-c:v',
        'copy',
      ] else ...[
        '-c:v',
        _muxCodec,
        ..._softwareEncoderArgs,
        '-pix_fmt',
        'yuv420p',
      ],
      if (hasAudio) '-shortest',
      '-movflags',
      '+faststart',
      outputPath,
    ];
  }

  /// Output timestamps where this plan genuinely reverses direction, or an
  /// empty list when the style has no whoosh or nothing turns.
  static List<int> _whooshTimes(EditPlan plan, int frames, double fps) {
    final sequence = plan.sequence;
    if (sequence == null || fps <= 0) return const [];
    final spec = motionStyleSpec(sequence.style);
    if (spec.whooshVolume <= 0 || sequence.intensity <= 0) return const [];
    final selection = selectionFrames(
      plan.trimStartMs,
      plan.trimEndMs,
      fps,
      frames,
    );
    if (selection.end <= selection.start) return const [];
    // The renderer walks the stretched routine, so the whooshes must too, or
    // they land where the old, shorter timeline had its turns.
    final segments = sequence.segmentsToFrames(
      selection.start,
      selection.end,
      fps,
    );
    return sequence.turnTimesMs(segments, fps);
  }

  /// Every pass forked from one decode and stitched by `concat`, used when
  /// nothing reverses. The base chain sizes once; each fork then takes its own
  /// slice of the selection and its own rate, because a ramp must replay the
  /// footage once and only once while a slowed leg needs more frames than a
  /// forward twin.
  static List<String> _forwardOnlyArguments(
    EditPlan plan,
    List<EffectPass> passes,
    List<({int start, int end})> slices,
    MediaInfo info,
    int durationMs,
    String outputPath,
    String codec,
  ) {
    final fps = info.fps;
    final graph = StringBuffer();
    if (passes.length == 1) {
      graph.write(
        '[0:v]'
        '${_legStages(plan, slices.single.start, slices.single.end, passes.single.speedFactor, fps).join(',')}',
      );
    } else {
      // Sizing is common to every leg; trimming cannot be, now that passes cover
      // different parts of the selection. The whole trimmed range becomes [base],
      // then each fork re-trims relative to it before resampling.
      final first = slices.first.start;
      final last = slices.map((s) => s.end).reduce((a, b) => a > b ? a : b);
      final size = '${plan.outputWidth}x${plan.outputHeight}';
      graph.write(
        '[0:v]trim=start_frame=$first:end_frame=$last,'
        'setpts=PTS-STARTPTS,scale=$size:force_original_aspect_ratio=increase,'
        'crop=w=${plan.outputWidth}:h=${plan.outputHeight},'
        'setsar=1,'
        'format=yuv420p[base];',
      );
      // [base] must be consumed by the split itself: a `;` before split leaves
      // its input pad unlabeled and FFmpeg aborts with "Cannot find a matching
      // stream for unlabeled input pad 0".
      graph.write(
        '[base]split=${passes.length}'
        '${List.generate(passes.length, (i) => '[p$i]').join()};',
      );
      graph.write(
        List.generate(passes.length, (i) {
          final slice = slices[i];
          final offset = slice.start - first;
          final span = slice.end - slice.start;
          // A fork covering all of [base] needs no second trim; anything narrower
          // is cut out of it in frames relative to where [base] starts.
          final trim = offset == 0 && span == last - first
              ? ''
              : 'trim=start_frame=$offset:end_frame=${offset + span},'
                    'setpts=PTS-STARTPTS,';
          return '[p$i]$trim'
              'fps=${_roundFps(fps / passes[i].speedFactor)}[f$i]';
        }).join(';'),
      );
      graph.write(
        ';${List.generate(passes.length, (i) => '[f$i]').join()}'
        'concat=n=${passes.length}:v=1:a=0',
      );
    }
    // The spin's own tail gets the frame border too, so the overlay rides at
    // the very end of the video chain — and the logo above that, last of all.
    graph.write(
      frameOverlayStages(
        plan.frame,
        plan.outputWidth,
        plan.outputHeight,
      ).map((s) => ',$s').join(),
    );
    final logo = logoInputIndex(plan);
    if (logo != null) {
      // Close the footage chain on a label, then composite the logo from its
      // own input over it. An overlay takes two labelled pads, so it cannot be
      // appended to the chain as a comma-joined fragment.
      graph.write('[vbase];');
      graph.write(
        logoGraph(
          plan.overlay,
          'vbase',
          logo,
          plan.outputWidth,
          plan.outputHeight,
          'outv',
        ),
      );
    } else {
      graph.write('[outv]');
    }

    final music = plan.music;
    final musicSlot = music == null ? null : musicInputIndex(plan);
    if (music != null) {
      graph.write(
        ';[$musicSlot:a]'
        '${audioChainStages(music, durationMs).join(',')}[outa]',
      );
    }

    return [
      '-y',
      '-i',
      plan.sourcePath,
      if (logo != null) ...['-i', plan.overlay.sourcePath],
      if (music != null) ...['-i', music.sourcePath],
      '-filter_complex',
      graph.toString(),
      '-map',
      '[outv]',
      if (music != null) ...[
        '-map',
        '[outa]',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-ar',
        '$_audioSampleRate',
      ] else
        // Only [outv] is mapped, so no audio is written anyway; `-an` just
        // says so. The old `-map -1:a` named an input file that does not exist
        // when there is no logo or song, and FFmpeg aborted on it.
        '-an',
      '-c:v',
      codec,
      ..._videoEncoderArgs(codec, plan),
      '-pix_fmt',
      'yuv420p',
      // Only the finished spin needs an index up front for streaming; a part
      // is concatenated and deleted, so indexing it would be wasted work.
      if (outputPath.endsWith('.mp4')) ...['-movflags', '+faststart'],
      outputPath,
    ];
  }

  /// One reversal window: the leg's own chain, then [from]..[from]+[size] of its
  /// output frames reversed into a new monotonically increasing timeline.
  /// `reverse` only ever holds that many frames, so its buffer stops depending
  /// on the clip length. Styling belongs to the final mux pass, not each window.
  static String _windowGraph(
    EditPlan plan,
    List<String> stages,
    int from,
    int size,
  ) =>
      '[0:v]${stages.join(',')},'
      'trim=start_frame=$from:end_frame=${from + size},'
      'setpts=PTS-STARTPTS,reverse${_frameTail(plan)}[outv]';

  /// Legs are raw Annex-B elementary streams, so the concat demuxer splices
  /// them byte-for-byte: no re-encode, no extra frame buffers, sub-second.
  /// The playlist the concat demuxer reads, with each part's exact duration.
  ///
  /// A part's container only reports a duration as accurately as its last
  /// packet allows. MPEG-PS and a mixed-rate tail both round that down, which
  /// pulls every later part earlier and makes the finished spin shorter than
  /// the plan. Pinning the duration here makes the next file start exactly
  /// where the model says it does.
  @visibleForTesting
  static String concatListFor(List<RenderPart> parts) => parts
      .map(
        (part) =>
            "file '${part.partName}'\n"
            'duration ${(part.durationMs / 1000).toStringAsFixed(6)}',
      )
      .join('\n');

  @visibleForTesting
  static List<String> concatArgumentsFor(String listFile, String outputPath) =>
      _concatArguments(listFile, outputPath);

  /// The music/frame pass over a stitched spin, exposed for the same reason as
  /// [concatArgumentsFor]. Whooshes are derived here so the test path matches
  /// what a real encode builds.
  @visibleForTesting
  static List<String> muxArgumentsFor(
    EditPlan plan,
    MediaInfo info,
    String stitchedPath,
    String outputPath,
  ) => _muxArguments(
    plan,
    info,
    stitchedPath,
    outputPath,
    whooshes: _whooshTimes(plan, info.frames, info.fps),
  );

  /// Whoosh placement, exposed so the timing can be checked without a device.
  @visibleForTesting
  static List<int> whooshTimesFor(EditPlan plan, int frames, double fps) =>
      _whooshTimes(plan, frames, fps);

  static List<String> _concatArguments(String listFile, String outputPath) => [
    '-y',
    '-f',
    'concat',
    '-safe',
    '0',
    '-i',
    listFile,
    '-c',
    'copy',
    '-movflags',
    '+faststart',
    outputPath,
  ];

  static List<String> _encodeArguments(
    EditPlan plan,
    String graph,
    String output,
    String codec,
  ) => [
    '-y',
    '-i',
    plan.sourcePath,
    // Only a finished one-process MP4 carries a logo here. Stitched parts
    // composite it once in the mux pass and must not read it per window.
    if (!plan.overlay.isNone && output.endsWith('.mp4')) ...[
      '-i',
      plan.overlay.sourcePath,
    ],
    '-filter_complex',
    graph,
    '-map',
    '[outv]',
    '-an',
    '-c:v',
    codec,
    ..._videoEncoderArgs(codec, plan),
    '-pix_fmt',
    'yuv420p',
    // Only the finished spin needs an index up front for streaming; a part
    // is concatenated and deleted, so indexing it would be wasted work.
    if (output.endsWith('.mp4')) ...['-movflags', '+faststart'],
    output,
  ];

  /// Memory-lean settings for the CPU encoder.
  ///
  /// x264 holds `rc-lookahead` frames in RAM for rate control and keeps one
  /// frame pool per encode thread. At 1080p the defaults (40 lookahead frames,
  /// one thread per core) can buffer well over 100 MB *on top of* the encode
  /// itself — on this booth's 3.7 GB phone that is the spike that makes lmkd
  /// reclaim a background music app around a fifth of the way into a spin.
  /// Twelve lookahead frames keep CRF 23 visually flat and two threads bound
  /// the pools; the encode stays fast because decode, not x264, is the
  /// bottleneck on a phone this size.
  static const List<String> _softwareEncoderArgs = [
    '-preset', 'superfast',
    '-crf', '23',
    '-threads', '2',
    '-x264-params', 'rc-lookahead=12:sync-lookahead=0',
  ];

  /// Encoder options for [codec]. MediaCodec takes an average bitrate instead
  /// of a CRF, so the CPU-only settings must never leak into its branch.
  static List<String> _videoEncoderArgs(String codec, EditPlan plan) =>
      codec == _softwareCodec
      ? _softwareEncoderArgs
      : ['-b:v', '${_hardwareBitrate(plan)}k'];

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

  static String _directoryOf(String path) {
    final index = path.lastIndexOf(Platform.pathSeparator);
    // Windows tests build paths with forward slashes; a real render always
    // comes from ClipStorage with the platform separator, so fall back to
    // whichever one the path actually uses.
    final cut = index < 0 ? path.lastIndexOf('/') : index;
    if (cut <= 0) {
      throw RenderException('Render output path has no directory: $path');
    }
    return path.substring(0, cut);
  }

  /// [path] with its directory separator normalised to [dir]'s own.
  static String _join(String dir, String name) =>
      '$dir${dir.contains(Platform.pathSeparator) ? Platform.pathSeparator : '/'}$name';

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

  static Future<File> _verify(Session session, String output) async {
    final code = await session.getReturnCode();
    if (!ReturnCode.isSuccess(code)) {
      // getAllLogsAsString carries the filter-parse errors; getFailStackTrace
      // carries what follows them (unsupported codec, allocation failure).
      // Neither reaches logcat, so this is the only way a user can report what
      // actually broke.
      final details = [
        _failureLines(await session.getAllLogsAsString() ?? ''),
        _failureLines(await session.getFailStackTrace() ?? ''),
      ].where((part) => part.isNotEmpty).join('\n');
      throw RenderException(
        'FFmpeg failed (${code?.getValue()}).\n$details'.trim(),
      );
    }

    final file = File(output);
    if (!await file.exists() || await file.length() == 0) {
      throw RenderException(
        'FFmpeg reported success but wrote no output file.',
        retryable: true,
      );
    }
    // A killed encoder can still leave a multi-megabyte `ftyp free mdat` shell
    // and exit 0. Size alone would call that a finished spin; the player finds
    // nothing to index. `+faststart` writes moov first, so scan only the head.
    // Raw elementary streams have no index box, so they skip this check.
    if (output.endsWith('.mp4') && !await _hasMoovBox(file)) {
      await file.delete();
      throw RenderException(
        'The render was interrupted and left an unplayable file.',
        retryable: true,
      );
    }
    return file;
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
        .where(
          (line) =>
              line.trim().isNotEmpty &&
              !line.contains('frame=') &&
              !line.startsWith('  configuration:') &&
              !line.startsWith('  lib'),
        )
        .toList(growable: false);
    return lines.length <= 6
        ? lines.join('\n')
        : lines.sublist(lines.length - 6).join('\n');
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Cleaning up after a failure must not replace the failure.
    }
  }
}
