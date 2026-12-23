import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'post_detail_screen.dart';
import 'post_image.dart';
import 'profile_screen.dart';
import 'user_avatar.dart';
import 'zino_colors.dart';

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen(
      {super.key,
      required this.api,
      required this.onSessionExpired,
      this.onFollowChanged});
  final SocialApi api;
  final VoidCallback onSessionExpired;
  final VoidCallback? onFollowChanged;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  final search = TextEditingController();
  final scroll = ScrollController();
  final busyUsernames = <String>{};
  Timer? debounce;
  List<UserProfile> users = [];
  List<PostItem> explorePosts = [];
  String? nextCursor;
  String query = '';
  String notice = '';
  bool loading = false, loadingMore = false, searched = false;
  int requestId = 0;

  @override
  void initState() {
    super.initState();
    scroll.addListener(_onScroll);
    _loadExplorePreview();
  }

  @override
  void dispose() {
    debounce?.cancel();
    scroll.removeListener(_onScroll);
    scroll.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> _loadExplorePreview() async {
    try {
      final page = await widget.api.explore();
      if (mounted) {
        setState(() => explorePosts = page.posts.take(8).toList());
      }
    } catch (_) {
      // Best-effort explore preview beneath search prompt.
    }
  }

  void _onScroll() {
    if (scroll.position.pixels >= scroll.position.maxScrollExtent - 300) {
      _loadMore();
    }
  }

  void _onChanged(String value) {
    debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      requestId++;
      setState(() {
        users = [];
        nextCursor = null;
        query = '';
        notice = '';
        searched = false;
        loading = false;
        loadingMore = false;
      });
      return;
    }
    debounce = Timer(const Duration(milliseconds: 350), () => _run(trimmed));
  }

  void _onSubmitted(String value) {
    debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _onChanged('');
      return;
    }
    _run(trimmed);
  }

  Future<void> _run(String trimmed) async {
    final id = ++requestId;
    if (mounted) {
      setState(() {
        query = trimmed;
        searched = true;
        loading = true;
        loadingMore = false;
        notice = '';
        users = [];
        nextCursor = null;
      });
    }
    try {
      final page = await widget.api.searchUsers(trimmed);
      if (!mounted || id != requestId) return;
      setState(() {
        users = page.users;
        nextCursor = page.nextCursor;
        loading = false;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted && id == requestId) {
        setState(() {
          notice = e.message;
          loading = false;
        });
      }
    } on SocialException catch (e) {
      if (mounted && id == requestId) {
        setState(() {
          notice = e.message;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted && id == requestId) {
        setState(() {
          notice = 'Could not search right now. Please try again.';
          loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    final cursor = nextCursor;
    if (cursor == null || loadingMore || loading || query.isEmpty) return;
    final id = requestId;
    setState(() => loadingMore = true);
    try {
      final page = await widget.api.searchUsers(query, cursor: cursor);
      if (!mounted || id != requestId) return;
      setState(() {
        users = [...users, ...page.users];
        nextCursor = page.nextCursor;
        loadingMore = false;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted && id == requestId) {
        setState(() {
          notice = e.message;
          loadingMore = false;
        });
      }
    } on SocialException catch (e) {
      if (mounted && id == requestId) {
        setState(() {
          notice = e.message;
          loadingMore = false;
        });
      }
    } catch (_) {
      if (mounted && id == requestId) {
        setState(() {
          notice = 'Could not load more people.';
          loadingMore = false;
        });
      }
    }
  }

  Future<void> _toggleFollow(UserProfile user) async {
    if (busyUsernames.contains(user.username)) return;
    final wasFollowing = user.isFollowing;
    setState(() {
      busyUsernames.add(user.username);
      notice = '';
    });
    try {
      if (wasFollowing || user.followRequested) {
        await widget.api.unfollow(user.username);
      } else {
        await widget.api.follow(user.username);
      }
      if (!mounted) return;
      setState(() {
        users = users
            .map((item) => item.username == user.username
                ? item.copyWith(
                    isFollowing: !wasFollowing &&
                        !user.followRequested &&
                        !user.isPrivate,
                    followRequested: !wasFollowing &&
                        !user.followRequested &&
                        user.isPrivate,
                    followerCount: wasFollowing
                        ? (item.followerCount > 0 ? item.followerCount - 1 : 0)
                        : (user.isPrivate || user.followRequested
                            ? item.followerCount
                            : item.followerCount + 1),
                  )
                : item)
            .toList();
      });
      widget.onFollowChanged?.call();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not update follow status.');
    } finally {
      if (mounted) setState(() => busyUsernames.remove(user.username));
    }
  }

  Future<void> _openProfile(String username) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.of(context).push(CupertinoPageRoute(
        builder: (_) => ProfileScreen(
            api: widget.api,
            username: username,
            onSessionExpired: widget.onSessionExpired)));
    if (mounted && query.isNotEmpty) _run(query);
  }

  Future<void> _openPost(PostItem post) async {
    await Navigator.of(context).push(CupertinoPageRoute(
      builder: (_) => PostDetailScreen(
        api: widget.api,
        postId: post.id,
        onSessionExpired: widget.onSessionExpired,
      ),
    ));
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
                  children: [
                    const ZinoMark(size: 28),
                    const SizedBox(width: 9),
                    Text(
                      'Discover',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.65,
                        color: palette.text,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                CupertinoTextField(
                  key: const ValueKey('discover-search'),
                  controller: search,
                  placeholder: 'Search people by username or name…',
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
                  textInputAction: TextInputAction.search,
                  onChanged: _onChanged,
                  onSubmitted: _onSubmitted,
                  decoration: BoxDecoration(
                    color: palette.surfaceSubtle,
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
              ],
            ),
          ),
          if (notice.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: ZinoPalette.coral.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    notice,
                    style:
                        const TextStyle(color: ZinoPalette.coral, fontSize: 14),
                  ),
                ),
              ),
            ),
          Expanded(child: _body(palette)),
        ],
      ),
    );
  }

  Widget _body(ZinoPalette palette) {
    if (!searched) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
            14, 14, 14, MediaQuery.of(context).padding.bottom + 24),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: palette.border),
            ),
            child: Column(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.surfaceSubtle,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(LucideIcons.search,
                      size: 22, color: palette.textMuted),
                ),
                const SizedBox(height: 12),
                Text(
                  'Find people to follow',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Search by username or display name. Tap a person to see their posts.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: palette.textMuted, fontSize: 13.5, height: 1.35),
                ),
              ],
            ),
          ),
          if (explorePosts.isNotEmpty) ...[
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Recent moments',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: palette.text,
                    ),
                  ),
                  GestureDetector(
                    onTap: _loadExplorePreview,
                    child: const Text(
                      'Refresh',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: ZinoPalette.coral,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: explorePosts.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 0.92,
              ),
              itemBuilder: (context, index) {
                final post = explorePosts[index];
                return GestureDetector(
                  onTap: () => _openPost(post),
                  child: Container(
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: palette.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: PostImage(
                            api: widget.api,
                            postId: post.id,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '@${post.authorUsername}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.text,
                                  ),
                                ),
                              ),
                              if (post.likeCount > 0) ...[
                                const SizedBox(width: 4),
                                Icon(LucideIcons.heart,
                                    size: 11, color: palette.textMuted),
                                const SizedBox(width: 2),
                                Text(
                                  '${post.likeCount}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      );
    }
    if (loading && users.isEmpty) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (users.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            notice.isEmpty ? 'No one matches “$query”.' : notice,
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.textMuted),
          ),
        ),
      );
    }
    return ListView(
      controller: scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
          14, 14, 14, MediaQuery.of(context).padding.bottom + 24),
      children: [
        Container(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < users.length; i++)
                _DiscoverTile(
                  palette: palette,
                  user: users[i],
                  busy: busyUsernames.contains(users[i].username),
                  showDivider: i < users.length - 1,
                  onOpen: () => _openProfile(users[i].username),
                  onToggleFollow: () => _toggleFollow(users[i]),
                ),
            ],
          ),
        ),
        if (nextCursor != null)
          Padding(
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
      ],
    );
  }
}

class _DiscoverTile extends StatelessWidget {
  const _DiscoverTile({
    required this.palette,
    required this.user,
    required this.busy,
    required this.showDivider,
    required this.onOpen,
    required this.onToggleFollow,
  });
  final ZinoPalette palette;
  final UserProfile user;
  final bool busy;
  final bool showDivider;
  final VoidCallback onOpen;
  final VoidCallback onToggleFollow;

  @override
  Widget build(BuildContext context) {
    final followers = user.followerCount == 1
        ? '1 follower'
        : '${user.followerCount} followers';
    final isSecondary = user.isFollowing || user.followRequested;
    return GestureDetector(
      key: ValueKey('discover-user-${user.username}'),
      behavior: HitTestBehavior.opaque,
      onTap: onOpen,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
        decoration: BoxDecoration(
          border: showDivider
              ? Border(bottom: BorderSide(color: palette.border))
              : null,
        ),
        child: Row(
          children: [
            UserAvatar(
              username: user.username,
              avatarUrl: user.avatarUrl,
              radius: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user.displayName.isEmpty
                        ? '@${user.username}'
                        : user.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: palette.text,
                    ),
                  ),
                  Text(
                    '@${user.username}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.textMuted, fontSize: 12.5),
                  ),
                  Text(
                    followers,
                    style: TextStyle(color: palette.textMuted, fontSize: 11.5),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (!user.isMe)
              CupertinoButton(
                key: ValueKey('discover-follow-${user.username}'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                minimumSize: const Size(0, 32),
                borderRadius: BorderRadius.circular(999),
                color: isSecondary ? palette.surfaceSubtle : ZinoPalette.coral,
                disabledColor: palette.surfaceSubtle,
                onPressed: busy ? null : onToggleFollow,
                child: busy
                    ? const CupertinoActivityIndicator(radius: 8)
                    : Text(
                        user.isFollowing
                            ? 'Following'
                            : user.followRequested
                                ? 'Requested'
                                : 'Follow',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color:
                              isSecondary ? palette.text : CupertinoColors.white,
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
