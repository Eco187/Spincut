import 'effects.dart';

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
    this.includeSourceAudio = false,
  });

  final String sourcePath;
  final int trimStartMs;
  final int trimEndMs;

  /// The chosen effect sequence.
  final EffectSelection effects;

  final int outputWidth;
  final int outputHeight;
  final bool includeSourceAudio;

  /// The passes to render, in order.
  List<EffectPass> get passes => effects.passes;

  /// The average rate across passes; per-pass factors drive the renderer.
  double get speed => effects.speedFactor;

  int get selectedDurationMs => trimEndMs - trimStartMs;

  /// Approximate output duration before any encoder/frame-rate rounding.
  /// Each pass contributes its own length divided by its own speed, so a ramp
  /// like slow-fast-slow sums three different terms.
  int get estimatedOutputDurationMs {
    var totalMs = 0.0;
    for (final pass in passes) {
      if (pass.speedFactor <= 0) return 0;
      totalMs += selectedDurationMs / pass.speedFactor;
    }
    return totalMs.round();
  }

  EditPlan copyWith({
    String? sourcePath,
    int? trimStartMs,
    int? trimEndMs,
    EffectSelection? effects,
    int? outputWidth,
    int? outputHeight,
    bool? includeSourceAudio,
  }) {
    return EditPlan(
      sourcePath: sourcePath ?? this.sourcePath,
      trimStartMs: trimStartMs ?? this.trimStartMs,
      trimEndMs: trimEndMs ?? this.trimEndMs,
      effects: effects ?? this.effects,
      outputWidth: outputWidth ?? this.outputWidth,
      outputHeight: outputHeight ?? this.outputHeight,
      includeSourceAudio: includeSourceAudio ?? this.includeSourceAudio,
    );
  }
}
