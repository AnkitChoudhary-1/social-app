import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'comments_screen.dart';
import 'messages_screen.dart';
import 'profile_screen.dart';
import 'time_format.dart';
import 'user_avatar.dart';
import 'post_image.dart';
import 'post_detail_screen.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen(
      {super.key,
      required this.api,
      required this.onSessionExpired,
      this.refreshSignal,
      this.messagesRefreshSignal});
  final SocialApi api;
  final VoidCallback onSessionExpired;
  final Listenable? refreshSignal;
  final Listenable? messagesRefreshSignal;

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

enum _FeedScope { following, explore }

class _FeedScreenState extends State<FeedScreen> {
  final search = TextEditingController();
  final scroll = ScrollController();
  _FeedScope scope = _FeedScope.following;
  int _loadVersion = 0;
  List<PostItem> posts = [];
  String? nextCursor;
  bool loading = true, loadingMore = false;
  int unreadMessages = 0;
  String notice = '';

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_onRefreshSignal);
    widget.messagesRefreshSignal?.addListener(_onMessagesRefreshSignal);
    scroll.addListener(_onScroll);
    _load(clear: true);
    _refreshMessageBadge();
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onRefreshSignal);
    widget.messagesRefreshSignal?.removeListener(_onMessagesRefreshSignal);
    scroll.removeListener(_onScroll);
    scroll.dispose();
    search.dispose();
    super.dispose();
  }

  void _onRefreshSignal() {
    if (mounted) _load(clear: true);
  }

  void _onMessagesRefreshSignal() {
    if (mounted) _refreshMessageBadge();
  }

  Future<void> _refreshMessageBadge() async {
    try {
      final count = await widget.api.unreadMessages();
      if (mounted) setState(() => unreadMessages = count);
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      // The badge is best-effort; Messages loads its own list.
    }
  }

  Future<void> _openMessages() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.of(context).push(CupertinoPageRoute(
      builder: (_) => MessagesScreen(
        api: widget.api,
        onSessionExpired: widget.onSessionExpired,
      ),
    ));
    if (mounted) _refreshMessageBadge();
  }

  void _onScroll() {
    if (scroll.position.pixels >= scroll.position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  Future<PostPage> _fetchPage({String? cursor}) {
    return scope == _FeedScope.explore
        ? widget.api.explore(cursor: cursor)
        : widget.api.feed(cursor: cursor);
  }

  void _selectScope(_FeedScope? next) {
    if (next == null || next == scope) return;
    setState(() => scope = next);
    _load(clear: true);
  }

  Future<void> _load({bool clear = false}) async {
    if (loading && !clear) return;
    final version = ++_loadVersion;
    if (mounted) {
      setState(() {
        loading = true;
        loadingMore = false;
        notice = '';
        if (clear) {
          posts = [];
          nextCursor = null;
        }
      });
    }
    try {
      final page = await _fetchPage();
      if (!mounted || version != _loadVersion) return;
      setState(() {
        posts = page.posts;
        nextCursor = page.nextCursor;
        loading = false;
      });
    } on SessionExpired {
      if (mounted && version == _loadVersion) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted && version == _loadVersion) {
        setState(() {
          notice = e.message;
          loading = false;
        });
      }
    } on SocialException catch (e) {
      if (mounted && version == _loadVersion) {
        setState(() {
          notice = e.message;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted && version == _loadVersion) {
        setState(() {
          notice = 'Could not load your feed. Please try again.';
          loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    final cursor = nextCursor;
    if (cursor == null || loadingMore) return;
    final version = _loadVersion;
    setState(() => loadingMore = true);
    try {
      final page = await _fetchPage(cursor: cursor);
      if (!mounted || version != _loadVersion) return;
      setState(() {
        posts = [...posts, ...page.posts];
        nextCursor = page.nextCursor;
      });
    } on SessionExpired {
      if (mounted && version == _loadVersion) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted && version == _loadVersion) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted && version == _loadVersion) setState(() => notice = e.message);
    } catch (_) {
      if (mounted && version == _loadVersion) {
        setState(() => notice = 'Could not load more posts.');
      }
    } finally {
      if (mounted && version == _loadVersion) setState(() => loadingMore = false);
    }
  }

  Future<void> _openProfile(String username) async {
    final value = username.trim();
    if (value.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.of(context).push(CupertinoPageRoute(
        builder: (_) => ProfileScreen(
            api: widget.api,
            username: value,
            onSessionExpired: widget.onSessionExpired)));
    if (mounted) _load(clear: true);
  }

  Future<void> _toggleLike(PostItem post) async {
    final wasLiked = post.liked;
    _replacePost(post.copyWith(
      liked: !wasLiked,
      likeCount: wasLiked ? post.likeCount - 1 : post.likeCount + 1,
    ));
    try {
      if (wasLiked) {
        await widget.api.unlikePost(post.id);
      } else {
        await widget.api.likePost(post.id);
      }
    } on SessionExpired {
      _replacePost(post);
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      _replacePost(post);
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      _replacePost(post);
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      _replacePost(post);
      if (mounted) setState(() => notice = 'Could not update the like.');
    }
  }

  Future<void> _toggleBookmark(PostItem post) async {
    final wasSaved = post.bookmarked;
    _replacePost(post.copyWith(bookmarked: !wasSaved));
    try {
      if (wasSaved) {
        await widget.api.unbookmarkPost(post.id);
      } else {
        await widget.api.bookmarkPost(post.id);
      }
    } on SessionExpired {
      _replacePost(post);
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      _replacePost(post);
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      _replacePost(post);
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      _replacePost(post);
      if (mounted) setState(() => notice = 'Could not update saved state.');
    }
  }

  void _replacePost(PostItem post) {
    if (!mounted) return;
    final index = posts.indexWhere((item) => item.id == post.id);
    if (index < 0) return;
    setState(() => posts[index] = post);
  }

  Future<void> _openComments(PostItem post) async {
    await Navigator.of(context).push(CupertinoPageRoute(
        builder: (_) => CommentsScreen(
              api: widget.api,
              post: post,
              onSessionExpired: widget.onSessionExpired,
              onCountChanged: (count) {
                final current = posts.where((item) => item.id == post.id);
                if (current.isEmpty) return;
                _replacePost(
                    current.first.copyWith(commentCount: count));
              },
            )));
  }

  @override
  Widget build(BuildContext context) {
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('Feed'),
        trailing: Semantics(
          button: true,
          label: unreadMessages > 0
              ? 'Messages, $unreadMessages unread'
              : 'Messages',
          child: CupertinoButton(
            key: const ValueKey('open-messages'),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            onPressed: _openMessages,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(CupertinoIcons.chat_bubble),
                if (unreadMessages > 0)
                  Positioned(
                    right: -6,
                    top: -4,
                    child: Container(
                      key: const ValueKey('messages-badge'),
                      constraints:
                          const BoxConstraints(minWidth: 14, minHeight: 14),
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: CupertinoColors.systemRed.resolveFrom(context),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        unreadMessages > 99 ? '99+' : '$unreadMessages',
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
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
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Column(
                  children: [
                    CupertinoSearchTextField(
                      key: const ValueKey('find-user'),
                      controller: search,
                      placeholder: 'Find someone by username',
                      onSubmitted: _openProfile,
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: CupertinoSlidingSegmentedControl<_FeedScope>(
                        key: const ValueKey('feed-scope'),
                        groupValue: scope,
                        onValueChanged: _selectScope,
                        children: const {
                          _FeedScope.following: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 12),
                            child: Text('Following'),
                          ),
                          _FeedScope.explore: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 12),
                            child: Text('Explore'),
                          ),
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (notice.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Semantics(liveRegion: true, child: Text(notice)),
                ),
              ),
            if (loading && posts.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CupertinoActivityIndicator()),
              )
            else if (posts.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(CupertinoIcons.photo_camera, size: 42),
                      const SizedBox(height: 12),
                      const Text(
                        'Your feed is empty',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        scope == _FeedScope.explore
                            ? 'No posts yet. Share the first photo from the Create tab.'
                            : 'Follow people by username above, switch to Explore, or share your first photo from the Create tab.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted),
                      ),
                      const SizedBox(height: 12),
                      CupertinoButton(
                        onPressed: () => _load(clear: true),
                        child: const Text('Refresh'),
                      ),
                    ],
                  ),
                ),
              )
            else
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => PostCard(
                    api: widget.api,
                    post: posts[index],
                    onOpenPost: (p) async {
                      await Navigator.of(context).push(CupertinoPageRoute(builder: (_) => PostDetailScreen(
                        api: widget.api, postId: p.id, onSessionExpired: widget.onSessionExpired)));
                      if (mounted) _load(clear: true);
                    },
                    onOpenProfile: _openProfile,
                    onToggleLike: _toggleLike,
                    onToggleBookmark: _toggleBookmark,
                    onOpenComments: _openComments,
                  ),
                  childCount: posts.length,
                ),
              ),
            if (nextCursor != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: CupertinoButton(
                    onPressed: loadingMore ? null : _loadMore,
                    child: loadingMore
                        ? const CupertinoActivityIndicator()
                        : const Text('Load more'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class PostCard extends StatelessWidget {
  const PostCard({
    super.key,
    required this.api,
    required this.post,
    required this.onOpenProfile,
    required this.onToggleLike,
    this.onToggleBookmark,
    required this.onOpenComments,
    this.onOpenPost,
  });
  final PostItem post;
  final SocialApi api;
  final ValueChanged<PostItem>? onOpenPost;
  final ValueChanged<String> onOpenProfile;
  final ValueChanged<PostItem> onToggleLike;
  final ValueChanged<PostItem>? onToggleBookmark;
  final ValueChanged<PostItem> onOpenComments;

  @override
  Widget build(BuildContext context) {
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    return Container(
      padding: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        border: Border(
          bottom:
              BorderSide(color: CupertinoColors.separator.resolveFrom(context)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onOpenProfile(post.authorUsername),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Row(
                children: [
                  UserAvatar(
                    username: post.authorUsername,
                    avatarUrl: post.authorAvatarUrl,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          post.authorDisplayName.isEmpty
                              ? '@${post.authorUsername}'
                              : post.authorDisplayName,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text('@${post.authorUsername}',
                            style: TextStyle(color: muted, fontSize: 13)),
                      ],
                    ),
                  ),
                  Text(relativeTime(post.createdAt),
                      style: TextStyle(color: muted, fontSize: 12)),
                ],
              ),
            ),
          ),
          GestureDetector(
            onTap: onOpenPost == null ? null : () => onOpenPost!(post),
            child: AspectRatio(
            aspectRatio: 1,
            child: PostImage(api: api, postId: post.id),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 2),
            child: Row(
              children: [
                _PostAction(
                  key: ValueKey('like-${post.id}'),
                  icon: post.liked
                      ? CupertinoIcons.heart_fill
                      : CupertinoIcons.heart,
                  color: post.liked
                      ? CupertinoColors.systemRed.resolveFrom(context)
                      : CupertinoColors.label.resolveFrom(context),
                  label: '${post.likeCount}',
                  semanticsLabel:
                      post.liked ? 'Unlike post' : 'Like post',
                  onTap: () => onToggleLike(post),
                ),
                const SizedBox(width: 6),
                _PostAction(
                  key: ValueKey('comments-${post.id}'),
                  icon: CupertinoIcons.chat_bubble,
                  color: CupertinoColors.label.resolveFrom(context),
                  label: '${post.commentCount}',
                  semanticsLabel: 'Comments',
                  onTap: () => onOpenComments(post),
                ),
                const Spacer(),
                if (onToggleBookmark != null)
                  _PostAction(
                    key: ValueKey('bookmark-${post.id}'),
                    icon: post.bookmarked
                        ? CupertinoIcons.bookmark_fill
                        : CupertinoIcons.bookmark,
                    color: CupertinoColors.label.resolveFrom(context),
                    label: '',
                    semanticsLabel:
                        post.bookmarked ? 'Remove bookmark' : 'Save post',
                    onTap: () => onToggleBookmark!(post),
                  ),
              ],
            ),
          ),
          if (post.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '@${post.authorUsername} ',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: post.caption),
                  ],
                ),
              ),
            ),
          if (onOpenPost != null) CupertinoButton(
            key: ValueKey('open-post-${post.id}'),
            onPressed: () => onOpenPost!(post), child: const Text('View post and likes')),
        ],
      ),
    );
  }
}

class _PostAction extends StatelessWidget {
  const _PostAction({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.semanticsLabel,
    required this.onTap,
  });
  final IconData icon;
  final Color color;
  final String label;
  final String semanticsLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: semanticsLabel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 24, color: color),
                const SizedBox(width: 6),
                Text(label,
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: color)),
              ],
            ),
          ),
        ),
      );
}
