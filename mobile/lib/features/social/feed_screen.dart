import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'comments_screen.dart';
import 'messages_screen.dart';
import 'post_card.dart';
import 'post_detail_screen.dart';
import 'profile_screen.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen(
      {super.key,
      required this.api,
      required this.onSessionExpired,
      this.refreshSignal,
      this.messagesRefreshSignal,
      this.onOpenDiscover});
  final SocialApi api;
  final VoidCallback onSessionExpired;
  final Listenable? refreshSignal;
  final Listenable? messagesRefreshSignal;
  final VoidCallback? onOpenDiscover;

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

enum _FeedScope { following, explore }

class _FeedScreenState extends State<FeedScreen> {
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
      _maybeLoadMore();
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
    if (cursor == null || loadingMore || loading) return;
    final version = _loadVersion;
    setState(() => loadingMore = true);
    try {
      final page = await _fetchPage(cursor: cursor);
      if (!mounted || version != _loadVersion) return;
      setState(() {
        posts = [...posts, ...page.posts];
        nextCursor = page.posts.isEmpty ? null : page.nextCursor;
      });
      _maybeLoadMore();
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
      if (mounted && version == _loadVersion) {
        setState(() => loadingMore = false);
      }
    }
  }

  void _maybeLoadMore() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !scroll.hasClients ||
          nextCursor == null ||
          loading ||
          loadingMore) {
        return;
      }
      if (scroll.position.maxScrollExtent - scroll.position.pixels < 400) {
        _loadMore();
      }
    });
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
                _replacePost(current.first.copyWith(commentCount: count));
              },
            )));
  }

  Widget _messagesButton(BuildContext context) {
    return Semantics(
      button: true,
      label: unreadMessages > 0
          ? 'Messages, $unreadMessages unread'
          : 'Messages',
      child: CupertinoButton(
        key: const ValueKey('open-messages'),
        padding: const EdgeInsets.all(4),
        onPressed: _openMessages,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            const Icon(CupertinoIcons.chat_bubble, size: 24),
            if (unreadMessages > 0)
              Positioned(
                right: -6,
                top: -4,
                child: Container(
                  key: const ValueKey('messages-badge'),
                  constraints:
                      const BoxConstraints(minWidth: 15, minHeight: 15),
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
    );
  }

  Widget _emptyState(BuildContext context, Color muted) {
    final following = scope == _FeedScope.following;
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 48),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              following
                  ? CupertinoIcons.person_2
                  : CupertinoIcons.photo_on_rectangle,
              size: 44,
              color: muted,
            ),
            const SizedBox(height: 14),
            const Text(
              'Your feed is empty',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              following
                  ? 'Follow people from Discover to see their photos here, or switch to Explore.'
                  : 'No posts yet. Share the first photo from the Create tab.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 14, height: 1.35),
            ),
            const SizedBox(height: 16),
            if (following && widget.onOpenDiscover != null)
              CupertinoButton.filled(
                key: const ValueKey('empty-find-people'),
                onPressed: widget.onOpenDiscover,
                child: const Text('Find people'),
              )
            else
              CupertinoButton(
                key: const ValueKey('empty-refresh'),
                onPressed: () => _load(clear: true),
                child: const Text('Refresh'),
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
      child: CustomScrollView(
        controller: scroll,
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: const Text('Feed'),
            trailing: _messagesButton(context),
          ),
          CupertinoSliverRefreshControl(
            onRefresh: () => _load(clear: true),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: CupertinoSlidingSegmentedControl<_FeedScope>(
                key: const ValueKey('feed-scope'),
                groupValue: scope,
                onValueChanged: _selectScope,
                children: const {
                  _FeedScope.following: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    child: Text('Following'),
                  ),
                  _FeedScope.explore: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                    child: Text('Explore'),
                  ),
                },
              ),
            ),
          ),
          if (notice.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: CupertinoColors.systemRed.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      notice,
                      style: TextStyle(
                        color: CupertinoColors.systemRed.resolveFrom(context),
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (loading && posts.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CupertinoActivityIndicator()),
            )
          else if (posts.isEmpty)
            _emptyState(context, muted)
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) => PostCard(
                  api: widget.api,
                  post: posts[index],
                  onOpenPost: (p) async {
                    await Navigator.of(context).push(CupertinoPageRoute(
                        builder: (_) => PostDetailScreen(
                            api: widget.api,
                            postId: p.id,
                            onSessionExpired: widget.onSessionExpired)));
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
          if (loadingMore)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CupertinoActivityIndicator()),
              ),
            )
          else
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
        ],
      ),
    );
  }
}
