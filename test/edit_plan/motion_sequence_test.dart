import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/edit_plan_validation.dart';
import 'package:spincut/edit_plan/motion_sequence.dart';
import 'package:spincut/edit_plan/style.dart';
import 'package:spincut/render/ffmpeg_render_backend.dart';

/// Durations are authored in milliseconds, but the walk is in frames. The
/// tests pin fps to 10 everywhere it keeps the arithmetic legible, then repeat
/// the important joins at 30 to match the shipped budget.
const double _fps = 10;

MotionSequence _sequence(
  List<MotionPhase> phases, {
  MotionStyle style = MotionStyle.smoothFlow,
  double intensity = 1.0,
}) => MotionSequence(phases: phases, style: style, intensity: intensity);

void main() {
  group('MotionSequence model', () {
    test('the shipped presets are valid and mix both directions', () {
      for (final preset in kSequencePresets) {
        expect(preset.isValid, isTrue, reason: preset.summary);
        expect(preset.phases.any((p) => p.reverse), isTrue);
        expect(preset.phases.any((p) => !p.reverse), isTrue);
        expect(
          preset.phases.length,
          lessThanOrEqualTo(MotionSequence.maxPhases),
        );
      }
    });

    test('summary names the style and every phase on one line', () {
      final sequence = _sequence([
        MotionPhase(reverse: false, durationMs: 2500),
        MotionPhase(reverse: true, durationMs: 1500),
        MotionPhase(reverse: false, durationMs: 3000),
      ]);

      expect(sequence.pattern, 'F R F');
      expect(sequence.totalDurationMs, 7000);
      expect(sequence.summary, 'Smooth Flow · F2.5 R1.5 F3');
    });

    test('a sequence must contain both a forward and a reverse phase', () {
      final forwardOnly = _sequence([
        MotionPhase(reverse: false, durationMs: 2000),
        MotionPhase(reverse: false, durationMs: 2000),
      ]);
      final reverseOnly = _sequence([
        MotionPhase(reverse: true, durationMs: 2000),
        MotionPhase(reverse: true, durationMs: 2000),
      ]);

      expect(forwardOnly.validationError, isNotNull);
      expect(reverseOnly.validationError, isNotNull);
      expect(forwardOnly.validationError, contains('forward and one reverse'));
    });

    test('an empty sequence, too many phases and bad timing all fail', () {
      expect(
        _sequence(const []).validationError,
        contains('at least one phase'),
      );

      final tooMany = _sequence([
        for (var i = 0; i < MotionSequence.maxPhases + 1; i++)
          MotionPhase(reverse: i.isOdd, durationMs: 1000),
      ]);
      expect(tooMany.validationError, contains('at most'));

      final tooShort = _sequence([
        MotionPhase(reverse: false, durationMs: MotionPhase.minDurationMs - 1),
        const MotionPhase(reverse: true, durationMs: 1000),
      ]);
      expect(tooShort.validationError, contains('0.3 and 15 seconds'));

      final tooLong = _sequence([
        MotionPhase(reverse: false, durationMs: MotionPhase.maxDurationMs + 1),
        const MotionPhase(reverse: true, durationMs: 1000),
      ]);
      expect(tooLong.validationError, contains('0.3 and 15 seconds'));
    });

    test('intensity must stay between 0 and 1', () {
      const phases = [
        MotionPhase(reverse: false, durationMs: 1000),
        MotionPhase(reverse: true, durationMs: 1000),
      ];

      expect(_sequence(phases, intensity: -0.1).validationError, isNotNull);
      expect(_sequence(phases, intensity: 1.1).validationError, isNotNull);
      expect(_sequence(phases, intensity: 0).isValid, isTrue);
      expect(_sequence(phases, intensity: 1).isValid, isTrue);
    });

    test('JSON round-trips and clamps hostile values on the way in', () {
      final sequence = _sequence(
        [
          const MotionPhase(reverse: false, durationMs: 2500),
          const MotionPhase(reverse: true, durationMs: 1500),
        ],
        style: MotionStyle.partyImpact,
        intensity: 0.65,
      );

      final decoded = MotionSequence.fromJson(
        jsonDecode(jsonEncode(sequence.toJson())) as Map<String, dynamic>,
      );
      expect(decoded, sequence);

      final clamped = MotionSequence.fromJson({
        'style': 'partyImpact',
        'intensity': 9.0,
        'phases': [
          {'reverse': false, 'durationMs': 10},
          {'reverse': true, 'durationMs': 99000},
          for (var i = 0; i < 4; i++) {'reverse': i.isOdd, 'durationMs': 1000},
        ],
      })!;
      expect(clamped.intensity, 1.0);
      expect(clamped.phases.first.durationMs, MotionPhase.minDurationMs);
      expect(clamped.phases[1].durationMs, MotionPhase.maxDurationMs);
      expect(clamped.phases.length, MotionSequence.maxPhases);
    });

    test('unusable JSON degrades to no sequence instead of throwing', () {
      expect(MotionSequence.fromJson(null), isNull);
      expect(MotionSequence.fromJson('nope'), isNull);
      expect(MotionSequence.fromJson(<String, dynamic>{}), isNull);
      expect(MotionSequence.fromJson({'phases': <dynamic>[]}), isNull);
      expect(MotionSequence.fromJson({'phases': 'nope'}), isNull);
    });
  });

  group('sequenceSegments', () {
    test('forward, reverse, forward tiles without a gap', () {
      // 20 forward frames leaves room to travel 10 back and 10 forward again.
      final sequence = _sequence([
        const MotionPhase(reverse: false, durationMs: 2000),
        const MotionPhase(reverse: true, durationMs: 1000),
        const MotionPhase(reverse: false, durationMs: 1000),
      ]);

      final segments = sequenceSegments(sequence, 0, 100, _fps);

      expect(segments, hasLength(3));
      expect(segments[0].toString(), 'F[0..20)');
      // The reverse leg drops the apex frame (19), so it plays 18 down to 9.
      expect(segments[1].toString(), 'R[9..19)');
      // Forward resumes at 10 — the frame after the last reverse frame.
      expect(segments[2].toString(), 'F[10..20)');

      // Every leg ends exactly where the next begins, in playback order.
      expect(segments[0].endFrame - 1, 19); // last shown going forward
      expect(segments[1].endFrame - 1, 18); // first shown going backward
      expect(segments[1].startFrame, 9); // last shown going backward
      expect(segments[2].startFrame, 10); // first shown going forward again
    });

    test(
      'consecutive forward phases continue instead of repeating a frame',
      () {
        final segments = sequenceSegments(
          _sequence([
            const MotionPhase(reverse: false, durationMs: 1000),
            const MotionPhase(reverse: false, durationMs: 1000),
          ]),
          0,
          100,
          _fps,
        );

        expect(segments, hasLength(2));
        expect(segments[0].toString(), 'F[0..10)');
        expect(segments[1].toString(), 'F[10..20)');
      },
    );

    test('consecutive reverse phases flow back without a repeated frame', () {
      final segments = sequenceSegments(
        _sequence([
          const MotionPhase(reverse: true, durationMs: 1000),
          const MotionPhase(reverse: true, durationMs: 1000),
        ]),
        0,
        100,
        _fps,
      );

      expect(segments, hasLength(2));
      // An opening reverse starts at the selection end and plays 99 down to 90.
      expect(segments[0].toString(), 'R[90..100)');
      // The next reverse continues at 89 — not 90 again.
      expect(segments[1].toString(), 'R[80..90)');
    });

    test('a sequence that opens on reverse starts at the selection end', () {
      final segments = sequenceSegments(
        _sequence([
          const MotionPhase(reverse: true, durationMs: 1000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ]),
        0,
        100,
        _fps,
      );

      expect(segments.first.reverse, isTrue);
      expect(segments.first.endFrame, 100);
      // Playback starts one frame below the end: nothing precedes it to drop.
      expect(segments.first.endFrame - 1, 99);
    });

    test('stops at the footage boundary instead of looping back', () {
      final segments = sequenceSegments(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 6000),
          const MotionPhase(reverse: true, durationMs: 1000),
        ]),
        0,
        25,
        _fps,
      );

      expect(segments, hasLength(1));
      expect(segments.single.toString(), 'F[0..25)');
      expect(segments.single.frames, 25);
    });

    test('a reverse leg clips at the selection start and stops there', () {
      final segments = sequenceSegments(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 300),
          const MotionPhase(reverse: true, durationMs: 2000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ]),
        0,
        100,
        _fps,
      );

      // Three forward frames, then only two frames of room to reverse into.
      expect(segments, hasLength(2));
      expect(segments[1].reverse, isTrue);
      expect(segments[1].startFrame, 0);
      expect(segments[1].endFrame, 2);
    });

    test('the selection window bounds both directions', () {
      final segments = sequenceSegments(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 1000),
          const MotionPhase(reverse: true, durationMs: 1000),
        ]),
        40,
        60,
        _fps,
      );

      expect(segments.first.toString(), 'F[40..50)');
      expect(segments.last.reverse, isTrue);
      expect(segments.last.startFrame, greaterThanOrEqualTo(40));
      expect(segments.last.endFrame, lessThanOrEqualTo(60));
    });

    test('invalid fps or an empty selection yields no segments', () {
      final sequence = _sequence([
        const MotionPhase(reverse: false, durationMs: 1000),
        const MotionPhase(reverse: true, durationMs: 1000),
      ]);

      expect(sequenceSegments(sequence, 0, 100, 0), isEmpty);
      expect(sequenceSegments(sequence, 50, 50, _fps), isEmpty);
      expect(sequenceSegments(sequence, 60, 50, _fps), isEmpty);
    });
  });

  group('transitionFrameCount', () {
    test('scales the 30 fps budget to the real frame rate', () {
      const smooth = MotionSequence(
        phases: [MotionPhase(reverse: false, durationMs: 1000)],
        style: MotionStyle.smoothFlow,
      );
      const party = MotionSequence(
        phases: [MotionPhase(reverse: false, durationMs: 1000)],
        style: MotionStyle.partyImpact,
      );

      expect(
        transitionFrameCount(smooth, 30),
        motionStyleSpec(MotionStyle.smoothFlow).transitionFrames,
      );
      expect(
        transitionFrameCount(smooth, 60),
        motionStyleSpec(MotionStyle.smoothFlow).transitionFrames * 2,
      );
      expect(
        transitionFrameCount(party, 30),
        motionStyleSpec(MotionStyle.partyImpact).transitionFrames,
      );
      expect(
        transitionFrameCount(party, 60),
        motionStyleSpec(MotionStyle.partyImpact).transitionFrames * 2,
      );
    });

    test('never drops below two frames, even at an absurd rate', () {
      const smooth = MotionSequence(
        phases: [MotionPhase(reverse: false, durationMs: 1000)],
      );
      expect(transitionFrameCount(smooth, 1), 2);
      // Unknown rate falls back to the raw 30 fps budget.
      expect(
        transitionFrameCount(smooth, 0),
        motionStyleSpec(MotionStyle.smoothFlow).transitionFrames,
      );
    });
  });

  group('footage requirement', () {
    test('reverse legs retrace, so the span is not the duration sum', () {
      const sequence = MotionSequence(
        phases: [
          MotionPhase(reverse: false, durationMs: 2500),
          MotionPhase(reverse: true, durationMs: 1500),
          MotionPhase(reverse: false, durationMs: 3000),
        ],
      );

      // Cursor: 0 -> 2.5s -> 1.0s -> 4.0s. Span 4.0s, not 7.0s.
      expect(sequence.requiredSourceFrames(30), 120);
      expect(sequence.requiredSourceMs(30), 4000);
    });

    test('a reverse-first routine measures its full one-way sweep', () {
      const sequence = MotionSequence(
        phases: [
          MotionPhase(reverse: true, durationMs: 1000),
          MotionPhase(reverse: false, durationMs: 3000),
        ],
      );

      // 0 -> -1s -> +2s: the span is 3s.
      expect(sequence.requiredSourceMs(10), 3000);
    });

    test('fittedTo shrinks proportionally until the span fits', () {
      const sequence = MotionSequence(
        phases: [
          MotionPhase(reverse: false, durationMs: 2000),
          MotionPhase(reverse: true, durationMs: 1000),
          MotionPhase(reverse: false, durationMs: 2000),
        ],
      );
      // Span 3s. Fitting it into 1.5s halves every phase.
      final fitted = sequence.fittedTo(1500, 10);

      expect(fitted.phases.map((p) => p.durationMs), [1000, 500, 1000]);
      expect(fitted.requiredSourceMs(10), 1500);
    });

    test('fittedTo leaves a routine that already fits untouched', () {
      const sequence = MotionSequence(
        phases: [
          MotionPhase(reverse: false, durationMs: 1000),
          MotionPhase(reverse: true, durationMs: 1000),
        ],
      );
      expect(identical(sequence.fittedTo(5000, 10), sequence), isTrue);
      expect(identical(sequence.fittedTo(0, 10), sequence), isTrue);
    });
  });

  group('EditPlan integration', () {
    EditPlan planWith(MotionSequence sequence, {int endMs = 8000}) => EditPlan(
      sourcePath: 'clip.mp4',
      trimStartMs: 0,
      trimEndMs: endMs,
      sequence: sequence,
    );

    test('JSON and copyWith carry the sequence, and can clear it', () {
      final sequence = _sequence(
        [
          const MotionPhase(reverse: false, durationMs: 2000),
          const MotionPhase(reverse: true, durationMs: 1000),
        ],
        style: MotionStyle.dynamicPulse,
        intensity: 0.5,
      );
      final plan = planWith(sequence);

      final decoded = EditPlan.fromJson(
        jsonDecode(jsonEncode(plan.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.sequence, sequence);

      expect(plan.copyWith().sequence, sequence);
      expect(plan.copyWith(sequence: EditPlan.clearOptional).sequence, isNull);
    });

    test('validation reports sequence rules instead of pass-slice rules', () {
      final allForward = planWith(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 2000),
          const MotionPhase(reverse: false, durationMs: 2000),
        ]),
      );

      final errors = validateEditPlan(allForward, sourceDurationMs: 8000);
      expect(errors, contains(contains('forward and one reverse')));
      expect(errors.where((e) => e.contains('pass')), isEmpty);
    });

    test('a valid sequence passes validation', () {
      final plan = planWith(kSmoothSequence);
      expect(validateEditPlan(plan, sourceDurationMs: 20000), isEmpty);
    });

    test('duration estimate matches the resolved segments and the parts', () {
      final plan = planWith(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 3000),
          const MotionPhase(reverse: true, durationMs: 1500),
          const MotionPhase(reverse: false, durationMs: 2000),
        ]),
      );

      // 300 frames at 30 fps, selection capped to trimEnd (8000 ms = 240). The
      // routine only authors six and a half seconds, so the resolved segments
      // carry a trailing hold that covers the full selection.
      expect(plan.estimatedOutputDurationMs(300, 30), 8000);

      final parts = FfmpegRenderBackend.buildRenderParts(
        plan,
        frames: 300,
        fps: 30,
        outputPath: '/tmp/out.mp4',
      );
      expect(
        parts.fold<int>(0, (sum, part) => sum + part.durationMs.round()),
        8000,
      );
    });

    test('the estimate follows a hold and a fast turn tail', () {
      final plan = planWith(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 3000),
          const MotionPhase(reverse: false, durationMs: 1000, hold: true),
          const MotionPhase(reverse: true, durationMs: 1500),
          const MotionPhase(reverse: false, durationMs: 2000),
        ], style: MotionStyle.partyImpact),
      );

      final expected = plan.estimatedOutputDurationMs(300, 30);
      final parts = FfmpegRenderBackend.buildRenderParts(
        plan,
        frames: 300,
        fps: 30,
        outputPath: '/tmp/out.mp4',
      );

      // The hold is authored time and the turning reverse leg is split into a
      // body plus a faster tail; the sum of the parts must still equal the
      // single number the progress bar and music cap use.
      expect(
        parts.fold<int>(0, (sum, part) => sum + part.durationMs.round()),
        closeTo(expected, 1),
      );
      expect(
        parts.any((p) => p.graph.contains('tpad=stop_mode=clone')),
        isTrue,
      );
      expect(parts.any((p) => p.graph.contains('fps=17')), isTrue);
    });
  });

  group('impact whoosh timing', () {
    EditPlan planWith(
      MotionSequence sequence, {
      int endMs = 8000,
      AudioTrack? music,
    }) => EditPlan(
      sourcePath: 'clip.mp4',
      trimStartMs: 0,
      trimEndMs: endMs,
      sequence: sequence,
      music: music,
    );

    test('whooshes land on turns, not on the opening leg', () {
      final plan = planWith(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 2000),
          const MotionPhase(reverse: true, durationMs: 1000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ], style: MotionStyle.dynamicPulse),
        // The selection matches the routine, so nothing is stretched and the
        // numbers below describe the authored timeline itself.
        endMs: 4000,
      );

      // 10 fps with Pulse's 2-frame ramp at 1.5x: the body is 1.8s and the
      // one resampled tail frame adds ~143ms to each turn.
      final times = FfmpegRenderBackend.whooshTimesFor(plan, 200, 10);
      expect(times, [1943, 2886]);
    });

    test('a freeze keeps direction, so only the real turn sounds', () {
      final plan = planWith(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 1000),
          const MotionPhase(reverse: false, durationMs: 500, hold: true),
          const MotionPhase(reverse: true, durationMs: 1000),
        ], style: MotionStyle.dynamicPulse),
        endMs: 2500,
      );

      // The hold adds 500ms of screen time before the reverse leg begins; a
      // leg that ends in a hold is not ramped, so the forward leg is a clean
      // 1.0s.
      expect(FfmpegRenderBackend.whooshTimesFor(plan, 200, 10), [1500]);
    });

    test('the style can disable the sound', () {
      final plan = planWith(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 2000),
          const MotionPhase(reverse: true, durationMs: 1000),
        ]),
      );
      expect(FfmpegRenderBackend.whooshTimesFor(plan, 200, 10), isEmpty);
    });

    test('party impact gets a whoosh on every real turnaround', () {
      final plan = planWith(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 2000),
          const MotionPhase(reverse: true, durationMs: 1000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ], style: MotionStyle.partyImpact),
        endMs: 4000,
      );

      // The first leg ramps 3 frames at 1.8x before the turn: the body is
      // 1.7s and the fast tail adds 333ms at 10 fps.
      final times = FfmpegRenderBackend.whooshTimesFor(plan, 200, 10);
      expect(times, hasLength(2));
      expect(times.first, closeTo(2033, 2));
      expect(times.last, greaterThan(times.first));
    });

    test('the mux pass synthesizes a noise burst per turn', () {
      final plan = planWith(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 2000),
          const MotionPhase(reverse: true, durationMs: 1000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ], style: MotionStyle.partyImpact),
        endMs: 4000,
      );
      const info = MediaInfo(frames: 200, fps: 10);
      final args = FfmpegRenderBackend.muxArgumentsFor(
        plan,
        info,
        'spin.mp4',
        'out.mp4',
      );

      expect(args.join(' '), contains('anoisesrc=color=pink'));
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(graph, contains('adelay=2033'));
      expect(graph, contains('amix=inputs=2'));
      expect(graph, contains('alimiter=limit=0.95'));
      expect(args, contains('-shortest'));
    });

    test('whooshes mix under the song instead of replacing it', () {
      final plan = planWith(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 2000),
          const MotionPhase(reverse: true, durationMs: 1000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ], style: MotionStyle.partyImpact),
        music: const AudioTrack(
          sourcePath: 'song.mp3',
          trimStartMs: 0,
          trimEndMs: 60000,
        ),
      );
      final args = FfmpegRenderBackend.muxArgumentsFor(
        plan,
        const MediaInfo(frames: 200, fps: 10),
        'spin.mp4',
        'out.mp4',
      );
      final graph = args[args.indexOf('-filter_complex') + 1];

      expect(graph, contains('[mus]'));
      expect(graph, contains('amix=inputs=3'));
      expect(args, contains('song.mp3'));
      expect(args.where((a) => a == '-i').length, 4); // spin, song, 2 noises
    });
  });

  group('sequence render parts', () {
    const out = '/tmp/out.mp4';

    /// Each chain must open with an input label; an unlabeled chain fails on
    /// device with "Cannot find a matching stream for unlabeled input pad 0".
    void expectGraphWellFormed(String graph) {
      for (final chain in graph.split(';').where((c) => c.trim().isNotEmpty)) {
        expect(
          RegExp(r'^\[[^\]]+\]').hasMatch(chain),
          isTrue,
          reason: 'chain does not start with an input label: $chain',
        );
      }
    }

    List<RenderPart> partsOf(MotionSequence sequence, {int endMs = 30000}) =>
        FfmpegRenderBackend.buildRenderParts(
          EditPlan(
            sourcePath: 'clip.mp4',
            trimStartMs: 0,
            trimEndMs: endMs,
            sequence: sequence,
          ),
          frames: (endMs / 1000 * 30).round(),
          fps: 30,
          outputPath: out,
        );

    test('one part per leg, one per reversal window', () {
      // 150f forward, 120f back (two 60f windows), 30f forward. Smooth Flow has
      // no ramp, so each leg keeps its plain part. The selection is exactly the
      // routine's own ten seconds, so it plays once.
      final parts = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 5000),
          const MotionPhase(reverse: true, durationMs: 4000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ]),
        endMs: 10000,
      );

      expect(parts, hasLength(4));
      for (final part in parts) {
        expectGraphWellFormed(part.graph);
        expect(part.partName, isNotEmpty);
      }
    });

    test(
      'the finished spin covers the whole selection, not just the routine',
      () {
        // The routine authors ten seconds; the selection is thirty. Phases are
        // stretched threefold, so the output runs the full thirty seconds with
        // motion instead of stopping at the last phase.
        final parts = partsOf(
          _sequence([
            const MotionPhase(reverse: false, durationMs: 5000),
            const MotionPhase(reverse: true, durationMs: 4000),
            const MotionPhase(reverse: false, durationMs: 1000),
          ]),
        );

        // F15s, six reverse windows, F3s.
        expect(parts, hasLength(8));
        final totalMs = parts.fold<int>(
          0,
          (sum, part) => sum + part.durationMs.round(),
        );
        expect(totalMs, 30000);
      },
    );

    test('a routine longer than the selection is cut to it exactly', () {
      // The routine authors ten seconds; the selection is only four. The
      // output must be four seconds, not ten.
      final parts = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 5000),
          const MotionPhase(reverse: true, durationMs: 4000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ]),
        endMs: 4000,
      );

      final totalMs = parts.fold<int>(
        0,
        (sum, part) => sum + part.durationMs.round(),
      );
      expect(totalMs, 4000);
    });

    test('the transition lands on direction changes only', () {
      final parts = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 5000),
          const MotionPhase(reverse: true, durationMs: 4000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ]),
        endMs: 10000,
      );

      // F body, R newest window, R older window, F body.
      expect(parts[0].graph, isNot(contains('avgblur')));
      // Newest window of the reverse leg opens the turnaround: transition.
      expect(parts[1].graph, contains('avgblur'));
      expect(parts[1].graph, contains('zoompan'));
      expect(parts[1].graph, contains('concat=n=2'));
      // The older reverse window is an internal boundary, not a real turn.
      expect(parts[2].graph, isNot(contains('avgblur')));
      // Turning forward again is a real direction change.
      expect(parts[3].graph, contains('avgblur'));
    });

    test('intensity zero removes every transition but keeps the legs', () {
      final parts = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 5000),
          const MotionPhase(reverse: true, durationMs: 4000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ], intensity: 0),
        endMs: 10000,
      );

      expect(parts, hasLength(4));
      for (final part in parts) {
        expect(part.graph, isNot(contains('avgblur')));
        expect(part.graph, isNot(contains('zoompan')));
      }
    });

    test('the style sets the join length', () {
      final party = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 5000),
          const MotionPhase(reverse: true, durationMs: 4000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ], style: MotionStyle.partyImpact),
        endMs: 10000,
      );

      // Party is a 12-frame budget at 30 fps, spliced as a leading trim.
      expect(party[2].graph, contains('end_frame=12'));
    });

    test('party impact adds a snap curve, whip, flash and RGB split', () {
      final party = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 5000),
          const MotionPhase(reverse: true, durationMs: 4000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ], style: MotionStyle.partyImpact),
      );

      final join = party[2].graph;
      // pow() is the asymmetric attack; clip() keeps the whip inside frame.
      expect(join, contains('pow(on/'));
      expect(join, contains('clip('));
      expect(join, contains('rgbashift=rh=3:bh=-3'));
      expect(join, contains('fade=t=in:st=0:d=0.070:color=white'));
      expect(join, contains('tpad=start_mode=clone'));
    });

    test('smooth flow keeps the join restrained', () {
      final smooth = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 5000),
          const MotionPhase(reverse: true, durationMs: 4000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ]),
      );

      expect(smooth[1].graph, isNot(contains('rgbashift')));
      expect(smooth[1].graph, isNot(contains('fade=')));
      expect(smooth[1].graph, isNot(contains('tpad=start_mode=clone')));
    });

    test('the two turns punch in opposite directions', () {
      final parts = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 5000),
          const MotionPhase(reverse: true, durationMs: 4000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ], style: MotionStyle.partyImpact),
        endMs: 10000,
      );

      // The punch is a hit on the first frame that decays: turning into
      // reverse slams at full strength, turning back to forward at 75%.
      expect(parts[2].graph, contains('1+0.2600*pow(1-on/'));
      expect(parts[5].graph, contains('1+0.1950*pow(1-on/'));
    });

    test('a short leg caps the join at a third of its frames', () {
      final parts = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 300),
          const MotionPhase(reverse: true, durationMs: 300),
        ], style: MotionStyle.partyImpact),
        endMs: 600,
      );

      // The reverse leg is only 8 frames, so Party's 12-frame splice would eat
      // almost all of it. The cap leaves two.
      expect(parts[2].graph, contains('[ta]trim=start_frame=0:end_frame=2,'));
    });

    test('a turning leg gets a faster tail after its body', () {
      final parts = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 5000),
          const MotionPhase(reverse: true, durationMs: 4000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ], style: MotionStyle.partyImpact),
        endMs: 10000,
      );

      // Party ramps three frames at 1.8x: the tail part runs at fps 17, not 30.
      expect(parts[1].graph, contains('fps=17'));
      expect(parts[1].graph, contains('trim=start_frame=147:end_frame=150'));
    });

    test('a hold freezes one frame for its authored duration', () {
      final parts = partsOf(
        _sequence([
          const MotionPhase(reverse: false, durationMs: 1000),
          const MotionPhase(reverse: false, durationMs: 1500, hold: true),
          const MotionPhase(reverse: true, durationMs: 1000),
        ]),
        endMs: 3500,
      );

      final hold = parts[1];
      expect(hold.graph, contains('tpad=stop_mode=clone'));
      expect(hold.graph, contains('trim=duration=1.500'));
      expect(hold.durationMs, 1500);
      // The hold is a still, so the turn into reverse still lands on the leg
      // after it.
      expect(hold.graph, isNot(contains('avgblur')));
    });

    test('a reverse-first sequence transitions only when it turns forward', () {
      final parts = partsOf(
        _sequence([
          const MotionPhase(reverse: true, durationMs: 1000),
          const MotionPhase(reverse: false, durationMs: 1000),
        ]),
        endMs: 2000,
      );

      // Smooth Flow has no ramp: one reverse part and one forward part, and
      // the selection matches the routine so there is no trailing hold.
      expect(parts, hasLength(2));
      expect(parts[0].graph, isNot(contains('avgblur')));
      expect(parts[0].graph, contains('reverse'));
      expect(parts[1].graph, contains('avgblur'));
    });
  });
}
