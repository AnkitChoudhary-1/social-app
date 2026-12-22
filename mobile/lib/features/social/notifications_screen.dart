import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'comments_screen.dart';
import 'profile_screen.dart';
import 'time_format.dart';
import 'user_avatar.dart';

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

class _NotificationsScreenState extends State<NotificationsScreen> {
  final scroll = ScrollController();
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
          .map((entry) => entry.id == item.id ? entry.copyWith(read: true) : entry)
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
      final post = PostItem(
        id: item.postId!,
        caption: item.postCaption ?? '',
        imageUrl: item.postImageUrl ?? '',
        authorUserId: '',
        authorUsername: '',
        authorDisplayName: '',
      );
      await Navigator.of(context).push(CupertinoPageRoute(
          builder: (_) => CommentsScreen(
                api: widget.api,
                post: post,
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

  @override
  Widget build(BuildContext context) {
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    final accent = CupertinoTheme.of(context).primaryColor;
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('Activity'),
        trailing: unread > 0
            ? CupertinoButton(
                key: const ValueKey('notifications-mark-all'),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                onPressed: markingAll ? null : _markAllRead,
                child: const Text('Mark all read', style: TextStyle(fontSize: 14)),
              )
            : null,
      ),
      child: SafeArea(
        child: CustomScrollView(
          controller: scroll,
          slivers: [
            CupertinoSliverRefreshControl(onRefresh: () => _load(clear: true)),
            if (notice.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Semantics(liveRegion: true, child: Text(notice)),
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
                      const Icon(CupertinoIcons.bell, size: 42),
                      const SizedBox(height: 12),
                      const Text('No activity yet',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Text(
                        'Likes, comments, and new followers will show up here.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted),
                      ),
                    ],
                  ),
                ),
              )
            else
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    if (index == items.length) {
                      return Padding(
                        padding: const EdgeInsets.all(12),
                        child: Center(
                          child: loadingMore
                              ? const CupertinoActivityIndicator()
                              : nextCursor != null
                                  ? CupertinoButton(
                                      onPressed: _loadMore,
                                      child: const Text('Load more'))
                                  : const SizedBox.shrink(),
                        ),
                      );
                    }
                    final item = items[index];
                    final display = item.actorDisplayName.isEmpty
                        ? '@${item.actorUsername}'
                        : item.actorDisplayName;
                    return GestureDetector(
                      key: ValueKey('notification-${item.id}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _open(item),
                      child: Container(
                        color: item.read
                            ? null
                            : accent.withValues(alpha: 0.06),
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        child: Row(
                          children: [
                            UserAvatar(username: item.actorUsername, radius: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$display · ${_actionText(item)}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: item.read
                                            ? FontWeight.w400
                                            : FontWeight.w600),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(relativeTime(item.createdAt),
                                      style:
                                          TextStyle(color: muted, fontSize: 12)),
                                ],
                              ),
                            ),
                            if (!item.read) ...[
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                    color: accent, shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 8),
                            ],
                            if (item.postImageUrl != null &&
                                item.postImageUrl!.isNotEmpty)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.network(item.postImageUrl!,
                                    width: 44,
                                    height: 44,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                          width: 44,
                                          height: 44,
                                          color: CupertinoColors.systemGrey4
                                              .resolveFrom(context),
                                        )),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                  childCount: items.length + 1,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
