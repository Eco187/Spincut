import 'package:camera/camera.dart';

import '../edit_plan/effects.dart';
import 'aspect_preset.dart';

/// Everything chosen before the camera opens, in one place.
///
/// The setup screen owns this; the viewfinder and the editor only read it. It
/// is immutable so a sheet can hand back a [copyWith] result without leaving
/// half-applied state behind.
class CaptureSetup {
  const CaptureSetup({
    this.quality = ResolutionPreset.veryHigh,
    this.preferFrontCamera = true,
    this.aspect = AspectPreset.full,
    this.effects = const EffectSelection(<EffectCategory, EffectOption>{
      EffectCategory.motion: kBoomerang,
    }),
    this.targetSeconds,
  });

  /// Requested sensor quality. Presets are hints, so the device may settle lower.
  final ResolutionPreset quality;

  /// SpinCut clips are almost always shot selfie-style.
  final bool preferFrontCamera;

  /// Share shape: crop guides on the viewfinder, output size for the render.
  final AspectPreset aspect;

  /// One pick per effect category, stacked onto the plan at render time.
  final EffectSelection effects;

  /// Seconds to record before stopping on its own; null means "until I tap".
  final int? targetSeconds;

  CaptureSetup copyWith({
    ResolutionPreset? quality,
    bool? preferFrontCamera,
    AspectPreset? aspect,
    EffectSelection? effects,
    Object? targetSeconds = _clear,
  }) {
    return CaptureSetup(
      quality: quality ?? this.quality,
      preferFrontCamera: preferFrontCamera ?? this.preferFrontCamera,
      aspect: aspect ?? this.aspect,
      effects: effects ?? this.effects,
      // A plain `targetSeconds ?? this.targetSeconds` could never clear the
      // pick, so MANUAL has to arrive as the sentinel rather than null.
      targetSeconds: identical(targetSeconds, _clear)
          ? this.targetSeconds
          : targetSeconds as int?,
    );
  }

  static const Object _clear = Object();

  /// Motion is not optional — there is nothing to render without a spin — so a
  /// bare setup still produces a valid plan.
  EffectSelection get effectsOrDefault =>
      effects.isEmpty ? EffectSelection.of([kBoomerang]) : effects;

  @override
  bool operator ==(Object other) =>
      other is CaptureSetup &&
      other.quality == quality &&
      other.preferFrontCamera == preferFrontCamera &&
      other.aspect == aspect &&
      other.effects == effects &&
      other.targetSeconds == targetSeconds;

  @override
  int get hashCode => Object.hash(
    quality,
    preferFrontCamera,
    aspect,
    effects,
    targetSeconds,
  );
}
