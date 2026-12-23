import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'people_screen.dart';
import 'post_detail_screen.dart';
import 'post_image.dart';
import 'profile_screen.dart';
import 'time_format.dart';
import 'user_avatar.dart';
import 'zino_colors.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen(
      {super.key,
      required this.api,
      required this.onSessionExpired,
      this.onUnreadChanged});
  final SocialApi api;
  final VoidCallback onSessionExpired;
  final ValueChanged<int>? onUnreadChanged;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

enum _ActivityFilter { all, comments, follows }

class _NotificationsScreenState extends State<NotificationsScreen> {
  final scroll = ScrollController();
  _ActivityFilter filter = _ActivityFilter.all;
  List<SocialNotification> items = [];
  String? nextCursor;
  bool loading = true, loadingMore = false, markingAll = false;
  int unread = 0;
  String notice = '';

  @override
  void initState() {
    super.initState();
    scroll.addListener(_onScroll);
    _load(clear: true);
  }

  @override
  void dispose() {
    scroll.removeListener(_onScroll);
    scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (scroll.position.pixels >= scroll.position.maxScrollExtent - 300) {
      _loadMore();
    }
  }

  void _setUnread(int value) {
    unread = value < 0 ? 0 : value;
    widget.onUnreadChanged?.call(unread);
  }

  List<SocialNotification> get _filtered {
    return items.where((item) {
      switch (filter) {
        case _ActivityFilter.all:
          return true;
        case _ActivityFilter.comments:
          return item.type == 'comment';
        case _ActivityFilter.follows:
          return item.type == 'follow';
      }
    }).toList();
  }

  Future<void> _load({bool clear = false}) async {
    if (loading && !clear) return;
    if (mounted) {
      setState(() {
        loading = true;
        notice = '';
        if (clear) {
          items = [];
          nextCursor = null;
        }
      });
    }
    try {
      final results = await Future.wait([
        widget.api.notifications(),
        widget.api.unreadNotifications(),
      ]);
      if (!mounted) return;
      final page = results[0] as NotificationPage;
      final count = results[1] as int;
      setState(() {
        items = page.notifications;
        nextCursor = page.nextCursor;
        loading = false;
        _setUnread(count);
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) {
        setState(() {
          notice = e.message;
          loading = false;
        });
      }
    } on SocialException catch (e) {
      if (mounted) {
        setState(() {
          notice = e.message;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          notice = 'Could not load your activity. Please try again.';
          loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    final cursor = nextCursor;
    if (cursor == null || loadingMore) return;
    setState(() => loadingMore = true);
    try {
      final page = await widget.api.notifications(cursor: cursor);
      if (!mounted) return;
      setState(() {
        items = [...items, ...page.notifications];
        nextCursor = page.nextCursor;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not load more activity.');
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  Future<void> _markAllRead() async {
    if (markingAll || unread == 0) return;
    setState(() => markingAll = true);
    try {
      await widget.api.markNotificationsRead();
      if (!mounted) return;
      setState(() {
        items = items.map((item) => item.copyWith(read: true)).toList();
        _setUnread(0);
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not mark activity read.');
    } finally {
      if (mounted) setState(() => markingAll = false);
    }
  }

  Future<void> _markOneRead(SocialNotification item) async {
    if (item.read) return;
    setState(() {
      items = items
          .map((entry) =>
              entry.id == item.id ? entry.copyWith(read: true) : entry)
          .toList();
      _setUnread(unread - 1);
    });
    try {
      await widget.api.markNotificationsRead(id: item.id);
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      // The optimistic unread change is reconciled on the next load.
    }
  }

  Future<void> _open(SocialNotification item) async {
    await _markOneRead(item);
    if (!mounted) return;
    if (item.postId != null && item.postId!.isNotEmpty) {
      await Navigator.of(context).push(CupertinoPageRoute(
          builder: (_) => PostDetailScreen(
                api: widget.api,
                postId: item.postId!,
                onSessionExpired: widget.onSessionExpired,
              )));
    } else if (item.actorUsername.isNotEmpty) {
      await Navigator.of(context).push(CupertinoPageRoute(
          builder: (_) => ProfileScreen(
                api: widget.api,
                username: item.actorUsername,
                onSessionExpired: widget.onSessionExpired,
              )));
    }
    if (mounted) _load(clear: true);
  }

  Future<void> _openFollowRequests() async {
    await Navigator.of(context).push(CupertinoPageRoute(
      builder: (_) => PeopleScreen(
        api: widget.api,
        onSessionExpired: widget.onSessionExpired,
      ),
    ));
    if (mounted) _load(clear: true);
  }

  String _actionText(SocialNotification item) {
    switch (item.type) {
      case 'like':
        return 'liked your post';
      case 'comment':
        final preview = item.commentPreview ?? '';
        return preview.isEmpty
            ? 'commented on your post'
            : 'commented: “$preview”';
      case 'follow':
        return 'started following you';
      default:
        return 'interacted with you';
    }
  }

  Widget _typeBadge(ZinoPalette palette, String type) {
    final IconData icon;
    final Color bg;
    switch (type) {
      case 'like':
        icon = LucideIcons.heart;
        bg = ZinoPalette.coral;
      case 'follow':
        icon = LucideIcons.user_plus;
        bg = ZinoPalette.coral;
      case 'comment':
      default:
        icon = LucideIcons.message_circle;
        bg = palette.isDark ? const Color(0xFF3A3A3C) : ZinoPalette.ink;
    }
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
        border: Border.all(color: palette.surface, width: 1.5),
      ),
      child: Icon(icon, size: 9.5, color: CupertinoColors.white),
    );
  }

  Widget _filterTabs(ZinoPalette palette) {
    Widget tab(String label, _ActivityFilter value) {
      final active = filter == value;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => filter = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? palette.surface : const Color(0x00000000),
              borderRadius: BorderRadius.circular(10),
              boxShadow: active
                  ? const [
                      BoxShadow(
                        color: Color(0x0F181224),
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: active ? palette.text : palette.textMuted,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          tab('All', _ActivityFilter.all),
          const SizedBox(width: 4),
          tab('Comments', _ActivityFilter.comments),
          const SizedBox(width: 4),
          tab('Follows', _ActivityFilter.follows),
        ],
      ),
    );
  }

  Widget _requestsCard(ZinoPalette palette) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openFollowRequests,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: palette.border),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: palette.surfaceSubtle,
                shape: BoxShape.circle,
              ),
              child: Icon(LucideIcons.user_plus,
                  size: 17, color: palette.text),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Follow requests',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: palette.text,
                    ),
                  ),
                  Text(
                    'Review pending requests',
                    style: TextStyle(fontSize: 12, color: palette.textMuted),
                  ),
                ],
              ),
            ),
            Icon(LucideIcons.chevron_right,
                size: 17, color: palette.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _activityRow(
    ZinoPalette palette,
    SocialNotification item, {
    required bool showDivider,
  }) {
    final display = item.actorDisplayName.isEmpty
        ? '@${item.actorUsername}'
        : item.actorDisplayName;
    return GestureDetector(
      key: ValueKey('notification-${item.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _open(item),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: item.read
              ? null
              : ZinoPalette.coral.withValues(alpha: 0.05),
          border: showDivider
              ? Border(bottom: BorderSide(color: palette.border))
              : null,
        ),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                UserAvatar(username: item.actorUsername, radius: 20),
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: _typeBadge(palette, item.type),
                ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$display · ${_actionText(item)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.35,
                      color: palette.text,
                      fontWeight:
                          item.read ? FontWeight.w400 : FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    relativeTime(item.createdAt),
                    style: TextStyle(color: palette.textMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (!item.read) ...[
              const SizedBox(width: 8),
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: ZinoPalette.coral,
                  shape: BoxShape.circle,
                ),
              ),
            ],
            if (item.postImageUrl != null &&
                item.postImageUrl!.isNotEmpty) ...[
              const SizedBox(width: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: PostImage(api: widget.api, postId: item.postId!),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final topPad = MediaQuery.of(context).padding.top;
    final visible = _filtered;
    final showRequests =
        filter == _ActivityFilter.all || filter == _ActivityFilter.follows;

    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.fromLTRB(18, topPad + 12, 18, 12),
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border(bottom: BorderSide(color: palette.border)),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const ZinoMark(size: 28),
                        const SizedBox(width: 9),
                        Text(
                          'Activity',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.65,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                    if (unread > 0)
                      GestureDetector(
                        key: const ValueKey('notifications-mark-all'),
                        behavior: HitTestBehavior.opaque,
                        onTap: markingAll ? null : _markAllRead,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: palette.surfaceSubtle,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: palette.border),
                          ),
                          child: Text(
                            'Mark all read',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: palette.text,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _filterTabs(palette),
              ],
            ),
          ),
          Expanded(
            child: CustomScrollView(
              controller: scroll,
              slivers: [
                CupertinoSliverRefreshControl(
                  onRefresh: () => _load(clear: true),
                ),
                if (showRequests)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      child: _requestsCard(palette),
                    ),
                  ),
                if (notice.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: ZinoPalette.coral.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            notice,
                            style: const TextStyle(
                                color: ZinoPalette.coral, fontSize: 14),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (loading && items.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: CupertinoActivityIndicator()),
                  )
                else if (items.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(LucideIcons.bell,
                              size: 42, color: palette.textMuted),
                          const SizedBox(height: 12),
                          Text(
                            'No activity yet',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Likes, comments, and new followers will show up here.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: palette.textMuted),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (visible.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Nothing new in this filter yet.',
                          style: TextStyle(color: palette.textMuted),
                        ),
                      ),
                    ),
                  )
                else
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: palette.surface,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: palette.border),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (var i = 0; i < visible.length; i++)
                              _activityRow(
                                palette,
                                visible[i],
                                showDivider: i < visible.length - 1,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (loadingMore || nextCursor != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Center(
                        child: loadingMore
                            ? const CupertinoActivityIndicator()
                            : CupertinoButton(
                                onPressed: _loadMore,
                                child: const Text(
                                  'Load more',
                                  style: TextStyle(color: ZinoPalette.coral),
                                ),
                              ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(
                      height: MediaQuery.of(context).padding.bottom + 24),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
