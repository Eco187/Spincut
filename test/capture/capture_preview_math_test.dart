import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/capture/capture_preview_math.dart';

void main() {
  test('preview taps ignore letterboxing and normalize the visible frame', () {
    final tap = mapPreviewTap(
      rawPreview: const Size(1920, 1080),
      viewport: const Size(1080, 2400),
      local: const Offset(270, 1200),
    );

    expect(tap, isNotNull);
    expect(tap!.normalized.dx, closeTo(0.25, 0.001));
    expect(tap.normalized.dy, closeTo(0.5, 0.001));
    expect(
      mapPreviewTap(
        rawPreview: const Size(1920, 1080),
        viewport: const Size(1080, 2400),
        local: const Offset(270, 100),
      ),
      isNull,
    );
  });

  test('zoom stays finite and inside the device range', () {
    expect(clampZoom(3.5, 1, 4), 3.5);
    expect(clampZoom(9, 1, 4), 4);
    expect(clampZoom(-2, 1, 4), 1);
    expect(clampZoom(double.nan, 1, 4), 1);
    expect(clampZoom(2, 4, 1), 4);
  });
}
