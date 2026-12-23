import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'comments_screen.dart';
import 'post_card.dart';
import 'people_screen.dart';
import 'profile_screen.dart';

class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({
    super.key,
    required this.api,
    required this.postId,
    required this.onSessionExpired,
  });
  final SocialApi api;
  final String postId;
  final VoidCallback onSessionExpired;

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  PostItem? post;
  String notice = '';
  bool loading = true, busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      await action();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) {
        setState(
            () => notice = 'Could not complete the request. Please try again.');
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          loading = false;
        });
      }
    }
  }

  Future<void> _load() => _run(() async {
        final loaded = await widget.api.post(widget.postId);
        if (mounted) setState(() => post = loaded);
      });

  @override
  Widget build(BuildContext context) {
    final current = post;
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(middle: Text('Post')),
      child: SafeArea(
        child: loading
            ? const Center(child: CupertinoActivityIndicator())
            : ListView(
                children: [
                  if (notice.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(notice),
                    ),
                  if (current == null)
                    CupertinoButton(
                      onPressed: busy ? null : _load,
                      child: const Text('Retry'),
                    )
                  else ...[
                    PostCard(
                      api: widget.api,
                      post: current,
                      allowFullScreenImage: true,
                      onSessionExpired: widget.onSessionExpired,
                      onShareCountChanged: (count) {
                        if (mounted) {
                          setState(
                              () => post = post?.copyWith(shareCount: count));
                        }
                      },
                      onPostChanged: (updated) {
                        if (mounted) setState(() => post = updated);
                      },
                      onPostDeleted: (_) {
                        if (mounted) Navigator.pop(context);
                      },
                      onOpenProfile: (u) => Navigator.of(context).push(
                        CupertinoPageRoute(
                          builder: (_) => ProfileScreen(
                            api: widget.api,
                            username: u,
                            onSessionExpired: widget.onSessionExpired,
                          ),
                        ),
                      ),
                      onToggleLike: (_) => _run(() async {
                        if (current.liked) {
                          await widget.api.unlikePost(current.id);
                        } else {
                          await widget.api.likePost(current.id);
                        }
                        final updated = await widget.api.post(current.id);
                        if (mounted) setState(() => post = updated);
                      }),
                      onToggleBookmark: (_) => _run(() async {
                        if (current.bookmarked) {
                          await widget.api.unbookmarkPost(current.id);
                        } else {
                          await widget.api.bookmarkPost(current.id);
                        }
                        final updated = await widget.api.post(current.id);
                        if (mounted) setState(() => post = updated);
                      }),
                      onOpenComments: (_) async {
                        await CommentsScreen.show(
                          context,
                          api: widget.api,
                          post: current,
                          onSessionExpired: widget.onSessionExpired,
                        );
                        if (mounted) _load();
                      },
                    ),
                    CupertinoButton(
                      onPressed: () => PeopleScreen.showLikes(
                        context,
                        api: widget.api,
                        postId: current.id,
                        onSessionExpired: widget.onSessionExpired,
                      ),
                      child: Text('View likes (${current.likeCount})'),
                    ),
                    if (busy) const Center(child: CupertinoActivityIndicator()),
                  ],
                ],
              ),
      ),
    );
  }
}
