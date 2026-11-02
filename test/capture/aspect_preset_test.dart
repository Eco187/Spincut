import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:spincut/capture/aspect_preset.dart';

void main() {
  group('AspectPreset.outputSize', () {
    test('vertical 9:16 fills the long edge at 1080x1920', () {
      const preset = AspectPreset(id: 'v', label: '9:16', width: 9, height: 16);
      expect(preset.outputSize, const Size(1080, 1920));
    });

    test('square is 1920x1920', () {
      const preset = AspectPreset(id: 's', label: '1:1', width: 1, height: 1);
      expect(preset.outputSize, const Size(1920, 1920));
    });

    test('landscape 16:9 keeps the long edge horizontal', () {
      const preset = AspectPreset(id: 'h', label: '16:9', width: 16, height: 9);
      expect(preset.outputSize, const Size(1920, 1080));
    });

    test('4:5 derives an even short edge from the 1920 long edge', () {
      const preset = AspectPreset(id: 'p', label: '4:5', width: 4, height: 5);
      final size = preset.outputSize!;
      expect(size.height, 1920);
      expect(size.width % 2, 0, reason: 'libx264 rejects odd dimensions');
      expect(size.height % 2, 0);
    });

    test('FREE records without forcing an output size', () {
      expect(AspectPreset.free.crops, isFalse);
      expect(AspectPreset.free.outputSize, isNull);
    });
  });

  test('every picker entry has a unique id', () {
    final ids = AspectPreset.all.map((preset) => preset.id).toList();
    expect(ids.toSet().length, ids.length);
  });
}
