import 'edit_plan.dart';

/// Returns human-readable validation errors. An empty list means the plan
/// passed these basic checks. Pass [sourceDurationMs] when it is known.
List<String> validateEditPlan(EditPlan plan, {int? sourceDurationMs}) {
  final errors = <String>[];

  if (plan.sourcePath.trim().isEmpty) {
    errors.add('Choose a source video.');
  }
  if (plan.trimStartMs < 0) {
    errors.add('Trim start must be zero or greater.');
  }
  if (plan.trimEndMs <= plan.trimStartMs) {
    errors.add('Trim end must be greater than trim start.');
  }
  if (sourceDurationMs != null && sourceDurationMs <= 0) {
    errors.add('Source duration must be greater than zero.');
  }
  if (sourceDurationMs != null && plan.trimEndMs > sourceDurationMs) {
    errors.add('Trim end cannot exceed the source video duration.');
  }
  if (sourceDurationMs != null && plan.trimStartMs >= sourceDurationMs) {
    errors.add('Trim start must fall inside the source video.');
  }
  if (plan.passes.isEmpty) {
    errors.add('Choose at least one pass to render.');
  }
  for (final pass in plan.passes) {
    if (!pass.speedFactor.isFinite ||
        pass.speedFactor <= 0 ||
        pass.speedFactor > 4.0) {
      errors.add('Speed must be greater than 0 and no more than 4.0x.');
      break;
    }
  }
  if (plan.outputWidth <= 0 || plan.outputHeight <= 0) {
    errors.add('Output dimensions must be positive.');
  }
  if (plan.outputWidth.isOdd || plan.outputHeight.isOdd) {
    errors.add(
      'Output width and height must be even numbers for broad codec compatibility.',
    );
  }

  return List.unmodifiable(errors);
}
