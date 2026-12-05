/// Dynamic Motion Sequences: an explicit list of forward/reverse phases, each
/// with its own duration, rendered as one continuous spin.
///
/// Unlike [EffectPass], which describes a *fraction* of the trim selection, a
/// phase describes *time*. That is what makes a sequence feel authored rather
/// than derived: `F 2.5s → R 1.5s → F 3s` is a seven-second output, not a
/// re-slicing of whatever the clip happens to be.
library;

import 'dart:math' as math;

import 'frame_math.dart';

/// The transition personality applied at every direction change.
enum MotionStyle { smoothFlow, dynamicPulse, partyImpact, zoomRush }

/// How one style reads, and the numbers that produce it.
///
/// The motion itself is always the same sequence; what changes here is the
/// violence of the join. [transitionFrames] is quoted at 30 fps and rescaled to
/// the clip's real rate, so a 24 fps clip does not get a longer-feeling cut.
class MotionStyleSpec {
  const MotionStyleSpec({
    required this.label,
    required this.tagline,
    required this.blurPx,
    required this.punch,
    required this.shakePx,
    required this.transitionFrames,
    this.whipRatio = 0,
    this.flashMs = 0,
    this.rgbSplit = 0,
    this.snap = 1.0,
    this.overshoot = 0,
    this.freezeFrames = 0,
    this.rampFrames = 0,
    this.rampSpeed = 1.5,
    this.whooshVolume = 0,
    this.whooshMs = 320,
  });

  final String label;
  final String tagline;

  /// Horizontal blur radius at full intensity. `avgblur` is cheap and
  /// anisotropic, which is what reads as motion blur rather than defocus.
  final int blurPx;

  /// Peak zoom at the midpoint of the transition, as a fraction (0.05 = 5%).
  final double punch;

  /// Peak camera shake in pixels at full intensity. Zero means none.
  final double shakePx;

  /// Length of the join, at 30 fps.
  final int transitionFrames;

  /// Horizontal camera whip as a fraction of the output width. Unlike [shakePx]
  /// this pushes one way for the whole join, so the cut reads as a pan instead
  /// of a vibration.
  final double whipRatio;

  /// White impact flash length in milliseconds at full intensity. Zero means no
  /// flash; a value shorter than one frame is dropped by the renderer.
  final int flashMs;

  /// Pixels of red/blue separation during the punch. Zero disables the split.
  final int rgbSplit;

  /// Attack shape of the punch. 1.0 is the symmetric sine; lower values peak
  /// earlier and release more slowly, which reads as a hit rather than a swell.
  final double snap;

  /// Peak zoom past the base framing after the punch, as a fraction. This is
  /// the settle: the shot overshoots, dips under the target, then locks in.
  final double overshoot;

  /// Frames the turnaround holds before releasing. The hold replaces the first
  /// frames of the join rather than extending it, so authored timing is kept.
  final int freezeFrames;

  /// Source frames at the end of a leg that play faster when that leg is about
  /// to turn. This is the speed ramp into the reversal.
  final int rampFrames;

  /// Playback multiplier for those tail frames. 1.0 disables the ramp.
  final double rampSpeed;

  /// Peak gain of the impact whoosh laid under each real turnaround. Zero
  /// disables the sound entirely.
  final double whooshVolume;

  /// Length of that whoosh in milliseconds.
  final int whooshMs;
}

/// The three shipped personalities. Smooth is the default because a booth
/// renders without a preview tap, and a subtle cut is the safer first
/// impression than a punch.
const Map<MotionStyle, MotionStyleSpec> kMotionStyles = {
  MotionStyle.smoothFlow: MotionStyleSpec(
    label: 'Smooth Flow',
    tagline: 'Elegant, controlled direction changes.',
    blurPx: 10,
    punch: 0.05,
    shakePx: 0,
    transitionFrames: 5,
    whipRatio: 0.03,
    snap: 1.0,
  ),
  MotionStyle.dynamicPulse: MotionStyleSpec(
    label: 'Dynamic Pulse',
    tagline: 'More movement and rhythm.',
    blurPx: 18,
    punch: 0.09,
    shakePx: 2,
    transitionFrames: 6,
    whipRatio: 0.06,
    flashMs: 40,
    rgbSplit: 2,
    snap: 0.8,
    overshoot: 0.02,
    freezeFrames: 1,
    rampFrames: 2,
    rampSpeed: 1.5,
    whooshVolume: 0.10,
    whooshMs: 300,
  ),
  MotionStyle.partyImpact: MotionStyleSpec(
    label: 'Party Impact',
    tagline: 'High-energy, expressive editing.',
    blurPx: 28,
    punch: 0.14,
    shakePx: 4,
    transitionFrames: 7,
    whipRatio: 0.12,
    flashMs: 70,
    rgbSplit: 3,
    snap: 0.6,
    overshoot: 0.04,
    freezeFrames: 2,
    rampFrames: 3,
    rampSpeed: 1.8,
    whooshVolume: 0.22,
    whooshMs: 420,
  ),
  // The punch turned up until it is unmistakable: a third closer at the
  // midpoint of every turnaround, with a fast attack and a long settle so the
  // zoom reads as a hit rather than a slow drift.
  MotionStyle.zoomRush: MotionStyleSpec(
    label: 'Zoom Rush',
    tagline: 'A hard zoom on every direction change.',
    blurPx: 20,
    punch: 0.32,
    shakePx: 1,
    transitionFrames: 8,
    whipRatio: 0.05,
    flashMs: 30,
    rgbSplit: 2,
    snap: 0.55,
    overshoot: 0.07,
    freezeFrames: 1,
    rampFrames: 2,
    rampSpeed: 1.6,
    whooshVolume: 0.16,
    whooshMs: 340,
  ),
};

MotionStyleSpec motionStyleSpec(MotionStyle style) =>
    kMotionStyles[style] ?? kMotionStyles[MotionStyle.smoothFlow]!;

/// One direction leg of a sequence.
///
/// Durations are output time. Speed is deliberately absent: a phase is "two and
/// a half seconds of forward", not "the clip at 1.2x", so the sequence never
/// silently re-times the footage to fit.
class MotionPhase {
  const MotionPhase({
    required this.reverse,
    required this.durationMs,
    this.hold = false,
  });

  final bool reverse;
  final int durationMs;

  /// A freeze: the routine holds the frame already on screen for [durationMs]
  /// instead of moving. It does not consume footage, so a hold is a beat in the
  /// routine rather than a phase that sweeps the clip.
  final bool hold;

  static const int minDurationMs = 300;
  static const int maxDurationMs = 6000;

  MotionPhase copyWith({bool? reverse, int? durationMs, bool? hold}) =>
      MotionPhase(
        reverse: reverse ?? this.reverse,
        durationMs: durationMs ?? this.durationMs,
        hold: hold ?? this.hold,
      );

  Map<String, dynamic> toJson() => {
    'reverse': reverse,
    'durationMs': durationMs,
    if (hold) 'hold': true,
  };

  factory MotionPhase.fromJson(Map<String, dynamic> json) {
    final raw = (json['durationMs'] as num?)?.toInt() ?? 2000;
    return MotionPhase(
      reverse: json['reverse'] as bool? ?? false,
      durationMs: raw.clamp(minDurationMs, maxDurationMs).toInt(),
      hold: json['hold'] as bool? ?? false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MotionPhase &&
      other.reverse == reverse &&
      other.durationMs == durationMs &&
      other.hold == hold;

  @override
  int get hashCode => Object.hash(reverse, durationMs, hold);

  @override
  String toString() =>
      hold ? 'H${durationMs}ms' : '${reverse ? 'R' : 'F'}${durationMs}ms';
}

/// The whole authored motion: phases, personality and how hard the join hits.
class MotionSequence {
  const MotionSequence({
    required this.phases,
    this.style = MotionStyle.smoothFlow,
    this.intensity = 1.0,
  });

  /// Shipped ceiling for v1. Five is enough to express a real routine without
  /// turning the builder into a timeline editor.
  static const int maxPhases = 5;

  final List<MotionPhase> phases;
  final MotionStyle style;

  /// Multiplier on blur, punch and shake. 0 disables the transition entirely.
  final double intensity;

  int get totalDurationMs =>
      phases.fold<int>(0, (sum, phase) => sum + phase.durationMs);

  /// Source frames the whole routine sweeps through, when it is played from
  /// start to finish with unlimited footage.
  ///
  /// This is a *span*, not a sum: a reverse leg retraces the frames the leg
  /// before it already used, so `F2.5 R1.5 F3` needs 4.0s of footage, not 7.0.
  /// The builder uses it to warn before a routine silently truncates.
  int requiredSourceFrames(double fps) {
    if (fps <= 0 || phases.isEmpty) return 0;
    var cursor = 0;
    var lowest = 0;
    var highest = 0;
    for (final phase in phases) {
      if (phase.hold) continue;
      final frames = math.max(1, (phase.durationMs / 1000.0 * fps).round());
      cursor += phase.reverse ? -frames : frames;
      if (cursor < lowest) lowest = cursor;
      if (cursor > highest) highest = cursor;
    }
    return highest - lowest;
  }

  /// The same span in milliseconds, for the builder's footage warning.
  int requiredSourceMs(double fps) {
    final frames = requiredSourceFrames(fps);
    if (frames <= 0) return totalDurationMs;
    return (frames / fps * 1000).round();
  }

  /// Scales every phase down so the routine fits inside [availableMs] of
  /// selected footage. Phases keep their proportions and stay within the
  /// allowed duration range. Returns this sequence unchanged when it already
  /// fits or the inputs are unusable.
  MotionSequence fittedTo(int availableMs, double fps) {
    if (availableMs <= 0 || fps <= 0) return this;
    final required = requiredSourceMs(fps);
    if (required <= 0 || required <= availableMs) return this;
    final scale = availableMs / required;
    final fitted = phases
        .map(
          (phase) => phase.copyWith(
            durationMs: (phase.durationMs * scale).round().clamp(
              MotionPhase.minDurationMs,
              MotionPhase.maxDurationMs,
            ),
          ),
        )
        .toList(growable: false);
    return copyWith(phases: fitted);
  }

  /// The output length of already-resolved [segments], including holds and the
  /// faster tail a leg gets when it is about to turn.
  ///
  /// This is the single source of truth shared by the plan's duration estimate
  /// and the renderer's part durations; if they disagree, the progress bar and
  /// the music cap drift away from the finished file.
  int outputDurationMs(List<MotionSegment> segments, double fps) {
    if (fps <= 0) return 0;
    final spec = motionStyleSpec(style);
    var totalMs = 0.0;
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      if (segment.hold) {
        totalMs += segment.holdDurationMs;
        continue;
      }
      final next = i + 1 < segments.length ? segments[i + 1] : null;
      final turns =
          next != null && !next.hold && next.reverse != segment.reverse;
      final tail = turns && spec.rampSpeed > 1
          ? math.min(spec.rampFrames, math.max(0, segment.frames - 1))
          : 0;
      final body = segment.frames - tail;
      totalMs += body / fps * 1000;
      if (tail > 0) {
        final leg = resampledFrameCount(tail, fps, spec.rampSpeed);
        totalMs += leg.frames / leg.outFps * 1000;
      }
    }
    return totalMs.round();
  }

  /// Resolved legs over a frame selection that always cover it end to end,
  /// and never more.
  ///
  /// A routine is authored in seconds, so a short one adopted for a longer
  /// clip used to simply stop — and the final spin came out shorter than the
  /// footage the host selected. Now the phase pattern repeats until the
  /// selection is filled, and the last leg is trimmed to the exact length, so
  /// a twelve-second clip comes out twelve seconds long: moving the whole
  /// time instead of freezing after the first six.
  ///
  /// If the footage itself runs out before the time is covered (a routine that
  /// sweeps further than the selection contains), the remainder is a hold: the
  /// length is still the host's call, and the routine never stretches its
  /// phases to pretend it had more footage.
  List<MotionSegment> segmentsToFrames(
    int selectionStartFrame,
    int selectionEndFrame,
    double fps,
  ) {
    if (fps <= 0 ||
        selectionEndFrame <= selectionStartFrame ||
        phases.isEmpty) {
      return const [];
    }
    final selectionMs = (selectionEndFrame - selectionStartFrame) / fps * 1000;
    final routineMs = totalDurationMs;
    if (routineMs <= 0) return const [];

    // Enough repeats to cover the selection. Capped so a mis-set trim (or a
    // tiny routine on a very long clip) cannot spawn thousands of render
    // parts; past the cap the tail becomes a hold like before.
    final repeats = (selectionMs / routineMs).ceil().clamp(1, 40);
    final repeated = <MotionPhase>[for (var i = 0; i < repeats; i++) ...phases];
    final segments = sequenceSegments(
      copyWith(phases: repeated),
      selectionStartFrame,
      selectionEndFrame,
      fps,
    );
    if (segments.isEmpty) return segments;

    final clipped = _clipToDuration(segments, selectionMs, fps);
    var endMs = 0.0;
    for (final segment in clipped) {
      endMs += segment.durationMs(fps);
    }
    final remainingMs = selectionMs - endMs;
    if (remainingMs <= 0) return clipped;

    final last = clipped.last;
    final heldFrame = last.hold
        ? last.startFrame
        : last.reverse
        ? last.startFrame
        : last.endFrame - 1;
    return [
      ...clipped,
      MotionSegment(
        reverse: last.reverse,
        startFrame: heldFrame,
        endFrame: heldFrame + 1,
        hold: true,
        holdDurationMs: remainingMs.round(),
      ),
    ];
  }

  /// Cuts [segments] so their output totals at most [limitMs].
  ///
  /// A moving leg keeps the frames it plays *first*: the head of a forward leg
  /// and the high frames of a reverse leg, because a reversal counts down.
  static List<MotionSegment> _clipToDuration(
    List<MotionSegment> segments,
    double limitMs,
    double fps,
  ) {
    var elapsed = 0.0;
    final out = <MotionSegment>[];
    for (final segment in segments) {
      final duration = segment.durationMs(fps);
      if (elapsed + duration <= limitMs + 0.5) {
        out.add(segment);
        elapsed += duration;
        continue;
      }
      final leftMs = limitMs - elapsed;
      // Less than one frame cannot become a leg, and a hold of zero is a no-op.
      if (leftMs < 1000 / fps) break;
      if (segment.hold) {
        out.add(
          MotionSegment(
            reverse: segment.reverse,
            startFrame: segment.startFrame,
            endFrame: segment.endFrame,
            hold: true,
            holdDurationMs: leftMs.round(),
          ),
        );
      } else {
        final frames = (leftMs / 1000 * fps)
            .round()
            .clamp(1, segment.frames)
            .toInt();
        out.add(
          segment.reverse
              ? MotionSegment(
                  reverse: true,
                  startFrame: segment.endFrame - frames,
                  endFrame: segment.endFrame,
                )
              : MotionSegment(
                  reverse: false,
                  startFrame: segment.startFrame,
                  endFrame: segment.startFrame + frames,
                ),
        );
      }
      break;
    }
    return out;
  }

  /// Output timestamps where the routine genuinely reverses direction.
  ///
  /// This walks the same body/tail split the renderer uses, so an impact whoosh
  /// lands on the splice rather than a few frames late. A hold keeps the
  /// direction it froze, matching the renderer's join detection.
  List<int> turnTimesMs(List<MotionSegment> segments, double fps) {
    if (fps <= 0 || intensity <= 0) return const [];
    final spec = motionStyleSpec(style);
    final times = <int>[];
    var elapsedMs = 0.0;
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      if (i > 0 &&
          !segment.hold &&
          segments[i - 1].reverse != segment.reverse) {
        times.add(elapsedMs.round());
      }
      if (segment.hold) {
        elapsedMs += segment.holdDurationMs;
        continue;
      }
      final next = i + 1 < segments.length ? segments[i + 1] : null;
      final turns =
          next != null && !next.hold && next.reverse != segment.reverse;
      final tail = turns && spec.rampSpeed > 1
          ? math.min(spec.rampFrames, math.max(0, segment.frames - 1))
          : 0;
      elapsedMs += (segment.frames - tail) / fps * 1000;
      if (tail > 0) {
        final leg = resampledFrameCount(tail, fps, spec.rampSpeed);
        elapsedMs += leg.frames / leg.outFps * 1000;
      }
    }
    return times;
  }

  /// `F R F` — direction only, because the durations are on the chips.
  String get pattern =>
      phases.map((p) => p.hold ? 'H' : (p.reverse ? 'R' : 'F')).join(' ');

  String get styleLabel => motionStyleSpec(style).label;

  /// `Smooth Flow · F2.5 R1.5 F3.0`, for summaries that must fit one line.
  String get summary => '$styleLabel · ${phases.map(_phaseLabel).join(' ')}';

  static String _phaseLabel(MotionPhase phase) {
    final seconds = phase.durationMs / 1000.0;
    final text = seconds == seconds.roundToDouble()
        ? seconds.toStringAsFixed(0)
        : seconds.toStringAsFixed(1);
    if (phase.hold) return 'H$text';
    return '${phase.reverse ? 'R' : 'F'}$text';
  }

  /// Why this sequence cannot render, or null when it can.
  ///
  /// The both-directions rule is the whole point of the feature: a sequence
  /// that only runs forward is just a trim, and a sequence that only runs
  /// backward is a gimmick. Rejecting both here keeps the renderer honest.
  String? get validationError {
    if (phases.isEmpty) return 'Add at least one phase.';
    if (phases.length > maxPhases) {
      return 'A sequence can hold at most $maxPhases phases.';
    }
    final moving = phases.where((phase) => !phase.hold);
    if (!moving.any((phase) => !phase.reverse) ||
        !moving.any((phase) => phase.reverse)) {
      return 'Use at least one forward and one reverse phase.';
    }
    for (final phase in phases) {
      if (phase.durationMs < MotionPhase.minDurationMs ||
          phase.durationMs > MotionPhase.maxDurationMs) {
        return 'Each phase must last between 0.3 and 6 seconds.';
      }
    }
    if (!intensity.isFinite || intensity < 0 || intensity > 1) {
      return 'Intensity must be between 0 and 100%.';
    }
    return null;
  }

  bool get isValid => validationError == null;

  MotionSequence copyWith({
    List<MotionPhase>? phases,
    MotionStyle? style,
    double? intensity,
  }) => MotionSequence(
    phases: phases ?? this.phases,
    style: style ?? this.style,
    intensity: intensity ?? this.intensity,
  );

  Map<String, dynamic> toJson() => {
    'phases': phases.map((phase) => phase.toJson()).toList(growable: false),
    'style': style.name,
    'intensity': intensity,
  };

  /// Parses a stored sequence, or null when the value is absent/unusable.
  ///
  /// A corrupt sequence degrades to "no sequence" so the editor falls back to
  /// the effect catalogue rather than refusing to open a saved clip.
  static MotionSequence? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    final rawPhases = json['phases'];
    if (rawPhases is! List || rawPhases.isEmpty) return null;
    final phases = rawPhases
        .whereType<Map>()
        .map((phase) => MotionPhase.fromJson(Map<String, dynamic>.from(phase)))
        .toList(growable: false);
    if (phases.isEmpty) return null;
    final styleName = json['style'] as String? ?? '';
    final style = MotionStyle.values.firstWhere(
      (value) => value.name == styleName,
      orElse: () => MotionStyle.smoothFlow,
    );
    final intensity = ((json['intensity'] as num?)?.toDouble() ?? 1.0)
        .clamp(0.0, 1.0)
        .toDouble();
    return MotionSequence(
      phases: phases.take(maxPhases).toList(growable: false),
      style: style,
      intensity: intensity,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MotionSequence &&
      other.style == style &&
      other.intensity == intensity &&
      other.phases.length == phases.length &&
      List.generate(
        phases.length,
        (i) => other.phases[i] == phases[i],
      ).every((same) => same);

  @override
  int get hashCode => Object.hash(style, intensity, Object.hashAll(phases));

  @override
  String toString() => summary;
}

/// Starting points offered in the builder. Each is a real routine rather than a
/// single forward/reverse pair, so the styles are audible in the preview.
const MotionSequence kSmoothSequence = MotionSequence(
  phases: [
    MotionPhase(reverse: false, durationMs: 2500),
    MotionPhase(reverse: true, durationMs: 1500),
    MotionPhase(reverse: false, durationMs: 3000),
  ],
  style: MotionStyle.smoothFlow,
);

const MotionSequence kPulseSequence = MotionSequence(
  phases: [
    MotionPhase(reverse: false, durationMs: 2000),
    MotionPhase(reverse: true, durationMs: 1200),
    MotionPhase(reverse: false, durationMs: 2000),
    MotionPhase(reverse: true, durationMs: 800),
  ],
  style: MotionStyle.dynamicPulse,
);

const MotionSequence kPartySequence = MotionSequence(
  phases: [
    MotionPhase(reverse: false, durationMs: 1500),
    MotionPhase(reverse: true, durationMs: 1000),
    MotionPhase(reverse: false, durationMs: 1500),
    MotionPhase(reverse: true, durationMs: 1000),
    MotionPhase(reverse: false, durationMs: 1500),
  ],
  style: MotionStyle.partyImpact,
);

const List<MotionSequence> kSequencePresets = [
  kSmoothSequence,
  kPulseSequence,
  kPartySequence,
];

/// A named routine saved by the booth, so a night can build its signature drop
/// once and hand it to every guest.
class MotionPreset {
  const MotionPreset({
    required this.id,
    required this.name,
    required this.sequence,
  });

  final String id;
  final String name;
  final MotionSequence sequence;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'sequence': sequence.toJson(),
  };

  /// Parses a stored preset, or null when the entry is unusable. A corrupt
  /// preset is dropped rather than failing the whole event load.
  static MotionPreset? fromJson(Object? value) {
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    final id = json['id'] as String? ?? '';
    final sequence = MotionSequence.fromJson(json['sequence']);
    if (id.isEmpty || sequence == null) return null;
    final name = json['name'] as String? ?? 'PRESET';
    return MotionPreset(id: id, name: name, sequence: sequence);
  }

  @override
  bool operator ==(Object other) =>
      other is MotionPreset &&
      other.id == id &&
      other.name == name &&
      other.sequence == sequence;

  @override
  int get hashCode => Object.hash(id, name, sequence);
}

/// One resolved leg: a contiguous run of source frames played one way, or a
/// freeze of the frame already on screen.
class MotionSegment {
  const MotionSegment({
    required this.reverse,
    required this.startFrame,
    required this.endFrame,
    this.hold = false,
    this.holdDurationMs = 0,
  });

  /// Source frames [startFrame, endFrame), always played forwards in the file.
  /// For a reverse leg the *playback* order is endFrame-1 down to startFrame.
  /// A hold names exactly one frame but repeats it for [holdDurationMs].
  final bool reverse;
  final int startFrame;
  final int endFrame;
  final bool hold;
  final int holdDurationMs;

  int get frames => endFrame - startFrame;

  /// Frames this leg contributes to the output. A hold is authored in time, so
  /// its frame count depends on the rate it is rendered at.
  int outputFrames(double fps) {
    if (!hold) return frames;
    if (fps <= 0) return 0;
    return math.max(1, (holdDurationMs / 1000.0 * fps).round());
  }

  int durationMs(double fps) {
    if (hold) return holdDurationMs;
    return fps <= 0 ? 0 : (frames / fps * 1000).round();
  }

  @override
  String toString() => hold
      ? 'H@$startFrame(${holdDurationMs}ms)'
      : '${reverse ? 'R' : 'F'}[$startFrame..$endFrame)';
}

/// Walks the sequence over the trimmed selection, one phase at a time.
///
/// The cursor is the whole contract: every phase begins exactly where the last
/// one stopped, so the footage plays as one continuous take instead of three
/// clips glued at their edges. A phase that runs out of footage is truncated,
/// and the sequence ends there rather than looping back into the clip — "no
/// stretching to fit" means the source, not the sequence, decides when it stops.
///
/// A reversed phase drops its opening frame when it follows a forward one: that
/// frame is the one the forward leg just showed, and replaying it reads as a
/// hitch exactly at the turnaround.
List<MotionSegment> sequenceSegments(
  MotionSequence sequence,
  int selectionStart,
  int selectionEnd,
  double fps,
) {
  if (fps <= 0 || selectionEnd <= selectionStart) return const [];
  final phases = sequence.phases;
  if (phases.isEmpty) return const [];

  // The cursor is the frame a forward step would show next, so "the last frame
  // shown" is always cursor - 1. Both legs are expressed against that single
  // number, which is what makes them join seamlessly:
  //
  //   forward:  [cursor, cursor + n)          cursor += n
  //   reverse:  [cursor - 1 - n, cursor - 1)  cursor = start + 1
  //
  // A reverse leg therefore begins at cursor - 2, one frame below the last
  // forward frame. That is the apex drop: the frame already on screen is not
  // shown twice at the turnaround. When the previous leg was already reverse,
  // cursor - 2 is simply the next frame back, so consecutive reverse phases
  // keep flowing without the special case.
  //
  // A sequence that opens on reverse has shown nothing yet, so it starts one
  // past the selection end: the first frame it shows is selectionEnd - 1.
  // A routine may open on a hold, which has no direction of its own. The first
  // moving phase decides where the cursor starts.
  final firstMoving = phases.firstWhere(
    (phase) => !phase.hold,
    orElse: () => phases.first,
  );
  var cursor = firstMoving.reverse ? selectionEnd + 1 : selectionStart;
  var direction = firstMoving.reverse;
  final segments = <MotionSegment>[];

  for (final phase in phases) {
    if (phase.hold) {
      // Freeze the frame already on screen. The cursor does not move: a hold is
      // time passing, not footage being consumed.
      final still = (cursor - 1).clamp(selectionStart, selectionEnd - 1);
      segments.add(
        MotionSegment(
          reverse: direction,
          startFrame: still,
          endFrame: still + 1,
          hold: true,
          holdDurationMs: phase.durationMs,
        ),
      );
      continue;
    }

    direction = phase.reverse;
    final wanted = math.max(1, (phase.durationMs / 1000.0 * fps).round());

    if (phase.reverse) {
      final end = cursor - 1;
      final start = math.max(selectionStart, end - wanted);
      if (end <= start) break;
      final frames = end - start;
      segments.add(
        MotionSegment(reverse: true, startFrame: start, endFrame: end),
      );
      cursor = start + 1;
      if (frames < wanted) break;
    } else {
      final start = cursor;
      final end = math.min(selectionEnd, cursor + wanted);
      if (end <= start) break;
      final frames = end - start;
      segments.add(
        MotionSegment(reverse: false, startFrame: start, endFrame: end),
      );
      cursor = end;
      if (frames < wanted) break;
    }
  }

  return segments;
}

/// The transition length in frames for [fps], from the style's 30 fps budget.
int transitionFrameCount(MotionSequence sequence, double fps) {
  final frames = motionStyleSpec(sequence.style).transitionFrames;
  if (fps <= 0) return frames;
  return math.max(2, (frames * fps / 30).round());
}
