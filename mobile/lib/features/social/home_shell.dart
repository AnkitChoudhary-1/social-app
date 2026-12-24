import 'dart:async';
import 'dart:convert';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:http/http.dart' as http;
import '../../core/auth_api.dart';
import '../../core/push_service.dart';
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

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  late final SocialApi social = SocialApi(widget.api);
  final tabs = CupertinoTabController();
  final feedVersion = ValueNotifier<int>(0);
  final profileVersion = ValueNotifier<int>(0);
  final unreadNotifications = ValueNotifier<int>(0);
  final unreadMessages = ValueNotifier<int>(0);
  final messagesVersion = ValueNotifier<int>(0);
  final presenceUpdates =
      ValueNotifier<Map<String, PresenceUpdate>>(const {});
  final realtimeEvents = ValueNotifier<RealtimeEvent?>(null);

  http.Client? _sseClient;
  StreamSubscription<String>? _sseSub;
  Timer? _sseRetry;
  Timer? _bannerTimer;
  String _bannerTitle = '';
  String _bannerBody = '';
  String _bannerMessageId = '';
  int _bannerTab = 0;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    tabs.addListener(_onTabChanged);
    _refreshUnread();
    _refreshUnreadMessages();
    _connectEvents();
    unawaited(_setupPush());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _connectEvents();
      _refreshUnreadMessages();
      _refreshUnread();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _sseRetry?.cancel();
      _sseSub?.cancel();
      _sseClient?.close();
      _sseSub = null;
      _sseClient = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    _sseRetry?.cancel();
    _bannerTimer?.cancel();
    _sseSub?.cancel();
    _sseClient?.close();
    unawaited(PushService.instance.stopListeners());
    tabs.removeListener(_onTabChanged);
    tabs.dispose();
    feedVersion.dispose();
    profileVersion.dispose();
    unreadNotifications.dispose();
    unreadMessages.dispose();
    messagesVersion.dispose();
    presenceUpdates.dispose();
    realtimeEvents.dispose();
    super.dispose();
  }

  Future<void> _setupPush() async {
    await PushService.instance.start(
      onTokenAvailable: (token, platform) async {
        try {
          await social.registerDevice(token, platform: platform);
        } catch (_) {
          // Best-effort device registration.
        }
      },
      onForegroundMessage: (payload) {
        if (!mounted) return;
        final target = payload.isMessage ? 2 : 3;
        if (payload.isMessage && payload.isDelete) {
          _refreshUnreadMessages();
          messagesVersion.value++;
          if (_bannerMessageId.isNotEmpty &&
              _bannerMessageId == payload.messageId) {
            _bannerTimer?.cancel();
            setState(() {
              _bannerTitle = '';
              _bannerMessageId = '';
            });
          }
          return;
        }
        if (payload.isMessage && payload.isEdit) {
          messagesVersion.value++;
          if (_bannerTitle.isNotEmpty &&
              _bannerMessageId.isNotEmpty &&
              _bannerMessageId == payload.messageId) {
            setState(() {
              _bannerTitle = payload.title;
              _bannerBody = '${payload.body} (edited)';
            });
          }
          return;
        }
        if (payload.isMessage) {
          _refreshUnreadMessages();
          messagesVersion.value++;
        } else {
          _refreshUnread();
        }
        _showBanner(
          title: payload.title,
          body: payload.body,
          targetTab: target,
          messageId: payload.messageId,
        );
      },
      onNotificationOpened: (payload) {
        if (!mounted) return;
        tabs.index = payload.isMessage ? 2 : 3;
        if (payload.isMessage) {
          messagesVersion.value++;
          _refreshUnreadMessages();
        } else {
          _refreshUnread();
        }
      },
    );
  }

  void _showBanner({
    required String title,
    required String body,
    required int targetTab,
    String messageId = '',
  }) {
    if (!mounted || tabs.index == targetTab) return;
    _bannerTimer?.cancel();
    setState(() {
      _bannerTitle = title;
      _bannerBody = body;
      _bannerTab = targetTab;
      _bannerMessageId = messageId;
    });
    _bannerTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() {
          _bannerTitle = '';
          _bannerMessageId = '';
        });
      }
    });
  }

  Future<void> _connectEvents() async {
    if (_disposed) return;
    try {
      final token = await widget.api.sessions.readAccessToken();
      if (_disposed || token == null || token.isEmpty) return;
      _sseSub?.cancel();
      _sseClient?.close();
      final client = http.Client();
      _sseClient = client;
      final req = http.Request('GET', widget.api.baseUri.resolve('/v1/events'))
        ..headers['Authorization'] = 'Bearer $token'
        ..headers['Accept'] = 'text/event-stream';
      final res = await client.send(req);
      if (res.statusCode != 200) {
        _scheduleSseRetry();
        return;
      }
      _sseSub = res.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            _handleSseLine,
            onError: (_) => _scheduleSseRetry(),
            onDone: _scheduleSseRetry,
          );
    } catch (_) {
      _scheduleSseRetry();
    }
  }

  void _scheduleSseRetry() {
    if (_disposed) return;
    _sseRetry?.cancel();
    _sseRetry = Timer(const Duration(seconds: 6), _connectEvents);
  }

  void _handleSseLine(String line) {
    if (!line.startsWith('data:')) return;
    final raw = line.substring(5).trim();
    if (raw.isEmpty) return;
    try {
      final event = jsonDecode(raw);
      if (event is! Map<String, dynamic>) return;
      final type = event['type'] as String? ?? '';
      final messageId = event['message_id'] as String? ?? '';
      final conversationId = event['conversation_id'] as String? ?? '';
      final senderId = event['sender_id'] as String? ?? '';
      if (type == 'message.new' ||
          type == 'message.updated' ||
          type == 'message.reaction' ||
          type == 'message.read' ||
          type == 'typing') {
        realtimeEvents.value = RealtimeEvent(
          type: type,
          conversationId: conversationId,
          messageId: messageId,
          senderId: senderId,
        );
      }
      if (type == 'message.new') {
        _refreshUnreadMessages();
        messagesVersion.value++;
        _showBanner(
          title: 'New message',
          body: 'Tap to open Messages',
          targetTab: 2,
          messageId: messageId,
        );
      } else if (type == 'message.updated') {
        _refreshUnreadMessages();
        messagesVersion.value++;
        if (_bannerMessageId.isNotEmpty && _bannerMessageId == messageId) {
          _bannerTimer?.cancel();
          setState(() {
            _bannerTitle = '';
            _bannerMessageId = '';
          });
        }
      } else if (type == 'message.read') {
        _refreshUnreadMessages();
      } else if (type == 'presence') {
        final senderId = event['sender_id'] as String? ?? '';
        final isActive = event['is_active'] as bool?;
        if (senderId.isNotEmpty && isActive != null) {
          final seen =
              DateTime.tryParse(event['last_active_at'] as String? ?? '');
          presenceUpdates.value = {
            ...presenceUpdates.value,
            senderId: PresenceUpdate(
              userId: senderId,
              isActive: isActive,
              lastActiveAt: seen,
            ),
          };
        }
      } else if (type == 'notification.new') {
        _refreshUnread();
        _showBanner(
          title: 'New activity',
          body: 'Someone interacted with your account',
          targetTab: 3,
        );
      }
    } catch (_) {
      // Ignore malformed keepalive/event frames.
    }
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
    unawaited(PushService.instance.takeCurrentToken().then((token) async {
      if (token != null && token.isNotEmpty) {
        try {
          await social.unregisterDevice(token);
        } catch (_) {
          // Best-effort cleanup on sign-out.
        }
      }
    }));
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
    final scaffold = CupertinoTabScaffold(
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
              presenceUpdates: presenceUpdates,
              realtimeEvents: realtimeEvents,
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
    return Stack(
      children: [
        scaffold,
        if (_bannerTitle.isNotEmpty)
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 14,
            right: 14,
            child: GestureDetector(
              onTap: () {
                final target = _bannerTab;
                setState(() => _bannerTitle = '');
                tabs.index = target;
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: ZinoPalette.coral, width: 1.2),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 18,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: ZinoPalette.coral.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        _bannerTab == 2
                            ? LucideIcons.message_circle
                            : LucideIcons.bell,
                        size: 16,
                        color: ZinoPalette.coral,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _bannerTitle,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                          Text(
                            _bannerBody,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(LucideIcons.chevron_right,
                        size: 16, color: palette.textMuted),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
