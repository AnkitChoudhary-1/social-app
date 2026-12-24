import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'chat_screen.dart';
import 'time_format.dart';
import 'user_avatar.dart';
import 'zino_colors.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({
    super.key,
    required this.api,
    required this.onSessionExpired,
    this.refreshSignal,
    this.presenceUpdates,
    this.realtimeEvents,
    this.onUnreadChanged,
  });

  final SocialApi api;
  final VoidCallback onSessionExpired;
  final Listenable? refreshSignal;
  final ValueListenable<Map<String, PresenceUpdate>>? presenceUpdates;
  final ValueListenable<RealtimeEvent?>? realtimeEvents;
  final ValueChanged<int>? onUnreadChanged;

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

enum _InboxFilter { all, unread }

class _MessagesScreenState extends State<MessagesScreen> {
  final scroll = ScrollController();
  final searchController = TextEditingController();
  List<ConversationItem> conversations = [];
  _InboxFilter filter = _InboxFilter.all;
  String filterQuery = '';
  String? nextCursor;
  bool loading = true;
  bool loadingMore = false;
  bool startingChat = false;
  bool loadFailed = false;
  String notice = '';

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_onRefreshSignal);
    widget.presenceUpdates?.addListener(_onPresenceUpdated);
    scroll.addListener(_onScroll);
    _load(clear: true);
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onRefreshSignal);
    widget.presenceUpdates?.removeListener(_onPresenceUpdated);
    scroll.removeListener(_onScroll);
    scroll.dispose();
    searchController.dispose();
    super.dispose();
  }

  void _onPresenceUpdated() {
    final map = widget.presenceUpdates?.value;
    if (map == null || map.isEmpty || !mounted) return;
    var changed = false;
    final next = conversations.map((c) {
      final u = map[c.peerUserId];
      if (u == null) return c;
      if (u.isActive == c.isActive && u.lastActiveAt == c.lastActiveAt) {
        return c;
      }
      changed = true;
      return c.copyWith(isActive: u.isActive, lastActiveAt: u.lastActiveAt);
    }).toList();
    if (changed) setState(() => conversations = next);
  }

  bool _isActive(ConversationItem item) {
    final u = widget.presenceUpdates?.value[item.peerUserId];
    return u != null ? u.isActive : item.isActive;
  }

  Widget _onlineDot(ZinoPalette palette, {double size = 11}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFF34C759),
        shape: BoxShape.circle,
        border: Border.all(color: palette.surface, width: 2),
      ),
    );
  }

  void _onRefreshSignal() {
    if (mounted) _load(clear: true);
  }

  void _onScroll() {
    if (scroll.position.pixels >= scroll.position.maxScrollExtent - 300) {
      _loadMore();
    }
  }

  Future<void> _load({bool clear = false}) async {
    if (loading && !clear) return;
    if (mounted) {
      setState(() {
        loading = true;
        loadingMore = false;
        loadFailed = false;
        notice = '';
        if (clear) {
          conversations = [];
          nextCursor = null;
        }
      });
    }
    try {
      final page = await widget.api.conversations();
      if (!mounted) return;
      setState(() {
        conversations = page.conversations;
        nextCursor = page.nextCursor;
        loading = false;
        loadFailed = false;
      });
      final totalUnread =
          page.conversations.fold<int>(0, (sum, c) => sum + c.unreadCount);
      widget.onUnreadChanged?.call(totalUnread);
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) {
        setState(() {
          notice = e.message;
          loading = false;
          loadFailed = true;
        });
      }
    } on SocialException catch (e) {
      if (mounted) {
        setState(() {
          notice = e.message;
          loading = false;
          loadFailed = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          notice = 'Could not load your messages. Please try again.';
          loading = false;
          loadFailed = true;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    final cursor = nextCursor;
    if (cursor == null || loadingMore) return;
    setState(() => loadingMore = true);
    try {
      final page = await widget.api.conversations(cursor: cursor);
      if (!mounted) return;
      setState(() {
        conversations = [...conversations, ...page.conversations];
        nextCursor = page.nextCursor;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not load more messages.');
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  String _preview(ConversationItem item) {
    final last = item.lastMessage;
    if (last == null) return 'No messages yet';
    if (last.unsent) return 'Message unsent';
    if (last.messageType == 'image' && last.body.trim().isEmpty) {
      return last.isMine ? 'You sent a photo' : 'Sent a photo';
    }
    final text = last.body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return last.isMine ? 'You: $text' : text;
  }

  List<ConversationItem> get _filtered {
    final q = filterQuery.trim().toLowerCase();
    return conversations.where((c) {
      if (filter == _InboxFilter.unread && c.unreadCount <= 0) return false;
      if (q.isEmpty) return true;
      return c.peerDisplayName.toLowerCase().contains(q) ||
          c.peerUsername.toLowerCase().contains(q) ||
          _preview(c).toLowerCase().contains(q);
    }).toList();
  }

  int get _unreadThreads =>
      conversations.where((c) => c.unreadCount > 0).length;

  Future<void> _openConversation(ConversationItem item) async {
    await Navigator.of(context).push(CupertinoPageRoute(
      builder: (_) => ChatScreen(
        api: widget.api,
        conversationId: item.id,
        initial: item,
        presenceUpdates: widget.presenceUpdates,
        realtimeEvents: widget.realtimeEvents,
        onSessionExpired: widget.onSessionExpired,
      ),
    ));
    if (mounted) _load(clear: true);
  }

  Future<void> _startNewMessage() async {
    final controller = TextEditingController();
    final username = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('New message'),
        content: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: CupertinoTextField(
            key: const ValueKey('new-message-username'),
            controller: controller,
            placeholder: 'Username',
            autocorrect: false,
            textInputAction: TextInputAction.go,
            onSubmitted: (value) => Navigator.pop(ctx, value),
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Chat'),
          ),
        ],
      ),
    );
    controller.dispose();
    final value = (username ?? '').trim().replaceFirst(RegExp(r'^@+'), '');
    if (value.isEmpty || !mounted) return;
    await _createAndOpen(value);
  }

  Future<void> _createAndOpen(String username) async {
    if (startingChat) return;
    setState(() {
      startingChat = true;
      loadFailed = false;
      notice = '';
    });
    try {
      final conversation = await widget.api.createConversation(username);
      if (!mounted) return;
      await Navigator.of(context).push(CupertinoPageRoute(
        builder: (_) => ChatScreen(
          api: widget.api,
          conversationId: conversation.id,
          initial: conversation,
          presenceUpdates: widget.presenceUpdates,
          realtimeEvents: widget.realtimeEvents,
          onSessionExpired: widget.onSessionExpired,
        ),
      ));
      if (mounted) _load(clear: true);
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not start a conversation.');
    } finally {
      if (mounted) setState(() => startingChat = false);
    }
  }

  Widget _composeButton(ZinoPalette palette) {
    return Semantics(
      button: true,
      label: 'New message',
      child: GestureDetector(
        key: const ValueKey('new-message'),
        behavior: HitTestBehavior.opaque,
        onTap: startingChat ? null : _startNewMessage,
        child: Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.surfaceSubtle,
            shape: BoxShape.circle,
            border: Border.all(color: palette.border),
          ),
          child: startingChat
              ? const CupertinoActivityIndicator(radius: 8)
              : Icon(LucideIcons.pencil, size: 17, color: palette.text),
        ),
      ),
    );
  }

  Widget _filterTabs(ZinoPalette palette) {
    final unreadThreads = _unreadThreads;
    Widget tab(String label, _InboxFilter value) {
      final active = filter == value;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => filter = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? palette.surface : const Color(0x00000000),
              borderRadius: BorderRadius.circular(9),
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
                fontSize: 12,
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
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: [
          tab('All', _InboxFilter.all),
          const SizedBox(width: 4),
          tab(
            unreadThreads > 0 ? 'Unread ($unreadThreads)' : 'Unread',
            _InboxFilter.unread,
          ),
        ],
      ),
    );
  }

  Widget _quickStrip(ZinoPalette palette) {
    return SizedBox(
      height: 76,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        itemCount: conversations.length,
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          final item = conversations[index];
          final hasUnread = item.unreadCount > 0;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openConversation(item),
            child: SizedBox(
              width: 58,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: hasUnread
                                ? ZinoPalette.coral
                                : palette.border,
                            width: 2,
                          ),
                        ),
                        child: UserAvatar(
                          username: item.peerUsername,
                          avatarUrl: item.peerAvatarUrl,
                          radius: 22,
                        ),
                      ),
                      if (_isActive(item))
                        Positioned(
                          right: 1,
                          bottom: 1,
                          child: _onlineDot(palette, size: 12),
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '@${item.peerUsername}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: hasUnread ? palette.text : palette.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _conversationRow(
    ZinoPalette palette,
    ConversationItem item, {
    required bool showDivider,
  }) {
    final unread = item.unreadCount;
    final title = item.peerDisplayName.isEmpty
        ? '@${item.peerUsername}'
        : item.peerDisplayName;
    return GestureDetector(
      key: ValueKey('conversation-${item.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _openConversation(item),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          border: showDivider
              ? Border(bottom: BorderSide(color: palette.border))
              : null,
        ),
        child: Row(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                UserAvatar(
                  username: item.peerUsername,
                  avatarUrl: item.peerAvatarUrl,
                  radius: 22,
                ),
                if (_isActive(item))
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: _onlineDot(palette, size: 12),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: palette.text,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        relativeTime(item.updatedAt),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight:
                              unread > 0 ? FontWeight.w700 : FontWeight.normal,
                          color:
                              unread > 0 ? ZinoPalette.coral : palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _preview(item),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: unread > 0 ? palette.text : palette.textMuted,
                            fontWeight:
                                unread > 0 ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                      ),
                      if (unread > 0) ...[
                        const SizedBox(width: 8),
                        Container(
                          key: ValueKey('conversation-unread-${item.id}'),
                          constraints: const BoxConstraints(
                              minWidth: 18, minHeight: 18),
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: ZinoPalette.coral,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            unread > 99 ? '99+' : '$unread',
                            style: const TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final topPad = MediaQuery.of(context).padding.top;
    final items = _filtered;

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
                          'Messages',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.65,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                    _composeButton(palette),
                  ],
                ),
                const SizedBox(height: 12),
                CupertinoTextField(
                  controller: searchController,
                  placeholder: 'Search messages…',
                  placeholderStyle: TextStyle(
                    color: palette.textMuted,
                    fontSize: 14,
                  ),
                  style: TextStyle(color: palette.text, fontSize: 14),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  prefix: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Icon(LucideIcons.search,
                        size: 17, color: palette.textMuted),
                  ),
                  clearButtonMode: OverlayVisibilityMode.editing,
                  onChanged: (value) => setState(() => filterQuery = value),
                  decoration: BoxDecoration(
                    color: palette.surfaceSubtle,
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                const SizedBox(height: 10),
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
                if (notice.isNotEmpty &&
                    !(loadFailed && conversations.isEmpty))
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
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
                if (loading && conversations.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: CupertinoActivityIndicator()),
                  )
                else if (loadFailed && conversations.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            notice,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: palette.textMuted),
                          ),
                          const SizedBox(height: 12),
                          CupertinoButton(
                            onPressed: () => _load(clear: true),
                            child: const Text(
                              'Try again',
                              style: TextStyle(color: ZinoPalette.coral),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (conversations.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(LucideIcons.message_circle,
                              size: 42, color: palette.textMuted),
                          const SizedBox(height: 12),
                          Text(
                            'No messages yet',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Start a private one-to-one conversation with someone by username.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: palette.textMuted),
                          ),
                          const SizedBox(height: 16),
                          CupertinoButton(
                            key: const ValueKey('empty-new-message'),
                            color: ZinoPalette.coral,
                            borderRadius: BorderRadius.circular(12),
                            onPressed: startingChat ? null : _startNewMessage,
                            child: const Text(
                              'New message',
                              style: TextStyle(
                                color: CupertinoColors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  if (conversations.length >= 2)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                        child: _quickStrip(palette),
                      ),
                    ),
                  if (items.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            filter == _InboxFilter.unread
                                ? 'You’re all caught up.'
                                : 'No conversations match “${filterQuery.trim()}”.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: palette.textMuted),
                          ),
                        ),
                      ),
                    )
                  else
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _conversationRow(
                          palette,
                          items[index],
                          showDivider: index < items.length - 1,
                        ),
                        childCount: items.length,
                      ),
                    ),
                  if (nextCursor != null)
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
                ],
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
