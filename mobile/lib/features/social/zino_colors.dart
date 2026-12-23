import 'package:cupertino_ui/cupertino_ui.dart';
import '../auth/zino_logo.dart';

/// Zino feed design tokens matching `zino-feed-prototype.html`.
///
/// Uses calm warm neutrals in light mode and deep plum in dark mode,
/// reserving brand coral sparingly (~10%) for primary accents.
final class ZinoPalette {
  const ZinoPalette._({
    required this.isDark,
    required this.phoneBg,
    required this.surface,
    required this.surfaceSubtle,
    required this.border,
    required this.text,
    required this.textMuted,
    required this.tabBar,
  });

  static const Color coral = Color(0xFFDC3054);
  static const Color ink = Color(0xFF181224);
  static const Color amber = Color(0xFFFFB830);

  final bool isDark;
  final Color phoneBg;
  final Color surface;
  final Color surfaceSubtle;
  final Color border;
  final Color text;
  final Color textMuted;
  final Color tabBar;

  static const ZinoPalette light = ZinoPalette._(
    isDark: false,
    phoneBg: Color(0xFFFAF7F8),
    surface: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xFFF2ECEE),
    border: Color(0xFFEAE0E4),
    text: Color(0xFF181224),
    textMuted: Color(0xFF6C607E),
    tabBar: Color(0xF0FFFFFF),
  );

  static const ZinoPalette dark = ZinoPalette._(
    isDark: true,
    phoneBg: Color(0xFF000000),
    surface: Color(0xFF1C1C1E),
    surfaceSubtle: Color(0xFF2C2C2E),
    border: Color(0xFF38383A),
    text: Color(0xFFFFFFFF),
    textMuted: Color(0xFF98989D),
    tabBar: Color(0xF01C1C1E),
  );

  static ZinoPalette of(BuildContext context) {
    return CupertinoTheme.brightnessOf(context) == Brightness.dark
        ? dark
        : light;
  }
}

/// Compact coral Zino speech-bubble mark for screen headers.
class ZinoMark extends StatelessWidget {
  const ZinoMark({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: const CustomPaint(painter: _ZinoMarkPainter()),
    );
  }
}

class _ZinoMarkPainter extends CustomPainter {
  const _ZinoMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 256.0;
    canvas.save();
    canvas.scale(s, s);
    final eye = Path()
      ..addOval(Rect.fromCircle(center: const Offset(82, 107), radius: 21));
    final withEye =
        Path.combine(PathOperation.difference, ZinoLogoPaths.bubble, eye);
    final withWink = Path.combine(
        PathOperation.difference, withEye, ZinoLogoPaths.rightWink);
    canvas.drawPath(withWink, Paint()..color = ZinoPalette.coral);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
