import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import '../auth/auth_screen.dart';
import 'create_post_screen.dart';
import 'discover_screen.dart';
import 'feed_screen.dart';
import 'profile_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.api});
  final AuthApi api;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final SocialApi social = SocialApi(widget.api);
  final tabs = CupertinoTabController();
  final feedVersion = ValueNotifier<int>(0);
  final profileVersion = ValueNotifier<int>(0);

  @override
  void dispose() {
    tabs.dispose();
    feedVersion.dispose();
    profileVersion.dispose();
    super.dispose();
  }

  void _leaveToAuth() {
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      CupertinoPageRoute(builder: (_) => AuthScreen(api: widget.api)),
      (route) => false,
    );
  }

  void _onPosted() {
    feedVersion.value++;
    profileVersion.value++;
    tabs.index = 0;
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoTabScaffold(
      controller: tabs,
      tabBar: CupertinoTabBar(items: const [
        BottomNavigationBarItem(icon: Icon(CupertinoIcons.home), label: 'Feed'),
        BottomNavigationBarItem(
            icon: Icon(CupertinoIcons.search), label: 'Discover'),
        BottomNavigationBarItem(
            icon: Icon(CupertinoIcons.add_circled), label: 'Create'),
        BottomNavigationBarItem(
            icon: Icon(CupertinoIcons.person), label: 'Profile'),
      ]),
      tabBuilder: (context, index) {
        switch (index) {
          case 0:
            return FeedScreen(
              api: social,
              onSessionExpired: _leaveToAuth,
              refreshSignal: feedVersion,
            );
          case 1:
            return DiscoverScreen(
              api: social,
              onSessionExpired: _leaveToAuth,
              onFollowChanged: () {
                feedVersion.value++;
                profileVersion.value++;
              },
            );
          case 2:
            return CreatePostScreen(
              api: social,
              onPosted: _onPosted,
              onSessionExpired: _leaveToAuth,
            );
          default:
            return ProfileScreen(
              api: social,
              onSessionExpired: _leaveToAuth,
              refreshSignal: profileVersion,
            );
        }
      },
    );
  }
}
