import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/spin_theme.dart';

/// The coloured glow and confetti behind the home screen.
///
/// Static on purpose: a booth screen sits on for hours, and a perpetual
/// animation there costs battery for no extra information. The celebration
/// comes from the light and the colour, not from motion.
class CelebrationBackdrop extends StatelessWidget {
  const CelebrationBackdrop({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const ColoredBox(color: SpinColors.ink),
      const IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(painter: _CelebrationPainter()),
        ),
      ),
      ?child,
    ],
  );
}

class _CelebrationPainter extends CustomPainter {
  const _CelebrationPainter();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    // Three soft washes: periwinkle above, coral to the right, lime pooled at
    // the bottom. They are wide and weak so the UI stays readable on top.
    _wash(
      canvas,
      size,
      Offset(size.width * 0.12, size.height * 0.08),
      size.width * 0.9,
      SpinColors.mint.withValues(alpha: 0.24),
    );
    _wash(
      canvas,
      size,
      Offset(size.width * 0.95, size.height * 0.35),
      size.width * 0.8,
      SpinColors.coral.withValues(alpha: 0.16),
    );
    _wash(
      canvas,
      size,
      Offset(size.width * 0.5, size.height * 1.02),
      size.width * 1.1,
      SpinColors.lime.withValues(alpha: 0.14),
    );

    // Deterministic confetti: the same specks every rebuild, so the screen does
    // not shimmer when state changes.
    final random = math.Random(7);
    final palette = [
      SpinColors.lime,
      SpinColors.mint,
      SpinColors.spark,
      SpinColors.coral,
      SpinColors.emerald,
    ];
    for (var i = 0; i < 46; i++) {
      final x = random.nextDouble() * size.width;
      final y = random.nextDouble() * size.height;
      final radius = 1.2 + random.nextDouble() * 2.4;
      final color = palette[random.nextInt(palette.length)].withValues(
        alpha: 0.16 + random.nextDouble() * 0.22,
      );
      final paint = Paint()..color = color;
      if (random.nextBool()) {
        canvas.drawCircle(Offset(x, y), radius, paint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(x, y),
              width: radius * 3.4,
              height: radius * 1.2,
            ),
            const Radius.circular(1.4),
          ),
          paint,
        );
      }
    }
  }

  static void _wash(
    Canvas canvas,
    Size size,
    Offset center,
    double radius,
    Color color,
  ) {
    final paint = Paint()
      ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)])
          .createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _CelebrationPainter oldDelegate) => false;
}
