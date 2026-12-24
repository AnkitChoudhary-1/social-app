import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/gestures.dart';
import '../../core/social_api.dart';
import 'profile_screen.dart';
import 'zino_colors.dart';

final RegExp _tokenPattern = RegExp(r'([@#][A-Za-z0-9_]{1,30})');

/// Builds inline [InlineSpan]s where `@mentions` open user profiles and
/// `#hashtags` are highlighted in Zino coral.
List<InlineSpan> buildSocialTextSpans(
  BuildContext context,
  String text, {
  required TextStyle baseStyle,
  required SocialApi api,
  required VoidCallback onSessionExpired,
  ValueChanged<String>? onHashtagTap,
}) {
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final match in _tokenPattern.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(TextSpan(
        text: text.substring(cursor, match.start),
        style: baseStyle,
      ));
    }
    final token = match.group(0)!;
    final isMention = token.startsWith('@');
    final value = token.substring(1);
    spans.add(TextSpan(
      text: token,
      style: baseStyle.copyWith(
        color: ZinoPalette.coral,
        fontWeight: FontWeight.w600,
      ),
      recognizer: TapGestureRecognizer()
        ..onTap = () {
          if (isMention) {
            Navigator.of(context).push(
              CupertinoPageRoute(
                builder: (_) => ProfileScreen(
                  api: api,
                  username: value,
                  onSessionExpired: onSessionExpired,
                ),
              ),
            );
          } else {
            onHashtagTap?.call(value);
          }
        },
    ));
    cursor = match.end;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor), style: baseStyle));
  }
  return spans;
}
