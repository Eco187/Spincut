import 'effects.dart';
import 'frame_math.dart';
import 'motion_sequence.dart';
import 'style.dart';

/// Describes a video edit without tying the edit to a particular renderer.
///
/// Time values are milliseconds. [trimEndMs] is exclusive: the selected
/// source interval is [trimStartMs, trimEndMs).
class EditPlan {
  const EditPlan({
    required this.sourcePath,
    required this.trimStartMs,
    required this.trimEndMs,
    this.effects = EffectSelection.none,
    this.outputWidth = 1080,
    this.outputHeight = 1920,
    this.music,
    this.frame = FrameStyle.none,
    this.overlay = OverlayStyle.none,
    this.sequence,
  });

  final String sourcePath;
  final int trimStartMs;
  final int trimEndMs;

  /// The chosen effect sequence.
  final EffectSelection effects;

  final int outputWidth;
  final int outputHeight;

  /// Background music, or null for none. The camera clip's own audio is never
  /// mixed in — once music is on, it *is* the soundtrack.
  final AudioTrack? music;

  /// Border drawn around the finished spin.
  final FrameStyle frame;

  /// Still image composited on top of the footage — tonight's logo or mark.
  final OverlayStyle overlay;

  /// An authored forward/reverse routine, when one was built for this spin.
  ///
  /// When set it *replaces* [effects]: the phases name source frames directly,
  /// so there is nothing left for the pass catalogue to decide. Null means the
  /// quick-pick effect applies as before.
  final MotionSequence? sequence;

  /// The passes to render, in order.
  List<EffectPass> get passes => effects.passes;

  /// The average rate across passes; per-pass factors drive the renderer.
  double get speed => effects.speedFactor;

  int get selectedDurationMs => trimEndMs - trimStartMs;

  /// Approximate output duration, using the same whole-frame rule the renderer
  /// applies to each leg.
  ///
  /// This used to be `sum(selection / speed)`, which assumed a pass replayed the
  /// whole selection and ignored frame-rate rounding — so it over-counted ramps
  /// and disagreed with the finished file for any sub-second trim. Progress and
  /// the music cap are both derived from this number, so they inherited the error.
  ///
  /// Takes the probed [frames] and [fps] rather than reading plan fields: only
  /// the probe is authoritative, and an unprobed plan must not report a duration
  /// of zero just because nobody has looked at the file yet. Without them, fall
  /// back to the continuous figure.
  int estimatedOutputDurationMs(int frames, double fps) {
    final sequence = this.sequence;
    if (sequence != null) {
      // An unprobed plan still has a real answer here: phase durations are
      // authored, not derived, so they survive the trip to the renderer.
      if (fps <= 0 || frames <= 0) return sequence.totalDurationMs;
      final selection = selectionFrames(trimStartMs, trimEndMs, fps, frames);
      final segments = sequenceSegments(
        sequence,
        selection.start,
        selection.end,
        fps,
      );
      if (segments.isEmpty) return 0;
      return sequence.outputDurationMs(segments, fps);
    }
    if (fps <= 0 || frames <= 0) return _unquantisedMs;
    final selection = selectionFrames(trimStartMs, trimEndMs, fps, frames);
    var totalMs = 0.0;
    for (var i = 0; i < passes.length; i++) {
      // A reversed leg loses its first frame: that is the frame the leg before
      // it ended on, and playing it twice is the hitch at the turnaround.
      final skipApex = passes[i].reverse && i > 0;
      final slice = passFrames(passes[i], selection.start, selection.end, fps);
      final leg = resampledFrameCount(
        slice.end - slice.start,
        fps,
        passes[i].speedFactor,
      );
      var count = leg.frames;
      if (skipApex && count > 1) count -= 1;
      // Milliseconds from the leg's own rate — the same division the renderer
      // makes when it sizes each part.
      totalMs += count / leg.outFps * 1000;
    }
    if (totalMs == 0) return _unquantisedMs;
    return totalMs.round();
  }

  int get _unquantisedMs {
    var totalMs = 0.0;
    for (final pass in passes) {
      if (pass.speedFactor <= 0) return 0;
      totalMs +=
          (selectedDurationMs * (pass.sliceEnd - pass.sliceStart)) /
          pass.speedFactor;
    }
    return totalMs.round();
  }

  Map<String, dynamic> toJson() => {
    'sourcePath': sourcePath,
    'trimStartMs': trimStartMs,
    'trimEndMs': trimEndMs,
    'effects': effects.toJson(),
    'outputWidth': outputWidth,
    'outputHeight': outputHeight,
    if (music != null) 'music': music!.toJson(),
    'frame': frame.toJson(),
    'overlay': overlay.toJson(),
    if (sequence != null) 'sequence': sequence!.toJson(),
  };

  factory EditPlan.fromJson(Map<String, dynamic> json) {
    final music = json['music'];
    final end = (json['trimEndMs'] as num?)?.toInt() ?? 0;
    final start = ((json['trimStartMs'] as num?)?.toInt() ?? 0)
        .clamp(0, end)
        .toInt();
    return EditPlan(
      sourcePath: json['sourcePath'] as String? ?? '',
      trimStartMs: start,
      trimEndMs: end,
      effects: EffectSelection.fromJson(
        json['effects'] is Map
            ? Map<String, dynamic>.from(json['effects'] as Map)
            : null,
      ),
      outputWidth: (json['outputWidth'] as num?)?.toInt() ?? 1080,
      outputHeight: (json['outputHeight'] as num?)?.toInt() ?? 1920,
      music: music is Map
          ? AudioTrack.fromJson(Map<String, dynamic>.from(music))
          : null,
      frame: FrameStyle.fromJson(
        json['frame'] is Map
            ? Map<String, dynamic>.from(json['frame'] as Map)
            : null,
      ),
      overlay: OverlayStyle.fromJson(
        json['overlay'] is Map
            ? Map<String, dynamic>.from(json['overlay'] as Map)
            : null,
      ),
      sequence: MotionSequence.fromJson(json['sequence']),
    );
  }

  /// Sentinel for [copyWith]: pass it as `EditPlan.clearOptional` to drop the
  /// track. Omitting the argument, or passing null, keeps it.
  static const Object clearOptional = _Clear();

  EditPlan copyWith({
    String? sourcePath,
    int? trimStartMs,
    int? trimEndMs,
    EffectSelection? effects,
    int? outputWidth,
    int? outputHeight,
    Object? music,
    FrameStyle? frame,
    OverlayStyle? overlay,
    Object? sequence,
  }) {
    // "Not supplied" and "supplied as null" both keep the current track; only
    // the sentinel drops it. Matched by type rather than object identity so a
    // call site holding the value through its own variable still matches.
    //
    // The two cases stay separate branches: folding them into one `||` lets
    // the compiler treat the constant sentinel argument as matching the null
    // test, so clearing a track would silently keep it instead.
    final AudioTrack? nextMusic;
    if (music == null) {
      nextMusic = this.music;
    } else if (music is _Clear) {
      nextMusic = null;
    } else {
      nextMusic = music as AudioTrack;
    }
    final MotionSequence? nextSequence;
    if (sequence == null) {
      nextSequence = this.sequence;
    } else if (sequence is _Clear) {
      nextSequence = null;
    } else {
      nextSequence = sequence as MotionSequence;
    }
    return EditPlan(
      sourcePath: sourcePath ?? this.sourcePath,
      trimStartMs: trimStartMs ?? this.trimStartMs,
      trimEndMs: trimEndMs ?? this.trimEndMs,
      effects: effects ?? this.effects,
      outputWidth: outputWidth ?? this.outputWidth,
      outputHeight: outputHeight ?? this.outputHeight,
      music: nextMusic,
      frame: frame ?? this.frame,
      overlay: overlay ?? this.overlay,
      sequence: nextSequence,
    );
  }
}

/// Marker type behind [EditPlan.clearOptional].
class _Clear {
  const _Clear();
}
