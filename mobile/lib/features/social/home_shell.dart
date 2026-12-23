import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import '../auth/auth_screen.dart';
import 'create_post_screen.dart';
import 'discover_screen.dart';
import 'feed_screen.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'profile_screen.dart';
import 'zino_colors.dart';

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
  final unreadMessages = ValueNotifier<int>(0);
  final messagesVersion = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    tabs.addListener(_onTabChanged);
    _refreshUnread();
    _refreshUnreadMessages();
  }

  @override
  void dispose() {
    tabs.removeListener(_onTabChanged);
    tabs.dispose();
    feedVersion.dispose();
    profileVersion.dispose();
    unreadNotifications.dispose();
    unreadMessages.dispose();
    messagesVersion.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (tabs.index != 3) _refreshUnread();
    if (tabs.index != 2) _refreshUnreadMessages();
    if (tabs.index == 2) messagesVersion.value++;
  }

  Future<void> _refreshUnread() async {
    try {
      final count = await social.unreadNotifications();
      if (mounted) unreadNotifications.value = count;
    } catch (_) {
      // Best-effort badge.
    }
  }

  Future<void> _refreshUnreadMessages() async {
    try {
      final count = await social.unreadMessages();
      if (mounted) unreadMessages.value = count;
    } catch (_) {
      // Best-effort badge.
    }
  }

  void _leaveToAuth() {
    social.clearImageCache();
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

  Future<void> _openCreatePost() async {
    await Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (ctx) => CreatePostScreen(
          api: social,
          showCloseButton: true,
          onPosted: () {
            Navigator.of(ctx).pop();
            _onPosted();
          },
          onSessionExpired: _leaveToAuth,
        ),
      ),
    );
  }

  Widget _badgedIcon(
    IconData icon,
    String label,
    ValueNotifier<int> counter,
    Key badgeKey,
    ZinoPalette palette,
  ) {
    return Semantics(
      label: label,
      child: ValueListenableBuilder<int>(
        valueListenable: counter,
        builder: (context, count, child) => Stack(
          clipBehavior: Clip.none,
          children: [
            child!,
            if (count > 0)
              Positioned(
                right: -6,
                top: -4,
                child: Container(
                  key: badgeKey,
                  constraints:
                      const BoxConstraints(minWidth: 16, minHeight: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: ZinoPalette.coral,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: palette.surface, width: 1.5),
                  ),
                  child: Text(
                    count > 99 ? '99+' : '$count',
                    style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800),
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
    final palette = ZinoPalette.of(context);
    return CupertinoTabScaffold(
      controller: tabs,
      tabBar: CupertinoTabBar(
        backgroundColor: palette.tabBar,
        activeColor: ZinoPalette.coral,
        inactiveColor: palette.textMuted,
        border: Border(top: BorderSide(color: palette.border)),
        iconSize: 22,
        height: 48,
        items: [
          BottomNavigationBarItem(
            icon: Semantics(
              label: 'Feed',
              child: const Icon(LucideIcons.house, size: 22),
            ),
          ),
          BottomNavigationBarItem(
            icon: Semantics(
              label: 'Discover',
              child: const Icon(LucideIcons.search, size: 22),
            ),
          ),
          BottomNavigationBarItem(
            icon: _badgedIcon(
              LucideIcons.message_circle,
              'Messages',
              unreadMessages,
              const ValueKey('messages-badge'),
              palette,
            ),
          ),
          BottomNavigationBarItem(
            icon: _badgedIcon(
              LucideIcons.bell,
              'Activity',
              unreadNotifications,
              const ValueKey('activity-badge'),
              palette,
            ),
          ),
          BottomNavigationBarItem(
            icon: Semantics(
              label: 'Profile',
              child: const Icon(LucideIcons.user, size: 22),
            ),
          ),
        ],
      ),
      tabBuilder: (context, index) {
        switch (index) {
          case 0:
            return FeedScreen(
              api: social,
              onSessionExpired: _leaveToAuth,
              refreshSignal: feedVersion,
              onOpenDiscover: () => tabs.index = 1,
              onOpenCreate: _openCreatePost,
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
            return MessagesScreen(
              api: social,
              onSessionExpired: _leaveToAuth,
              refreshSignal: messagesVersion,
              onUnreadChanged: (count) => unreadMessages.value = count,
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
