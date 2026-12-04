import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Maps a viewfinder tap to normalized sensor coordinates. The plugin receives
/// raw landscape preview dimensions while SpinCut displays them transposed.
({Rect rect, Offset normalized})? mapPreviewTap({
  required Size rawPreview,
  required Size viewport,
  required Offset local,
}) {
  if (rawPreview.width <= 0 ||
      rawPreview.height <= 0 ||
      viewport.width <= 0 ||
      viewport.height <= 0) {
    return null;
  }
  final shown = Size(rawPreview.height, rawPreview.width);
  final width = viewport.width;
  final height = width * shown.height / shown.width;
  final rect = Rect.fromCenter(
    center: viewport.center(Offset.zero),
    width: width,
    height: height,
  );
  if (!rect.contains(local)) return null;
  return (
    rect: rect,
    normalized: Offset(
      ((local.dx - rect.left) / rect.width).clamp(0.0, 1.0),
      ((local.dy - rect.top) / rect.height).clamp(0.0, 1.0),
    ),
  );
}

double clampZoom(double value, double minimum, double maximum) {
  if (maximum < minimum) return minimum;
  if (!value.isFinite) return minimum;
  return value.clamp(math.max(minimum, 0.0), maximum).toDouble();
}
