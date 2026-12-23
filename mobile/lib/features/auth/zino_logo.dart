import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/widgets.dart';

enum ZinoLogoState { idle, loading, privacy }

enum ZinoLogoSurface { light, dark, coral }

/// Native Flutter port of `zino-logo-interactive.html`.
///
/// Supports:
/// - `idle`: left eye open, right eye winking, natural blink every 4.2s
/// - `loading`: breathing motion + ping-pong wink every 550ms
/// - `privacy`: both eyes closed (for password / secret code input)
/// - Pointer hover/drag eye tracking
/// - Tap squish-wink bounce with expanding pulse ring
class ZinoLogo extends StatefulWidget {
  const ZinoLogo({
    super.key,
    this.size = 92,
    this.state = ZinoLogoState.idle,
    this.surface = ZinoLogoSurface.coral,
    this.semanticLabel = 'Zino logo',
  });

  final double size;
  final ZinoLogoState state;
  final ZinoLogoSurface surface;
  final String semanticLabel;

  @override
  State<ZinoLogo> createState() => _ZinoLogoState();
}

class _ZinoLogoState extends State<ZinoLogo> with TickerProviderStateMixin {
  Timer? _blinkTimer;
  Timer? _blinkRestoreTimer;
  Timer? _loadingTimer;
  Timer? _tapRestoreTimer;

  late final AnimationController _breathCtrl;
  late final AnimationController _eyeFadeCtrl;
  late final AnimationController _eyeOffsetCtrl;
  late final AnimationController _ringCtrl;

  bool _leftWink = false;
  bool _rightWink = true;
  bool _targetLeftWink = false;
  bool _targetRightWink = true;
  double _prevLeftOpacity = 0;
  double _prevRightOpacity = 1;

  bool _isHovered = false;
  bool _isSquished = false;
  bool _pingPong = false;
  bool _initialized = false;
  bool _reduceMotion = false;

  Offset _eyeTarget = Offset.zero;
  Offset _eyeStart = Offset.zero;

  @override
  void initState() {
    super.initState();
    _breathCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _eyeFadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
      value: 1,
    );
    _eyeOffsetCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
      value: 1,
    );
    _ringCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextReduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final changed = nextReduce != _reduceMotion;
    _reduceMotion = nextReduce;
    if (!_initialized) {
      _initialized = true;
      _syncState(initial: true);
    } else if (changed) {
      _syncState();
    }
  }

  @override
  void didUpdateWidget(covariant ZinoLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      _syncState();
    }
  }

  @override
  void dispose() {
    _cancelTimers();
    _breathCtrl.dispose();
    _eyeFadeCtrl.dispose();
    _eyeOffsetCtrl.dispose();
    _ringCtrl.dispose();
    super.dispose();
  }

  void _cancelTimers() {
    _blinkTimer?.cancel();
    _blinkTimer = null;
    _blinkRestoreTimer?.cancel();
    _blinkRestoreTimer = null;
    _loadingTimer?.cancel();
    _loadingTimer = null;
    _tapRestoreTimer?.cancel();
    _tapRestoreTimer = null;
  }

  double get _currentLeftWinkOpacity {
    final t = _eyeFadeCtrl.value;
    final target = _targetLeftWink ? 1.0 : 0.0;
    return _prevLeftOpacity + (target - _prevLeftOpacity) * t;
  }

  double get _currentRightWinkOpacity {
    final t = _eyeFadeCtrl.value;
    final target = _targetRightWink ? 1.0 : 0.0;
    return _prevRightOpacity + (target - _prevRightOpacity) * t;
  }

  Offset get _currentEyeOffset {
    final t = Curves.easeOut.transform(_eyeOffsetCtrl.value);
    return Offset.lerp(_eyeStart, _eyeTarget, t) ?? Offset.zero;
  }

  void _setEyes(bool leftWink, bool rightWink, {bool instant = false}) {
    if (_leftWink == leftWink && _rightWink == rightWink && !instant) return;
    _prevLeftOpacity = _currentLeftWinkOpacity;
    _prevRightOpacity = _currentRightWinkOpacity;
    _leftWink = leftWink;
    _rightWink = rightWink;
    _targetLeftWink = leftWink;
    _targetRightWink = rightWink;

    if (instant || _reduceMotion) {
      _prevLeftOpacity = leftWink ? 1.0 : 0.0;
      _prevRightOpacity = rightWink ? 1.0 : 0.0;
      _eyeFadeCtrl.value = 1;
    } else {
      _eyeFadeCtrl.forward(from: 0);
    }
  }

  void _setEyeTarget(Offset next) {
    _eyeStart = _currentEyeOffset;
    _eyeTarget = next;
    if (_reduceMotion) {
      _eyeOffsetCtrl.value = 1;
    } else {
      _eyeOffsetCtrl.forward(from: 0);
    }
  }

  void _syncState({bool initial = false}) {
    _cancelTimers();
    _breathCtrl.stop();

    switch (widget.state) {
      case ZinoLogoState.privacy:
        _breathCtrl.value = 0;
        _setEyes(true, true, instant: initial);
      case ZinoLogoState.loading:
        _pingPong = false;
        _setEyes(false, true, instant: initial);
        if (!_reduceMotion) {
          _breathCtrl.repeat(reverse: true);
        }
        _loadingTimer = Timer.periodic(
          const Duration(milliseconds: 550),
          (_) {
            if (!mounted || widget.state != ZinoLogoState.loading) return;
            _pingPong = !_pingPong;
            _setEyes(_pingPong, !_pingPong);
          },
        );
      case ZinoLogoState.idle:
        _breathCtrl.value = 0;
        _setEyes(false, true, instant: initial);
        _blinkTimer = Timer.periodic(
          const Duration(milliseconds: 4200),
          (_) {
            if (!mounted || widget.state != ZinoLogoState.idle || _isSquished) {
              return;
            }
            _setEyes(true, true);
            _blinkRestoreTimer?.cancel();
            _blinkRestoreTimer = Timer(const Duration(milliseconds: 150), () {
              if (!mounted ||
                  widget.state != ZinoLogoState.idle ||
                  _isSquished) {
                return;
              }
              _setEyes(false, true);
            });
          },
        );
    }
  }

  void _triggerTap() {
    setState(() => _isSquished = true);
    _setEyes(true, true);
    if (!_reduceMotion) {
      _ringCtrl.forward(from: 0);
    }

    _tapRestoreTimer?.cancel();
    _tapRestoreTimer = Timer(const Duration(milliseconds: 160), () {
      if (!mounted) return;
      setState(() => _isSquished = false);
      if (widget.state == ZinoLogoState.privacy) {
        _setEyes(true, true);
      } else if (widget.state == ZinoLogoState.loading) {
        _setEyes(_pingPong, !_pingPong);
      } else {
        _setEyes(false, true);
      }
    });
  }

  void _trackPointer(Offset localPosition) {
    final s = widget.size;
    if (s <= 0) return;
    final nx = ((localPosition.dx / s) - 0.5) * 2;
    final ny = ((localPosition.dy / s) - 0.5) * 2;
    _setEyeTarget(Offset(
      nx.clamp(-1.0, 1.0) * 5.5,
      ny.clamp(-1.0, 1.0) * 4.0,
    ));
  }

  void _resetPointer() {
    setState(() {
      _isHovered = false;
      _isSquished = false;
    });
    _setEyeTarget(Offset.zero);
  }

  Color get _bubbleColor => switch (widget.surface) {
        ZinoLogoSurface.coral => const Color(0xFFFFFFFF),
        ZinoLogoSurface.dark => const Color(0xFFDC3054),
        ZinoLogoSurface.light => const Color(0xFFDC3054),
      };

  Color get _eyeColor => switch (widget.surface) {
        ZinoLogoSurface.coral => const Color(0xFFDC3054),
        ZinoLogoSurface.dark => const Color(0xFF000000),
        ZinoLogoSurface.light => const Color(0xFFFFF6F7),
      };

  Color get _ringColor => switch (widget.surface) {
        ZinoLogoSurface.coral => const Color(0xFFFFFFFF),
        ZinoLogoSurface.dark => const Color(0xFFDC3054),
        ZinoLogoSurface.light => const Color(0xFFDC3054),
      };

  @override
  Widget build(BuildContext context) {
    final scaleFactor = widget.size / 256.0;
    final pivot = Alignment(
      (54 / 256) * 2 - 1,
      (214 / 256) * 2 - 1,
    );

    final Matrix4 interactionTransform;
    if (_isSquished) {
      interactionTransform = Matrix4.identity()
        ..translateByDouble(0.0, 4.0 * scaleFactor, 0.0, 1.0)
        ..scaleByDouble(1.09, 0.91, 1.0, 1.0);
    } else if (_isHovered) {
      interactionTransform = Matrix4.identity()
        ..translateByDouble(0.0, -5.0 * scaleFactor, 0.0, 1.0)
        ..rotateZ(-3 * math.pi / 180)
        ..scaleByDouble(1.04, 1.04, 1.0, 1.0);
    } else {
      interactionTransform = Matrix4.identity();
    }

    return Semantics(
      image: true,
      label: widget.semanticLabel,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onHover: (e) => _trackPointer(e.localPosition),
        onExit: (_) => _resetPointer(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (e) {
            _trackPointer(e.localPosition);
            _triggerTap();
          },
          onPanUpdate: (e) => _trackPointer(e.localPosition),
          onPanEnd: (_) => _setEyeTarget(Offset.zero),
          onPanCancel: () => _setEyeTarget(Offset.zero),
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: AnimatedContainer(
              duration: Duration(
                milliseconds: _reduceMotion ? 0 : (_isSquished ? 100 : 280),
              ),
              curve: _isSquished
                  ? Curves.easeOut
                  : const Cubic(0.34, 1.56, 0.64, 1.0),
              transformAlignment: pivot,
              transform: interactionTransform,
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  _breathCtrl,
                  _eyeFadeCtrl,
                  _eyeOffsetCtrl,
                  _ringCtrl,
                ]),
                builder: (context, _) {
                  final breathT = Curves.easeInOut.transform(_breathCtrl.value);
                  final breathDy =
                      widget.state == ZinoLogoState.loading ? -5.0 * breathT : 0.0;
                  final breathAngle = widget.state == ZinoLogoState.loading
                      ? (-2.0 * math.pi / 180) * breathT
                      : 0.0;

                  return CustomPaint(
                    painter: _ZinoLogoPainter(
                      bubbleColor: _bubbleColor,
                      eyeColor: _eyeColor,
                      ringColor: _ringColor,
                      leftWinkOpacity: _currentLeftWinkOpacity,
                      rightWinkOpacity: _currentRightWinkOpacity,
                      eyeOffset: _currentEyeOffset,
                      breathDy: breathDy,
                      breathAngle: breathAngle,
                      ringProgress: _ringCtrl.isAnimating
                          ? Curves.easeOut.transform(_ringCtrl.value)
                          : null,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared vector paths for the Zino speech-bubble mark (256×256 viewBox).
abstract final class ZinoLogoPaths {
  static final Path bubble = Path()
    ..moveTo(94, 26)
    ..lineTo(162, 26)
    ..arcToPoint(const Offset(234, 98),
        radius: const Radius.circular(72), clockwise: true)
    ..lineTo(234, 124)
    ..arcToPoint(const Offset(162, 196),
        radius: const Radius.circular(72), clockwise: true)
    ..lineTo(112, 196)
    ..cubicTo(88, 196, 72, 210, 48, 221)
    ..cubicTo(40, 225, 32, 220, 34, 211)
    ..cubicTo(39, 190, 22, 170, 22, 126)
    ..lineTo(22, 98)
    ..arcToPoint(const Offset(94, 26),
        radius: const Radius.circular(72), clockwise: true)
    ..close();

  static final Path leftWink = Path()
    ..moveTo(46.06, 109.25)
    ..arcToPoint(const Offset(117.94, 109.25),
        radius: const Radius.circular(41.5), clockwise: true)
    ..arcToPoint(const Offset(98.02, 120.75),
        radius: const Radius.circular(11.5), clockwise: true)
    ..arcToPoint(const Offset(65.98, 120.75),
        radius: const Radius.circular(18.5), clockwise: false)
    ..arcToPoint(const Offset(46.06, 109.25),
        radius: const Radius.circular(11.5), clockwise: true)
    ..close();

  static final Path rightWink = Path()
    ..moveTo(123.06, 109.25)
    ..arcToPoint(const Offset(194.94, 109.25),
        radius: const Radius.circular(41.5), clockwise: true)
    ..arcToPoint(const Offset(175.02, 120.75),
        radius: const Radius.circular(11.5), clockwise: true)
    ..arcToPoint(const Offset(142.98, 120.75),
        radius: const Radius.circular(18.5), clockwise: false)
    ..arcToPoint(const Offset(123.06, 109.25),
        radius: const Radius.circular(11.5), clockwise: true)
    ..close();
}

class _ZinoLogoPainter extends CustomPainter {
  _ZinoLogoPainter({
    required this.bubbleColor,
    required this.eyeColor,
    required this.ringColor,
    required this.leftWinkOpacity,
    required this.rightWinkOpacity,
    required this.eyeOffset,
    required this.breathDy,
    required this.breathAngle,
    required this.ringProgress,
  });

  final Color bubbleColor;
  final Color eyeColor;
  final Color ringColor;
  final double leftWinkOpacity;
  final double rightWinkOpacity;
  final Offset eyeOffset;
  final double breathDy;
  final double breathAngle;
  final double? ringProgress;

  static final Path _bubblePath = ZinoLogoPaths.bubble;
  static final Path _leftWinkPath = ZinoLogoPaths.leftWink;
  static final Path _rightWinkPath = ZinoLogoPaths.rightWink;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 256.0;
    canvas.save();
    canvas.scale(s, s);

    // Tap pulse ring behind the bubble.
    final p = ringProgress;
    if (p != null) {
      final ringRadius = 108.0 + (142.0 - 108.0) * p;
      final ringOpacity = (0.45 * (1.0 - p)).clamp(0.0, 1.0);
      final strokeWidth = 6.0 + (1.5 - 6.0) * p;
      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..color = ringColor.withValues(alpha: ringOpacity);
      canvas.drawCircle(const Offset(128, 118), ringRadius, ringPaint);
    }

    // Breathing transform pivoted at bubble tail (54, 214).
    if (breathDy != 0 || breathAngle != 0) {
      canvas.translate(54, 214);
      canvas.rotate(breathAngle);
      canvas.translate(-54, -214 + breathDy);
    }

    // Soft ambient shadow under the speech bubble.
    canvas.drawShadow(_bubblePath, const Color(0x40000000), 14, false);

    // Speech bubble body.
    canvas.drawPath(_bubblePath, Paint()..color = bubbleColor);

    // Eyes group with pointer-tracking offset.
    canvas.save();
    canvas.translate(eyeOffset.dx, eyeOffset.dy);

    final lOpenOpacity = (1.0 - leftWinkOpacity).clamp(0.0, 1.0);
    if (lOpenOpacity > 0.001) {
      canvas.drawCircle(
        const Offset(82, 107),
        21,
        Paint()..color = eyeColor.withValues(alpha: lOpenOpacity),
      );
    }
    if (leftWinkOpacity > 0.001) {
      canvas.drawPath(
        _leftWinkPath,
        Paint()..color = eyeColor.withValues(alpha: leftWinkOpacity),
      );
    }

    if (rightWinkOpacity > 0.001) {
      canvas.drawPath(
        _rightWinkPath,
        Paint()..color = eyeColor.withValues(alpha: rightWinkOpacity),
      );
    }
    final rOpenOpacity = (1.0 - rightWinkOpacity).clamp(0.0, 1.0);
    if (rOpenOpacity > 0.001) {
      canvas.drawCircle(
        const Offset(159, 107),
        21,
        Paint()..color = eyeColor.withValues(alpha: rOpenOpacity),
      );
    }

    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ZinoLogoPainter oldDelegate) {
    return oldDelegate.bubbleColor != bubbleColor ||
        oldDelegate.eyeColor != eyeColor ||
        oldDelegate.ringColor != ringColor ||
        oldDelegate.leftWinkOpacity != leftWinkOpacity ||
        oldDelegate.rightWinkOpacity != rightWinkOpacity ||
        oldDelegate.eyeOffset != eyeOffset ||
        oldDelegate.breathDy != breathDy ||
        oldDelegate.breathAngle != breathAngle ||
        oldDelegate.ringProgress != ringProgress;
  }
}
