import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'comments_screen.dart';
import 'create_post_screen.dart';
import 'post_card.dart';
import 'profile_screen.dart';
import 'zino_colors.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen(
      {super.key,
      required this.api,
      required this.onSessionExpired,
      this.refreshSignal,
      this.onOpenDiscover,
      this.onOpenCreate});
  final SocialApi api;
  final VoidCallback onSessionExpired;
  final Listenable? refreshSignal;
  final VoidCallback? onOpenDiscover;
  final VoidCallback? onOpenCreate;

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  final scroll = ScrollController();
  int _loadVersion = 0;
  List<PostItem> posts = [];
  String? nextCursor;
  bool loading = true, loadingMore = false;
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

  Future<void> _openCreate() async {
    if (widget.onOpenCreate != null) {
      widget.onOpenCreate!();
      return;
    }
    await Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (ctx) => CreatePostScreen(
          api: widget.api,
          showCloseButton: true,
          onPosted: () {
            Navigator.of(ctx).pop();
            _load(clear: true);
          },
          onSessionExpired: widget.onSessionExpired,
        ),
      ),
    );
  }

  void _onScroll() {
    if (scroll.position.pixels >= scroll.position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  Future<PostPage> _fetchPage({String? cursor}) {
    return widget.api.explore(cursor: cursor);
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

  Future<void> _toggleFollowAuthor(PostItem post) async {
    final username = post.authorUsername;
    final wasRequested = post.authorFollowRequested;
    if (wasRequested) {
      _updateAuthorFollow(username, following: false, requested: false);
      try {
        await widget.api.unfollow(username);
      } on SessionExpired {
        _updateAuthorFollow(username, following: false, requested: true);
        if (mounted) widget.onSessionExpired();
      } catch (_) {
        _updateAuthorFollow(username, following: false, requested: true);
        if (mounted) setState(() => notice = 'Could not update follow status.');
      }
      return;
    }
    _updateAuthorFollow(username, following: true, requested: false);
    try {
      await widget.api.follow(username);
      final updated = await widget.api.profile(username);
      if (mounted) {
        _updateAuthorFollow(
          username,
          following: updated.isFollowing,
          requested: updated.followRequested,
        );
      }
    } on SessionExpired {
      _updateAuthorFollow(username, following: false, requested: false);
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      _updateAuthorFollow(username, following: false, requested: false);
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      _updateAuthorFollow(username, following: false, requested: false);
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      _updateAuthorFollow(username, following: false, requested: false);
      if (mounted) setState(() => notice = 'Could not update follow status.');
    }
  }

  void _updateAuthorFollow(
    String username, {
    required bool following,
    required bool requested,
  }) {
    if (!mounted) return;
    setState(() {
      posts = posts
          .map((item) => item.authorUsername == username
              ? item.copyWith(
                  authorIsFollowing: following,
                  authorFollowRequested: requested,
                )
              : item)
          .toList();
    });
  }

  void _replacePost(PostItem post) {
    if (!mounted) return;
    final index = posts.indexWhere((item) => item.id == post.id);
    if (index < 0) return;
    setState(() => posts[index] = post);
  }

  Future<void> _openComments(PostItem post) async {
    await CommentsScreen.show(
      context,
      api: widget.api,
      post: post,
      onSessionExpired: widget.onSessionExpired,
      onCountChanged: (count) {
        final current = posts.where((item) => item.id == post.id);
        if (current.isEmpty) return;
        _replacePost(current.first.copyWith(commentCount: count));
      },
    );
  }

  Widget _createButton(BuildContext context, ZinoPalette palette) {
    return Semantics(
      button: true,
      label: 'New post',
      child: GestureDetector(
        key: const ValueKey('open-create'),
        behavior: HitTestBehavior.opaque,
        onTap: _openCreate,
        child: Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.surfaceSubtle,
            shape: BoxShape.circle,
            border: Border.all(color: palette.border),
          ),
          child: Icon(LucideIcons.plus, size: 18, color: palette.text),
        ),
      ),
    );
  }

  Widget _emptyState(BuildContext context, Color muted) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 48),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              LucideIcons.images,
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
              'No posts yet. Tap + at the top right to share the first photo.',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 14, height: 1.35),
            ),
            const SizedBox(height: 16),
            if (widget.onOpenDiscover != null)
              CupertinoButton(
                key: const ValueKey('empty-find-people'),
                color: ZinoPalette.coral,
                borderRadius: BorderRadius.circular(12),
                onPressed: widget.onOpenDiscover,
                child: const Text(
                  'Find people',
                  style: TextStyle(
                    color: CupertinoColors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            else
              CupertinoButton(
                key: const ValueKey('empty-refresh'),
                onPressed: () => _load(clear: true),
                child: const Text(
                  'Refresh',
                  style: TextStyle(color: ZinoPalette.coral),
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
                          'Feed',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.65,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                    _createButton(context, palette),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: CustomScrollView(
              controller: scroll,
              scrollCacheExtent: const ScrollCacheExtent.pixels(900),
              slivers: [
                CupertinoSliverRefreshControl(
                  onRefresh: () => _load(clear: true),
                ),
                if (notice.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      child: Container(
                        width: double.infinity,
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
                              color: ZinoPalette.coral,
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
                  _emptyState(context, palette.textMuted)
                else
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => PostCard(
                        api: widget.api,
                        post: posts[index],
                        allowFullScreenImage: true,
                        onOpenProfile: _openProfile,
                        onToggleLike: _toggleLike,
                        onToggleBookmark: _toggleBookmark,
                        onToggleFollow: _toggleFollowAuthor,
                        onShareCountChanged: (count) => _replacePost(
                            posts[index].copyWith(shareCount: count)),
                        onPostChanged: _replacePost,
                        onPostDeleted: (deleted) {
                          if (!mounted) return;
                          setState(() => posts = posts
                              .where((item) => item.id != deleted.id)
                              .toList());
                        },
                        onOpenComments: _openComments,
                        onSessionExpired: widget.onSessionExpired,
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
