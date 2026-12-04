import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../edit_plan/effects.dart';
import '../theme/spin_theme.dart';

/// A lightweight animated diagram of the selected pass sequence.
///
/// It previews direction and relative speed without decoding a video, so the
/// effect picker stays responsive even before a source clip has been probed.
class MotionPreview extends StatefulWidget {
  const MotionPreview({super.key, required this.option});

  final EffectOption option;

  @override
  State<MotionPreview> createState() => _MotionPreviewState();
}

class _MotionPreviewState extends State<MotionPreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _durationFor(widget.option),
  )..forward();

  @override
  void didUpdateWidget(covariant MotionPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.option != widget.option) {
      _controller.duration = _durationFor(widget.option);
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static Duration _durationFor(EffectOption option) {
    final units = option.passes.fold<double>(
      0,
      (total, pass) => total + _sliceLength(pass) / pass.speedFactor,
    );
    return Duration(milliseconds: (units * 700).clamp(900, 3200).round());
  }

  static double _sliceLength(EffectPass pass) =>
      math.max(pass.sliceEnd - pass.sliceStart, 0.01);

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${widget.option.label} live motion preview',
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => CustomPaint(
          painter: _MotionPainter(
            passes: widget.option.passes,
            progress: _controller.value,
          ),
          size: const Size(double.infinity, 62),
        ),
      ),
    ),
  );
}

class _MotionPainter extends CustomPainter {
  _MotionPainter({required this.passes, required this.progress});

  final List<EffectPass> passes;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (passes.isEmpty || size.width <= 0) return;
    const gap = 7.0;
    final weights = passes
        .map((pass) => _sliceLength(pass) / pass.speedFactor)
        .toList(growable: false);
    final totalWeight = weights.fold<double>(0, (sum, weight) => sum + weight);
    final trackWidth = size.width - gap * (passes.length - 1);
    final centerY = size.height / 2;
    final track = Paint()
      ..color = Colors.white12
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final arrow = Paint()..color = Colors.white38;

    var x = 0.0;
    for (var i = 0; i < passes.length; i++) {
      final width = trackWidth * weights[i] / totalWeight;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, centerY - 13, width, 26),
        const Radius.circular(9),
      );
      canvas.drawRRect(rect, Paint()..color = SpinColors.surfaceAlt);
      canvas.drawLine(
        Offset(x + 9, centerY),
        Offset(x + width - 9, centerY),
        track,
      );
      final direction = passes[i].reverse ? -1.0 : 1.0;
      final tipX = x + width / 2 + direction * 5;
      final path = Path()
        ..moveTo(tipX, centerY)
        ..lineTo(tipX - direction * 7, centerY - 5)
        ..lineTo(tipX - direction * 7, centerY + 5)
        ..close();
      canvas.drawPath(path, arrow);
      x += width + gap;
    }

    var remaining = progress * totalWeight;
    var segmentStart = 0.0;
    for (var i = 0; i < passes.length; i++) {
      final width = trackWidth * weights[i] / totalWeight;
      if (remaining <= weights[i] || i == passes.length - 1) {
        final local = (remaining / weights[i]).clamp(0.0, 1.0);
        final playheadX = passes[i].reverse
            ? segmentStart + width - local * width
            : segmentStart + local * width;
        canvas.drawCircle(
          Offset(playheadX, centerY),
          7,
          Paint()..color = SpinColors.lime,
        );
        canvas.drawCircle(
          Offset(playheadX, centerY),
          12,
          Paint()
            ..color = SpinColors.lime.withValues(alpha: 0.18)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
        return;
      }
      remaining -= weights[i];
      segmentStart += width + gap;
    }
  }

  static double _sliceLength(EffectPass pass) =>
      math.max(pass.sliceEnd - pass.sliceStart, 0.01);

  @override
  bool shouldRepaint(covariant _MotionPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.passes != passes;
}
