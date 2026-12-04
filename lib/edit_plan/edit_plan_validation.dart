import 'edit_plan.dart';

/// Returns human-readable validation errors. An empty list means the plan
/// passed these basic checks. Pass [sourceDurationMs] when it is known, and
/// [musicDurationMs] when the picked audio file has been probed.
List<String> validateEditPlan(
  EditPlan plan, {
  int? sourceDurationMs,
  int? musicDurationMs,
}) {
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
  if (plan.sequence != null) {
    // A sequence names real frames itself, so the pass-slice checks below do
    // not apply — the sequence's own rules are stricter where it matters.
    final sequenceError = plan.sequence!.validationError;
    if (sequenceError != null) errors.add(sequenceError);
  } else {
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
      // A slice outside 0..1 would name frames the selection does not contain, and
      // an empty one renders nothing — both are impossible plans, so they fail
      // here rather than producing a silent gap mid-spin.
      if (!pass.sliceStart.isFinite ||
          !pass.sliceEnd.isFinite ||
          pass.sliceStart < 0 ||
          pass.sliceEnd > 1 ||
          pass.sliceEnd <= pass.sliceStart) {
        errors.add('Each pass must cover a usable part of the clip.');
        break;
      }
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

  final music = plan.music;
  if (music != null) {
    if (music.sourcePath.trim().isEmpty) {
      errors.add('Choose a music file.');
    }
    if (music.trimStartMs < 0) {
      errors.add('Music start must be zero or greater.');
    }
    if (music.trimEndMs <= music.trimStartMs) {
      errors.add('Music end must be greater than music start.');
    }
    if (musicDurationMs != null && music.trimEndMs > musicDurationMs) {
      errors.add('Music end cannot exceed the song duration.');
    }
    if (!music.volume.isFinite || music.volume < 0 || music.volume > 1) {
      errors.add('Music volume must be between 0 and 1.');
    }
  }

  final frame = plan.frame;
  if (!frame.isNone) {
    if (frame.thicknessRatio <= 0 || frame.thicknessRatio >= 0.5) {
      errors.add('Frame thickness must stay between 0 and half the image.');
    }
    // The border is forced even; an odd ratio at tiny sizes can still eat both
    // pixels of a dimension, which scale/crop would reject.
    final longEdge = plan.outputWidth >= plan.outputHeight
        ? plan.outputWidth
        : plan.outputHeight;
    final border = (longEdge * frame.thicknessRatio).round() & ~1;
    if (plan.outputWidth - 2 * border < 16 ||
        plan.outputHeight - 2 * border < 16) {
      errors.add('Frame leaves no room for the video.');
    }
  }

  return List.unmodifiable(errors);
}
