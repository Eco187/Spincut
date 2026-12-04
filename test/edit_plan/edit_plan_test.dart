import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/edit_plan_validation.dart';
import 'package:spincut/edit_plan/effects.dart';
import 'package:spincut/edit_plan/style.dart';
import 'package:spincut/render/ffmpeg_render_backend.dart';

void main() {
  group('EditPlan', () {
    test('Boomerang estimates two passes of the selected duration', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 1000,
        trimEndMs: 4000,
      );

      expect(plan.selectedDurationMs, 3000);
      // No probe yet, so the continuous figure is all the UI has.
      expect(plan.estimatedOutputDurationMs(0, 0), 6000);
    });

    test('a pass sequence sums each pass at its own rate', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 0,
        trimEndMs: 2500,
        effects: EffectSelection(<EffectCategory, EffectOption>{
          EffectCategory.motion: kHero,
        }),
      );

      expect(plan.passes.length, 3);
      expect(plan.effects.reverseLegs, 0);
      // slow-fast-slow: each pass covers its own third of the selection, so the
      // clip plays once — at 0.6x over the first 30%, 1.5x over the next 40%,
      // 0.6x over the last 30%. This used to sum three full passes.
      expect(
        plan.estimatedOutputDurationMs(0, 0),
        (2500 * 0.3 / 0.6 + 2500 * 0.4 / 1.5 + 2500 * 0.3 / 0.6).round(),
      );
    });

    test('an empty selection still renders a default boomerang', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 0,
        trimEndMs: 2000,
      );

      expect(plan.passes.length, 2);
      expect(plan.effects.reverseLegs, 1);
      expect(plan.estimatedOutputDurationMs(0, 0), 4000);
    });

    // The renderer counts whole frames; the estimate must land on the same
    // number, because progress and the music cap are both derived from it.
    test('a probed plan estimates in whole frames', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 0,
        trimEndMs: 2000,
      );

      // 60 forward + 59 reversed: the turnaround frame is shown once.
      expect(plan.estimatedOutputDurationMs(300, 30), 3967);
      expect(
        plan.estimatedOutputDurationMs(300, 30),
        FfmpegRenderBackend.buildRenderParts(
          plan,
          frames: 300,
          fps: 30,
          outputPath: '/tmp/out.mp4',
        ).fold<int>(0, (sum, p) => sum + p.durationMs.round()),
      );
    });

    test('JSON preserves the complete reusable edit', () {
      const plan = EditPlan(
        sourcePath: '/media/source.mp4',
        trimStartMs: 450,
        trimEndMs: 3600,
        effects: EffectSelection(<EffectCategory, EffectOption>{
          EffectCategory.motion: kBoomerangSlow,
        }),
        outputWidth: 1080,
        outputHeight: 1350,
        music: AudioTrack(
          sourcePath: '/media/song.mp3',
          trimStartMs: 10000,
          trimEndMs: 22000,
          volume: 0.7,
          fadeInMs: 500,
          fadeOutMs: 800,
          credit: 'Artist',
          license: 'CC BY 4.0',
          sourceUrl: 'https://example.test/source',
        ),
        frame: FrameStyle(id: 'gold', label: 'Gold', colorHex: '#D9A441'),
        overlay: OverlayStyle(
          sourcePath: '/media/logo.png',
          anchor: OverlayAnchor.bottomRight,
          xOffset: 0.12,
          yOffset: 0.08,
          widthScale: 0.25,
          opacity: 0.8,
          aspect: 2.4,
        ),
      );

      final decoded = EditPlan.fromJson(
        jsonDecode(jsonEncode(plan.toJson())) as Map<String, dynamic>,
      );

      expect(decoded.sourcePath, plan.sourcePath);
      expect(decoded.trimStartMs, plan.trimStartMs);
      expect(decoded.trimEndMs, plan.trimEndMs);
      expect(decoded.effects, plan.effects);
      expect(decoded.outputWidth, plan.outputWidth);
      expect(decoded.outputHeight, plan.outputHeight);
      expect(decoded.music, plan.music);
      expect(decoded.frame, plan.frame);
      expect(decoded.overlay, plan.overlay);
    });

    test('malformed optional edit data falls back safely', () {
      final plan = EditPlan.fromJson({
        'sourcePath': 'old.mp4',
        'trimStartMs': -20,
        'trimEndMs': 100,
        'effects': {
          'motion': {
            'id': 'future-motion',
            'passes': [
              {'reverse': true, 'speedFactor': 0, 'sliceStart': -1},
            ],
          },
        },
      });

      expect(plan.trimStartMs, 0);
      expect(plan.music, isNull);
      expect(plan.frame.isNone, isTrue);
      expect(plan.overlay.isNone, isTrue);
      expect(plan.passes.single.speedFactor, 1.0);
      expect(plan.passes.single.sliceStart, 0.0);
      expect(plan.effects[EffectCategory.motion]?.id, 'future-motion');
    });

    test('valid plan has no validation errors', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 0,
        trimEndMs: 3000,
      );

      expect(validateEditPlan(plan, sourceDurationMs: 5000), isEmpty);
    });

    test('invalid trim and odd output dimensions are reported', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 3000,
        trimEndMs: 1000,
        outputWidth: 1081,
      );

      final errors = validateEditPlan(plan, sourceDurationMs: 2000);

      expect(errors, contains('Trim end must be greater than trim start.'));
      expect(errors, contains('Trim start must fall inside the source video.'));
      expect(errors.any((error) => error.contains('even numbers')), isTrue);
    });

    test('trim range that starts past the source duration is rejected', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 6000,
        trimEndMs: 8000,
      );

      final errors = validateEditPlan(plan, sourceDurationMs: 5000);

      expect(
        errors,
        contains('Trim end cannot exceed the source video duration.'),
      );
      expect(errors, contains('Trim start must fall inside the source video.'));
    });
  });
}
