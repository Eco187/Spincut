import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/edit_plan/edit_plan.dart';
import 'package:spincut/edit_plan/edit_plan_validation.dart';
import 'package:spincut/edit_plan/effects.dart';

void main() {
  group('EditPlan', () {
    test('Boomerang estimates two passes of the selected duration', () {
      const plan = EditPlan(
        sourcePath: 'sample.mp4',
        trimStartMs: 1000,
        trimEndMs: 4000,
      );

      expect(plan.selectedDurationMs, 3000);
      expect(plan.estimatedOutputDurationMs, 6000);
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
      // slow-fast-slow: two 0.6x passes and one 1.5x pass over the same range.
      expect(
        plan.estimatedOutputDurationMs,
        (2500 / 0.6 * 2 + 2500 / 1.5).round(),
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
      expect(plan.estimatedOutputDurationMs, 4000);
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

      expect(errors, contains('Trim end cannot exceed the source video duration.'));
      expect(errors, contains('Trim start must fall inside the source video.'));
    });
  });
}
