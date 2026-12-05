import 'package:flutter/material.dart';

/// Clip length targets offered when planning an event. The recorder stops on
/// its own at whichever comes first — this pick or the product limit — so a
/// clip never needs hand-stopping.
const List<int> kLengthChoiceSeconds = [6, 12, 15];

/// A share target shape: the ratio drawn as guides on the viewfinder and the
/// pixel size handed to the renderer as an [EditPlan] output.
///
/// Recording always stays at the sensor's native framing. Cropping happens at
/// render time, so switching ratios after recording never loses pixels.
@immutable
class AspectPreset {
  const AspectPreset({
    required this.id,
    required this.label,
    this.width,
    this.height,
    this.longEdge = 1920,
  });

  /// No crop — keep whatever the sensor produced.
  const AspectPreset.noCrop({required this.id, required this.label})
    : width = null,
      height = null,
      longEdge = 1920;

  final String id;
  final String label;

  /// Ratio parts, e.g. 9 and 16 for vertical video. Null means "don't crop".
  final int? width;
  final int? height;

  /// The longer output edge; the shorter one follows from the ratio so every
  /// preset lands on a comparable file size.
  final int longEdge;

  bool get crops => width != null && height != null;

  double get ratio => crops ? width! / height! : 9 / 16;

  bool get isPortrait => ratio <= 1;

  /// Even dimensions: libx264 with yuv420p rejects odd widths and heights.
  Size? get outputSize => outputSizeAt(longEdge);

  /// Even dimensions when the longer edge is [edge]. The editor uses this to
  /// render smaller on a low-RAM phone without changing the chosen preset.
  Size? outputSizeAt(int edge) {
    if (!crops) return null;
    // width/height are ratio parts, not pixels — scale them so the longer edge
    // lands on [edge] (1920 -> 9:16 gives 1080x1920, 16:9 gives 1920x1080).
    final portrait = isPortrait;
    final scale = edge / (portrait ? height! : width!);
    return Size(_even(width! * scale), _even(height! * scale));
  }

  static double _even(double value) {
    final rounded = value.round();
    return (rounded - (rounded % 2)).toDouble();
  }

  static const AspectPreset free = AspectPreset.noCrop(
    id: 'free',
    label: 'FREE',
  );

  /// The product default: matches EditPlan's 1080x1920 output.
  static const AspectPreset full = AspectPreset(
    id: '9:16',
    label: '9:16',
    width: 9,
    height: 16,
  );

  static const List<AspectPreset> all = [
    free,
    full,
    AspectPreset(id: '4:5', label: '4:5', width: 4, height: 5),
    AspectPreset(id: '1:1', label: '1:1', width: 1, height: 1),
    AspectPreset(id: '16:9', label: '16:9', width: 16, height: 9),
  ];

  @override
  bool operator ==(Object other) => other is AspectPreset && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
