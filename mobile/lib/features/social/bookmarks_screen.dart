import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'comments_screen.dart';
import 'post_card.dart';
import 'post_detail_screen.dart';
import 'post_image.dart';
import 'profile_screen.dart';
import 'zino_colors.dart';

class BookmarksScreen extends StatefulWidget {
  const BookmarksScreen({
    super.key,
    required this.api,
    required this.onSessionExpired,
  });
  final SocialApi api;
  final VoidCallback onSessionExpired;

  @override
  State<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends State<BookmarksScreen> {
  List<PostItem> posts = [];
  String? nextCursor;
  bool loading = true, loadingMore = false, gridView = false;
  String notice = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      notice = '';
    });
    try {
      final page = await widget.api.bookmarks();
      if (!mounted) return;
      setState(() {
        posts = page.posts;
        nextCursor = page.nextCursor;
        loading = false;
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
          notice = 'Could not load saved posts.';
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
      final page = await widget.api.bookmarks(cursor: cursor);
      if (!mounted) return;
      setState(() {
        posts = [...posts, ...page.posts];
        nextCursor = page.nextCursor;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not load more posts.');
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  void _replacePost(PostItem post) {
    final index = posts.indexWhere((item) => item.id == post.id);
    if (index < 0 || !mounted) return;
    setState(() => posts[index] = post);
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
    } catch (_) {
      _replacePost(post);
    }
  }

  Future<void> _toggleBookmark(PostItem post) async {
    final wasSaved = post.bookmarked;
    if (wasSaved) {
      setState(() => posts = posts.where((item) => item.id != post.id).toList());
    }
    try {
      if (wasSaved) {
        await widget.api.unbookmarkPost(post.id);
      } else {
        await widget.api.bookmarkPost(post.id);
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      await _load();
    }
  }

  Widget _viewToggle(ZinoPalette palette) {
    Widget btn(IconData icon, bool isGrid, String label) {
      final active = gridView == isGrid;
      return Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => gridView = isGrid),
          child: Container(
            width: 30,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? palette.surface : const Color(0x00000000),
              borderRadius: BorderRadius.circular(7),
              boxShadow: active
                  ? const [
                      BoxShadow(
                        color: Color(0x14181224),
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
            child: Icon(
              icon,
              size: 15,
              color: active ? palette.text : palette.textMuted,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          btn(LucideIcons.list, false, 'List view'),
          btn(LucideIcons.layout_grid, true, 'Grid view'),
        ],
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
            padding: EdgeInsets.fromLTRB(16, topPad + 12, 16, 12),
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border(bottom: BorderSide(color: palette.border)),
            ),
            child: Row(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).maybePop(),
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.surfaceSubtle,
                      shape: BoxShape.circle,
                      border: Border.all(color: palette.border),
                    ),
                    child: Icon(LucideIcons.chevron_left,
                        size: 18, color: palette.text),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  'Saved posts',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.35,
                    color: palette.text,
                  ),
                ),
                if (posts.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    '· ${posts.length}',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textMuted,
                    ),
                  ),
                ],
                const Spacer(),
                _viewToggle(palette),
              ],
            ),
          ),
          Expanded(
            child: loading && posts.isEmpty
                ? const Center(child: CupertinoActivityIndicator())
                : CustomScrollView(
                    scrollCacheExtent: const ScrollCacheExtent.pixels(900),
                    slivers: [
                      CupertinoSliverRefreshControl(onRefresh: _load),
                      if (notice.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color:
                                    ZinoPalette.coral.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                notice,
                                style: const TextStyle(
                                    color: ZinoPalette.coral, fontSize: 13.5),
                              ),
                            ),
                          ),
                        ),
                      if (!loading && posts.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(LucideIcons.bookmark,
                                    size: 40, color: palette.textMuted),
                                const SizedBox(height: 10),
                                Text(
                                  'No saved posts yet.',
                                  style: TextStyle(
                                    color: palette.textMuted,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (gridView)
                        SliverPadding(
                          padding: const EdgeInsets.all(12),
                          sliver: SliverGrid(
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 10,
                              childAspectRatio: 0.85,
                            ),
                            delegate: SliverChildBuilderDelegate(
                              (context, index) {
                                final post = posts[index];
                                return GestureDetector(
                                  onTap: () => Navigator.of(context).push(
                                    CupertinoPageRoute(
                                      builder: (_) => PostDetailScreen(
                                        api: widget.api,
                                        postId: post.id,
                                        onSessionExpired:
                                            widget.onSessionExpired,
                                      ),
                                    ),
                                  ),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: palette.surface,
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(color: palette.border),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: PostImage(
                                            api: widget.api,
                                            postId: post.id,
                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              10, 7, 8, 8),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  '@${post.authorUsername}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                    color: palette.text,
                                                  ),
                                                ),
                                              ),
                                              GestureDetector(
                                                behavior:
                                                    HitTestBehavior.opaque,
                                                onTap: () =>
                                                    _toggleBookmark(post),
                                                child: const Icon(
                                                  LucideIcons.bookmark,
                                                  size: 16,
                                                  color: ZinoPalette.coral,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                              childCount: posts.length,
                            ),
                          ),
                        )
                      else
                        SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, index) => PostCard(
                              api: widget.api,
                              post: posts[index],
                              allowFullScreenImage: true,
                              onOpenProfile: (u) => Navigator.of(context).push(
                                CupertinoPageRoute(
                                  builder: (_) => ProfileScreen(
                                    api: widget.api,
                                    username: u,
                                    onSessionExpired: widget.onSessionExpired,
                                  ),
                                ),
                              ),
                              onToggleLike: _toggleLike,
                              onToggleBookmark: _toggleBookmark,
                              onShareCountChanged: (count) => _replacePost(
                                  posts[index].copyWith(shareCount: count)),
                              onPostChanged: _replacePost,
                              onPostDeleted: (deleted) {
                                if (!mounted) return;
                                setState(() => posts = posts
                                    .where((item) => item.id != deleted.id)
                                    .toList());
                              },
                              onOpenComments: (p) => CommentsScreen.show(
                                context,
                                api: widget.api,
                                post: p,
                                onSessionExpired: widget.onSessionExpired,
                                onCountChanged: (count) => _replacePost(
                                    p.copyWith(commentCount: count)),
                              ),
                              onSessionExpired: widget.onSessionExpired,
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
                                  : const Text(
                                      'Load more',
                                      style:
                                          TextStyle(color: ZinoPalette.coral),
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
