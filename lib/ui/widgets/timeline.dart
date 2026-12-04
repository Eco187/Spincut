import 'package:flutter/material.dart';

import '../theme/spin_theme.dart';

/// Horizontal trim strip: drag either edge to set the selection, tap anywhere
/// else to scrub the preview inside it.
class Timeline extends StatelessWidget {
  const Timeline({
    super.key,
    required this.durationMs,
    required this.startMs,
    required this.endMs,
    required this.positionMs,
    required this.onChanged,
    required this.onScrub,
    this.onDragEnd,
  });

  final int durationMs;
  final int startMs;
  final int endMs;
  final int positionMs;
  final void Function(double startFraction, double endFraction) onChanged;
  final void Function(int milliseconds) onScrub;

  /// Fires when a trim handle is released, so the caller can treat one drag as
  /// a single edit instead of reacting to every intermediate selection.
  final VoidCallback? onDragEnd;

  static const double _height = 76;
  static const double _handleWidth = 22;

  /// Touch target width for a trim edge — wider than the visible bar.
  static const double _grabWidth = 44;

  /// The strip starts a full half-grab in from each side. A handle's grab area
  /// always overhangs its bar by that much, and a stack only hit-tests inside
  /// its own bounds: at fraction 0 the left handle would otherwise lose the
  /// outer half of its target, and tapping the very start of the clip — the
  /// common case, since the default selection is the whole clip — would miss.
  static const EdgeInsets _insets = EdgeInsets.fromLTRB(
    _grabWidth / 2,
    10,
    _grabWidth / 2,
    10,
  );

  double get _start => durationMs <= 0 ? 0 : startMs / durationMs;
  double get _end => durationMs <= 0 ? 1 : endMs / durationMs;
  double get _position => durationMs <= 0 ? 0 : positionMs / durationMs;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _height,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, outer) {
          final width = outer.maxWidth - _insets.horizontal;
          final left = _insets.left + _start * width;
          final right = _insets.left + _end * width;

          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: _insets.left,
                top: _insets.top,
                bottom: _insets.bottom,
                right: _insets.right,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (event) {
                    final fraction = width <= 0
                        ? 0.0
                        : (event.localPosition.dx / width).clamp(0.0, 1.0);
                    onScrub((fraction * durationMs).round());
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: ColoredBox(
                      color: SpinColors.surfaceAlt,
                      child: CustomPaint(painter: _TicksPainter()),
                    ),
                  ),
                ),
              ),
              // Dim everything outside the selection.
              Positioned(
                left: _insets.left,
                top: _insets.top,
                bottom: _insets.bottom,
                width: left - _insets.left,
                child: const _Dim(),
              ),
              Positioned(
                left: _insets.left,
                top: _insets.top,
                bottom: _insets.bottom,
                width: outer.maxWidth - _insets.right - right,
                child: const _Dim(),
              ),
              // After the playhead, so the handles win every hit test they
              // overlap: their grab area is wider than the bar itself.
              Positioned(
                left: _insets.left + (_position * width).clamp(0.0, width - 2),
                top: _insets.top,
                bottom: _insets.bottom,
                child: const IgnorePointer(
                  // The playhead marks time; it is never a touch target. Without
                  // this it sits on top of the strip and steals taps from the
                  // trim edge it is resting against.
                  child: SizedBox(
                    width: 2,
                    child: ColoredBox(color: Colors.white),
                  ),
                ),
              ),
              Positioned(
                left: left - _grabWidth / 2,
                top: _insets.top,
                bottom: _insets.bottom,
                child: _HandleDragger(
                  onEnd: onDragEnd,
                  // Accumulating deltas from the edge's own fraction makes the
                  // grab point irrelevant: grabbing the middle of a wide handle
                  // must not jump the selection by half its width.
                  onDrag: (dx) =>
                      onChanged((_start + dx / width).clamp(0.0, _end), _end),
                ),
              ),
              Positioned(
                left: right - _grabWidth / 2,
                top: _insets.top,
                bottom: _insets.bottom,
                child: _HandleDragger(
                  onEnd: onDragEnd,
                  onDrag: (dx) =>
                      onChanged(_start, (_end + dx / width).clamp(_start, 1.0)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A trim edge with a generous grab area: the handle plus a margin, so the
/// touch target stays usable on a phone even though the bar is thin.
class _HandleDragger extends StatelessWidget {
  const _HandleDragger({required this.onDrag, this.onEnd});

  /// Called with the horizontal distance travelled since the previous update.
  final void Function(double deltaOnStrip) onDrag;
  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (event) => onDrag(event.delta.dx),
      onHorizontalDragEnd: (_) => onEnd?.call(),
      onHorizontalDragCancel: () => onEnd?.call(),
      child: SizedBox(
        width: Timeline._grabWidth,
        // Transparent but real: a purely empty box is skipped by the hit test,
        // which would leave only the 22px bar itself grabbable.
        child: ColoredBox(
          color: Colors.transparent,
          child: Center(
            child: Container(
              width: Timeline._handleWidth,
              decoration: BoxDecoration(
                color: SpinColors.lime,
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Center(
                child: Icon(
                  Icons.drag_indicator_rounded,
                  size: 14,
                  color: SpinColors.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Dim extends StatelessWidget {
  const _Dim();

  // A ColoredBox, not Container(color:): the latter is a DecoratedBox whose
  // background paints outside its own bounds. The leading dim has zero width at
  // the clip start, and that bleed would cover the first handle while claiming
  // no pixels to the hit test — leaving the head of the clip untrimmable.
  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: ColoredBox(color: Colors.black.withValues(alpha: 0.55)),
  );
}

/// Faint second marks so the strip reads as time rather than an empty bar.
class _TicksPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.10)
      ..strokeWidth = 1;
    const spacing = 12.0;
    for (var x = spacing; x < size.width; x += spacing) {
      final tall = (x / spacing) % 5 == 0;
      canvas.drawLine(
        Offset(x, tall ? size.height * 0.35 : size.height * 0.6),
        Offset(x, size.height * 0.9),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TicksPainter oldDelegate) => false;
}
