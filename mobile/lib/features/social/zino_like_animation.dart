import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import '../auth/zino_logo.dart';

const Color zinoCoral = Color(0xFFDC3054);
const Color zinoAmber = Color(0xFFFFB830);

/// Launches the Zino double-tap like animation in [overlay]:
/// 1. White/amber tap ring + spark burst at [getStart]
/// 2. White Zino speech bubble (coral eyes) pops and double-winks at [getStart]
/// 3. Bubble swaps to coral (white eyes) and arcs along a quadratic Bézier
///    curve to [getEnd] (both endpoints recomputed per frame during scrolling)
/// 4. Coral/amber burst at [getEnd] and calls [onArrive]
void launchZinoLikeAnimation({
  required OverlayState overlay,
  required bool reduceMotion,
  required Offset Function() getStart,
  required Offset Function() getEnd,
  required VoidCallback onArrive,
}) {
  if (reduceMotion) {
    onArrive();
    return;
  }

  _insertTapBurst(
    overlay: overlay,
    getCenter: getStart,
    colorA: const Color(0xFFFFFFFF),
    colorB: zinoAmber,
    sparkCount: 6,
  );

  late OverlayEntry flyEntry;
  flyEntry = OverlayEntry(
    builder: (_) => _ZinoFlyingBubbleOverlay(
      getStart: getStart,
      getEnd: getEnd,
      popMs: 230,
      flyMs: 430,
      baseSize: 76,
      swapToCoralOnFly: true,
      arcXFactor: 0.15,
      arcYFactor: 0.28,
      arcYMin: 45,
      popStartRotationDeg: -8,
      flyTiltDeg: 10,
      endScaleDelta: 0.73,
      fadeStart: 0.82,
      onArrive: () {
        flyEntry.remove();
        _insertTapBurst(
          overlay: overlay,
          getCenter: getEnd,
          colorA: zinoCoral,
          colorB: zinoAmber,
          sparkCount: 7,
        );
        onArrive();
      },
    ),
  );
  overlay.insert(flyEntry);
}

/// Launches a crisp coral/amber burst around the bookmark icon when saving.
void launchZinoSaveBurst({
  required OverlayState overlay,
  required bool reduceMotion,
  required Offset Function() getCenter,
}) {
  if (reduceMotion) return;
  _insertTapBurst(
    overlay: overlay,
    getCenter: getCenter,
    colorA: zinoCoral,
    colorB: zinoAmber,
    sparkCount: 6,
  );
}

/// Launches the Zino save/bookmark flying animation from [getStart] to [getEnd].
void launchZinoSaveAnimation({
  required OverlayState overlay,
  required bool reduceMotion,
  required Offset Function() getStart,
  required Offset Function() getEnd,
  required VoidCallback onArrive,
}) {
  if (reduceMotion) {
    onArrive();
    return;
  }

  _insertTapBurst(
    overlay: overlay,
    getCenter: getStart,
    colorA: zinoAmber,
    colorB: zinoCoral,
    sparkCount: 6,
  );

  late OverlayEntry flyEntry;
  flyEntry = OverlayEntry(
    builder: (_) => _ZinoFlyingBubbleOverlay(
      getStart: getStart,
      getEnd: getEnd,
      popMs: 220,
      flyMs: 430,
      baseSize: 74,
      swapToCoralOnFly: false,
      arcXFactor: 0.22,
      arcYFactor: 0.24,
      arcYMin: 40,
      popStartRotationDeg: 6,
      flyTiltDeg: -8,
      endScaleDelta: 0.75,
      fadeStart: 0.84,
      onArrive: () {
        flyEntry.remove();
        _insertTapBurst(
          overlay: overlay,
          getCenter: getEnd,
          colorA: zinoCoral,
          colorB: zinoAmber,
          sparkCount: 6,
        );
        onArrive();
      },
    ),
  );
  overlay.insert(flyEntry);
}

void _insertTapBurst({
  required OverlayState overlay,
  required Offset Function() getCenter,
  required Color colorA,
  required Color colorB,
  required int sparkCount,
}) {
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _TapBurstOverlay(
      getCenter: getCenter,
      colorA: colorA,
      colorB: colorB,
      sparkCount: sparkCount,
      onComplete: () => entry.remove(),
    ),
  );
  overlay.insert(entry);
}

double _easeOutBack(double t) {
  const c1 = 1.70158;
  const c3 = c1 + 1;
  return 1 + c3 * math.pow(t - 1, 3).toDouble() + c1 * math.pow(t - 1, 2).toDouble();
}

double _easeInOutCubic(double t) {
  return t < 0.5
      ? 4 * t * t * t
      : 1 - math.pow(-2 * t + 2, 3).toDouble() / 2;
}

class _ZinoFlyingBubbleOverlay extends StatefulWidget {
  const _ZinoFlyingBubbleOverlay({
    required this.getStart,
    required this.getEnd,
    required this.popMs,
    required this.flyMs,
    required this.baseSize,
    required this.swapToCoralOnFly,
    required this.arcXFactor,
    required this.arcYFactor,
    required this.arcYMin,
    required this.popStartRotationDeg,
    required this.flyTiltDeg,
    required this.endScaleDelta,
    required this.fadeStart,
    required this.onArrive,
  });

  final Offset Function() getStart;
  final Offset Function() getEnd;
  final double popMs;
  final double flyMs;
  final double baseSize;
  final bool swapToCoralOnFly;
  final double arcXFactor;
  final double arcYFactor;
  final double arcYMin;
  final double popStartRotationDeg;
  final double flyTiltDeg;
  final double endScaleDelta;
  final double fadeStart;
  final VoidCallback onArrive;

  @override
  State<_ZinoFlyingBubbleOverlay> createState() =>
      _ZinoFlyingBubbleOverlayState();
}

class _ZinoFlyingBubbleOverlayState extends State<_ZinoFlyingBubbleOverlay>
    with SingleTickerProviderStateMixin {
  double get _totalMs => widget.popMs + widget.flyMs;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _totalMs.round()),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onArrive();
    });

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final popMs = widget.popMs;
    final flyMs = widget.flyMs;
    final baseSize = widget.baseSize;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final elapsed = _controller.value * _totalMs;
          final start = widget.getStart();
          final end = widget.getEnd();

          final Offset pos;
          final double scale;
          final double rotateRad;
          final double opacity;
          final bool leftWink;
          final bool coralBubble;

          if (elapsed < popMs) {
            final p = elapsed / popMs;
            pos = start;
            scale = 0.35 + 0.72 * _easeOutBack(p);
            rotateRad = (widget.popStartRotationDeg * (1 - p)) * math.pi / 180;
            opacity = 1.0;
            // Quick wink on the left eye during the pop.
            final winkStart = popMs * (widget.swapToCoralOnFly ? 0.38 : 0.36);
            leftWink = elapsed > winkStart && elapsed < winkStart + 130;
            coralBubble = !widget.swapToCoralOnFly;
          } else {
            final t = _easeInOutCubic(((elapsed - popMs) / flyMs).clamp(0, 1));
            final inv = 1 - t;
            final midX =
                (start.dx + end.dx) / 2 + (end.dx - start.dx) * widget.arcXFactor;
            final midY = math.min(start.dy, end.dy) -
                math.max(widget.arcYMin,
                    (end.dy - start.dy).abs() * widget.arcYFactor);
            pos = Offset(
              inv * inv * start.dx + 2 * inv * t * midX + t * t * end.dx,
              inv * inv * start.dy + 2 * inv * t * midY + t * t * end.dy,
            );
            scale = 1.07 - widget.endScaleDelta * t;
            rotateRad = (widget.flyTiltDeg * math.sin(t * math.pi)) * math.pi / 180;
            opacity = t > widget.fadeStart
                ? (1 - (t - widget.fadeStart) / (1 - widget.fadeStart)).clamp(0, 1)
                : 1.0;
            leftWink = false;
            coralBubble = true;
          }

          return Stack(
            children: [
              Positioned(
                left: pos.dx - baseSize / 2,
                top: pos.dy - baseSize / 2,
                width: baseSize,
                height: baseSize,
                child: Opacity(
                  opacity: opacity,
                  child: Transform.rotate(
                    angle: rotateRad,
                    child: Transform.scale(
                      scale: scale,
                      child: CustomPaint(
                        painter: _ZinoBubbleMarkPainter(
                          bubbleColor:
                              coralBubble ? zinoCoral : const Color(0xFFFFFFFF),
                          eyeColor:
                              coralBubble ? const Color(0xFFFFFFFF) : zinoCoral,
                          leftWink: leftWink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ZinoBubbleMarkPainter extends CustomPainter {
  const _ZinoBubbleMarkPainter({
    required this.bubbleColor,
    required this.eyeColor,
    required this.leftWink,
  });

  final Color bubbleColor;
  final Color eyeColor;
  final bool leftWink;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 256.0;
    canvas.save();
    canvas.scale(s, s);

    canvas.drawShadow(ZinoLogoPaths.bubble, const Color(0x40181224), 16, false);
    canvas.drawPath(ZinoLogoPaths.bubble, Paint()..color = bubbleColor);

    final eyePaint = Paint()..color = eyeColor;
    if (leftWink) {
      canvas.drawPath(ZinoLogoPaths.leftWink, eyePaint);
    } else {
      canvas.drawCircle(const Offset(82, 107), 21, eyePaint);
    }
    canvas.drawPath(ZinoLogoPaths.rightWink, eyePaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ZinoBubbleMarkPainter oldDelegate) =>
      oldDelegate.bubbleColor != bubbleColor ||
      oldDelegate.eyeColor != eyeColor ||
      oldDelegate.leftWink != leftWink;
}

class _SparkSpec {
  const _SparkSpec({
    required this.dx,
    required this.dy,
    required this.radius,
    required this.isPrimary,
  });

  final double dx;
  final double dy;
  final double radius;
  final bool isPrimary;
}

class _TapBurstOverlay extends StatefulWidget {
  const _TapBurstOverlay({
    required this.getCenter,
    required this.colorA,
    required this.colorB,
    required this.sparkCount,
    required this.onComplete,
  });

  final Offset Function() getCenter;
  final Color colorA;
  final Color colorB;
  final int sparkCount;
  final VoidCallback onComplete;

  @override
  State<_TapBurstOverlay> createState() => _TapBurstOverlayState();
}

class _TapBurstOverlayState extends State<_TapBurstOverlay>
    with SingleTickerProviderStateMixin {
  static const double _size = 96;

  late final List<_SparkSpec> _sparks;
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onComplete();
    });

  @override
  void initState() {
    super.initState();
    final rng = math.Random();
    _sparks = List.generate(widget.sparkCount, (i) {
      final angle =
          (math.pi * 2 * i) / widget.sparkCount + (rng.nextDouble() - 0.5) * 0.3;
      final dist = 22 + rng.nextDouble() * 14;
      return _SparkSpec(
        dx: math.cos(angle) * dist,
        dy: math.sin(angle) * dist,
        radius: i.isEven ? 3.5 : 2.5,
        isPrimary: i.isEven,
      );
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final center = widget.getCenter();
          return Stack(
            children: [
              Positioned(
                left: center.dx - _size / 2,
                top: center.dy - _size / 2,
                width: _size,
                height: _size,
                child: CustomPaint(
                  painter: _TapBurstPainter(
                    progress: _controller.value,
                    colorA: widget.colorA,
                    colorB: widget.colorB,
                    sparks: _sparks,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TapBurstPainter extends CustomPainter {
  const _TapBurstPainter({
    required this.progress,
    required this.colorA,
    required this.colorB,
    required this.sparks,
  });

  final double progress;
  final Color colorA;
  final Color colorB;
  final List<_SparkSpec> sparks;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.clamp(0.0, 1.0);
    final e = 1.0 - math.pow(1.0 - t, 3).toDouble();
    final center = Offset(size.width / 2, size.height / 2);

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = colorA.withValues(alpha: (0.7 * (1 - t)).clamp(0, 1));
    canvas.drawCircle(center, 8 + 26 * e, ringPaint);

    final fade = (1 - t).clamp(0.0, 1.0);
    for (final s in sparks) {
      final paint = Paint()
        ..color = (s.isPrimary ? colorA : colorB).withValues(alpha: fade);
      canvas.drawCircle(
        Offset(center.dx + s.dx * e, center.dy + s.dy * e),
        s.radius,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TapBurstPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
