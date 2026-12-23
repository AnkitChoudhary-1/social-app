import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import '../auth/auth_screen.dart';
import 'create_post_screen.dart';
import 'discover_screen.dart';
import 'feed_screen.dart';
import 'notifications_screen.dart';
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
  final unreadNotifications = ValueNotifier<int>(0);
  final messagesVersion = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    tabs.addListener(_onTabChanged);
    _refreshUnread();
  }

  @override
  void dispose() {
    tabs.removeListener(_onTabChanged);
    tabs.dispose();
    feedVersion.dispose();
    profileVersion.dispose();
    unreadNotifications.dispose();
    messagesVersion.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (tabs.index != 4) _refreshUnread();
    if (tabs.index == 0) messagesVersion.value++;
  }

  Future<void> _refreshUnread() async {
    try {
      final count = await social.unreadNotifications();
      if (mounted) unreadNotifications.value = count;
    } catch (_) {
      // The badge is best-effort; the Activity tab loads its own count.
    }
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

  Widget _activityIcon(IconData icon, String label) {
    return Semantics(
      label: label,
      child: ValueListenableBuilder<int>(
        valueListenable: unreadNotifications,
        builder: (context, count, child) => Stack(
          clipBehavior: Clip.none,
          children: [
            child!,
            if (count > 0)
              Positioned(
                right: -5,
                top: -2,
                child: Container(
                  key: const ValueKey('activity-badge'),
                  constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: CupertinoColors.systemRed.resolveFrom(context),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    count > 99 ? '99+' : '$count',
                    style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          ],
        ),
        child: Icon(icon),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoTabScaffold(
      controller: tabs,
      tabBar: CupertinoTabBar(items: [
        const BottomNavigationBarItem(
            icon: Icon(CupertinoIcons.home), label: 'Feed'),
        const BottomNavigationBarItem(
            icon: Icon(CupertinoIcons.search), label: 'Discover'),
        const BottomNavigationBarItem(
            icon: Icon(CupertinoIcons.add_circled), label: 'Create'),
        BottomNavigationBarItem(
            icon: _activityIcon(CupertinoIcons.bell, 'Activity'),
            label: 'Activity'),
        const BottomNavigationBarItem(
            icon: Icon(CupertinoIcons.person), label: 'Profile'),
      ]),
      tabBuilder: (context, index) {
        switch (index) {
          case 0:
            return FeedScreen(
              api: social,
              onSessionExpired: _leaveToAuth,
              refreshSignal: feedVersion,
              messagesRefreshSignal: messagesVersion,
              onOpenDiscover: () => tabs.index = 1,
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
          case 3:
            return NotificationsScreen(
              api: social,
              onSessionExpired: _leaveToAuth,
              onUnreadChanged: (count) => unreadNotifications.value = count,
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
