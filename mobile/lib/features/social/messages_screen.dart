import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'chat_screen.dart';
import 'time_format.dart';
import 'user_avatar.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({
    super.key,
    required this.api,
    required this.onSessionExpired,
    this.refreshSignal,
    this.onUnreadChanged,
  });

  final SocialApi api;
  final VoidCallback onSessionExpired;
  final Listenable? refreshSignal;
  final ValueChanged<int>? onUnreadChanged;

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  final scroll = ScrollController();
  List<ConversationItem> conversations = [];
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
    scroll.addListener(_onScroll);
    _load(clear: true);
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onRefreshSignal);
    scroll.removeListener(_onScroll);
    scroll.dispose();
    super.dispose();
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
    final text = last.body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return last.isMine ? 'You: $text' : text;
  }

  Future<void> _openConversation(ConversationItem item) async {
    await Navigator.of(context).push(CupertinoPageRoute(
      builder: (_) => ChatScreen(
        api: widget.api,
        conversationId: item.id,
        initial: item,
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

  Widget _conversationTile(BuildContext context, ConversationItem item) {
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    final label = CupertinoColors.label.resolveFrom(context);
    final accent = CupertinoTheme.of(context).primaryColor;
    final unread = item.unreadCount;
    final title = item.peerDisplayName.isEmpty
        ? '@${item.peerUsername}'
        : item.peerDisplayName;
    return GestureDetector(
      key: ValueKey('conversation-${item.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _openConversation(item),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
                color: CupertinoColors.separator.resolveFrom(context)),
          ),
        ),
        child: Row(
          children: [
            UserAvatar(
              username: item.peerUsername,
              avatarUrl: item.peerAvatarUrl,
              radius: 24,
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
                            fontSize: 16,
                            fontWeight:
                                unread > 0 ? FontWeight.w700 : FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        relativeTime(item.updatedAt),
                        style: TextStyle(
                          fontSize: 12,
                          color: unread > 0 ? accent : muted,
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
                            fontSize: 14,
                            color: unread > 0 ? label : muted,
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
                              minWidth: 20, minHeight: 20),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            unread > 99 ? '99+' : '$unread',
                            style: const TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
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
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('Messages'),
        trailing: Semantics(
          button: true,
          label: 'New message',
          child: CupertinoButton(
            key: const ValueKey('new-message'),
            padding: EdgeInsets.zero,
            onPressed: startingChat ? null : _startNewMessage,
            child: startingChat
                ? const CupertinoActivityIndicator()
                : const Icon(LucideIcons.pencil, size: 22),
          ),
        ),
      ),
      child: SafeArea(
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
                  padding: const EdgeInsets.all(12),
                  child: Semantics(liveRegion: true, child: Text(notice)),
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
                      Text(notice, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      CupertinoButton(
                        onPressed: () => _load(clear: true),
                        child: const Text('Try again'),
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
                      const Icon(LucideIcons.message_circle, size: 42),
                      const SizedBox(height: 12),
                      const Text(
                        'No messages yet',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Start a private one-to-one conversation with someone by username.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted),
                      ),
                      const SizedBox(height: 16),
                      CupertinoButton.filled(
                        key: const ValueKey('empty-new-message'),
                        onPressed: startingChat ? null : _startNewMessage,
                        child: const Text('New message'),
                      ),
                    ],
                  ),
                ),
              )
            else
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    if (index == conversations.length) {
                      return Padding(
                        padding: const EdgeInsets.all(12),
                        child: Center(
                          child: loadingMore
                              ? const CupertinoActivityIndicator()
                              : CupertinoButton(
                                  onPressed: _loadMore,
                                  child: const Text('Load more'),
                                ),
                        ),
                      );
                    }
                    return _conversationTile(context, conversations[index]);
                  },
                  childCount:
                      conversations.length + (nextCursor != null ? 1 : 0),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
