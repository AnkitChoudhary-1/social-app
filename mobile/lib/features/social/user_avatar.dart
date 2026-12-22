import 'package:cupertino_ui/cupertino_ui.dart';

class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.username,
    this.avatarUrl = '',
    this.radius = 18,
  });
  final String username;
  final String avatarUrl;
  final double radius;

  Widget _fallback(BuildContext context) => Container(
        width: radius * 2,
        height: radius * 2,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: CupertinoColors.systemGrey4.resolveFrom(context),
        ),
        child: Text(
          username.isEmpty ? '?' : username[0].toUpperCase(),
          style: TextStyle(fontSize: radius * 0.8, fontWeight: FontWeight.w600),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (avatarUrl.isEmpty) return _fallback(context);
    return ClipOval(
      child: Image.network(
        avatarUrl,
        width: radius * 2,
        height: radius * 2,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _fallback(context),
      ),
    );
  }
}
