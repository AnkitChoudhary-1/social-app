import 'package:cupertino_ui/cupertino_ui.dart';

class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, required this.username, this.radius = 18});
  final String username;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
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
}
