import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

import '../edit_plan/effects.dart';
import '../edit_plan/motion_sequence.dart';
import '../edit_plan/style.dart';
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
    this.music,
    this.frame = FrameStyle.none,
    this.overlay = OverlayStyle.none,
    this.motionTemplates = const [],
    this.sequence,
    this.sequencePresets = const [],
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

  /// The event's song, carried so a clip renders with it without asking again.
  final AudioTrack? music;

  /// The event's border.
  final FrameStyle frame;

  /// The event's logo or decoration laid over every spin.
  final OverlayStyle overlay;

  /// Named motions saved for this event and offered alongside the built-ins.
  final List<MotionTemplate> motionTemplates;

  /// The event-wide authored routine. Every new clip inherits it until the
  /// guest overrides it with a quick-pick or one of their own.
  final MotionSequence? sequence;

  /// Named routines saved for this event, offered inside the sequence builder.
  final List<MotionPreset> sequencePresets;

  CaptureSetup copyWith({
    ResolutionPreset? quality,
    bool? preferFrontCamera,
    AspectPreset? aspect,
    EffectSelection? effects,
    Object? targetSeconds = _clear,
    Object? music = _keep,
    FrameStyle? frame,
    OverlayStyle? overlay,
    List<MotionTemplate>? motionTemplates,
    Object? sequence = _keep,
    List<MotionPreset>? sequencePresets,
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
      // Same reason for a nullable track: omitting keeps it, the sentinel drops
      // it, a value replaces it.
      music: identical(music, _keep)
          ? this.music
          : identical(music, _clear)
          ? null
          : music as AudioTrack?,
      frame: frame ?? this.frame,
      overlay: overlay ?? this.overlay,
      motionTemplates: motionTemplates ?? this.motionTemplates,
      sequence: identical(sequence, _keep)
          ? this.sequence
          : identical(sequence, _clear)
          ? null
          : sequence as MotionSequence?,
      sequencePresets: sequencePresets ?? this.sequencePresets,
    );
  }

  static const Object _clear = Object();
  static const Object _keep = Object();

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
      other.targetSeconds == targetSeconds &&
      other.music == music &&
      other.frame == frame &&
      other.overlay == overlay &&
      other.sequence == sequence &&
      _sameTemplates(other.motionTemplates, motionTemplates) &&
      listEquals(other.sequencePresets, sequencePresets);

  @override
  int get hashCode => Object.hash(
    quality,
    preferFrontCamera,
    aspect,
    effects,
    targetSeconds,
    music,
    frame,
    overlay,
    Object.hashAll(motionTemplates),
    sequence,
    Object.hashAll(sequencePresets),
  );

  static bool _sameTemplates(List<MotionTemplate> a, List<MotionTemplate> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
