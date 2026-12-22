import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'profile_screen.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen(
      {super.key,
      required this.api,
      required this.onSessionExpired,
      this.refreshSignal});
  final SocialApi api;
  final VoidCallback onSessionExpired;
  final Listenable? refreshSignal;

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  final search = TextEditingController();
  final scroll = ScrollController();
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
    search.dispose();
    super.dispose();
  }

  void _onRefreshSignal() {
    if (mounted) _load(clear: true);
  }

  void _onScroll() {
    if (scroll.position.pixels >= scroll.position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  Future<void> _load({bool clear = false}) async {
    if (loading && !clear) return;
    if (mounted) {
      setState(() {
        loading = true;
        notice = '';
        if (clear) {
          posts = [];
          nextCursor = null;
        }
      });
    }
    try {
      final page = await widget.api.feed();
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
          notice = 'Could not load your feed. Please try again.';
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
      final page = await widget.api.feed(cursor: cursor);
      if (!mounted) return;
      setState(() {
        posts = [...posts, ...page.posts];
        nextCursor = page.nextCursor;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not load more posts.');
    } finally {
      if (mounted) setState(() => loadingMore = false);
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

  @override
  Widget build(BuildContext context) {
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Feed'),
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
                child: CupertinoSearchTextField(
                  key: const ValueKey('find-user'),
                  controller: search,
                  placeholder: 'Find someone by username',
                  onSubmitted: _openProfile,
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
                        'Follow people by username above, or share your first photo from the Create tab.',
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
                    post: posts[index],
                    onOpenProfile: _openProfile,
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
  const PostCard({super.key, required this.post, required this.onOpenProfile});
  final PostItem post;
  final ValueChanged<String> onOpenProfile;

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
                  UserAvatar(username: post.authorUsername),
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
          AspectRatio(
            aspectRatio: 1,
            child: Image.network(
              post.imageUrl,
              fit: BoxFit.cover,
              loadingBuilder: (context, child, progress) => progress == null
                  ? child
                  : Container(
                      color: CupertinoColors.systemGrey6.resolveFrom(context),
                      alignment: Alignment.center,
                      child: const CupertinoActivityIndicator(),
                    ),
              errorBuilder: (_, __, ___) => Container(
                color: CupertinoColors.systemGrey5.resolveFrom(context),
                alignment: Alignment.center,
                child: const Icon(CupertinoIcons.photo, size: 36),
              ),
            ),
          ),
          if (post.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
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
        ],
      ),
    );
  }
}

String relativeTime(DateTime? time) {
  if (time == null) return '';
  final difference = DateTime.now().toUtc().difference(time.toUtc());
  if (difference.isNegative || difference.inMinutes < 1) return 'now';
  if (difference.inHours < 1) return '${difference.inMinutes}m';
  if (difference.inDays < 1) return '${difference.inHours}h';
  if (difference.inDays < 7) return '${difference.inDays}d';
  return '${time.toLocal().year}-${time.toLocal().month.toString().padLeft(2, '0')}-${time.toLocal().day.toString().padLeft(2, '0')}';
}
