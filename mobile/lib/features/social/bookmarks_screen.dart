import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'comments_screen.dart';
import 'post_card.dart';
import 'profile_screen.dart';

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
  bool loading = true, loadingMore = false;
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

  @override
  Widget build(BuildContext context) {
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(middle: Text('Saved')),
      child: SafeArea(
        child: loading && posts.isEmpty
            ? const Center(child: CupertinoActivityIndicator())
            : CustomScrollView(
                scrollCacheExtent: const ScrollCacheExtent.pixels(900),
                slivers: [
                  CupertinoSliverRefreshControl(onRefresh: _load),
                  if (notice.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(notice),
                      ),
                    ),
                  if (!loading && posts.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Text('No saved posts yet.',
                            style: TextStyle(color: muted)),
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
                            onCountChanged: (count) =>
                                _replacePost(p.copyWith(commentCount: count)),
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
                              : const Text('Load more'),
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
    );
  }
}
