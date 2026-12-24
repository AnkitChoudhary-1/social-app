import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'bookmarks_screen.dart';
import 'chat_screen.dart';
import 'post_detail_screen.dart';
import 'post_image.dart';
import 'people_screen.dart';
import 'follow_list_screen.dart';
import 'sessions_screen.dart';
import 'user_avatar.dart';
import 'zino_colors.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen(
      {super.key,
      required this.api,
      required this.onSessionExpired,
      this.username,
      this.refreshSignal});
  final SocialApi api;
  final VoidCallback onSessionExpired;
  final String? username;
  final Listenable? refreshSignal;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  UserProfile? profile;
  List<PostItem> posts = [];
  String? nextCursor;
  bool loading = true, loadingMore = false, busy = false, messaging = false;
  String notice = '';

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_onRefreshSignal);
    _load();
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.username != widget.username) {
      profile = null;
      posts = [];
      nextCursor = null;
      _load();
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onRefreshSignal);
    super.dispose();
  }

  void _onRefreshSignal() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        notice = '';
      });
    }
    try {
      final loaded = widget.username == null
          ? await widget.api.me()
          : await widget.api.profile(widget.username!);
      final page = loaded.canViewContent
          ? await widget.api.userPosts(loaded.username)
          : const PostPage(posts: []);
      if (!mounted) return;
      setState(() {
        profile = loaded;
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
          notice = 'Could not load this profile. Please try again.';
          loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    final current = profile;
    final cursor = nextCursor;
    if (current == null || cursor == null || loadingMore) return;
    setState(() => loadingMore = true);
    try {
      final page = await widget.api.userPosts(current.username, cursor: cursor);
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

  Future<void> _toggleFollow() async {
    final current = profile;
    if (current == null || busy) return;
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      if (current.isFollowing || current.followRequested) {
        await widget.api.unfollow(current.username);
      } else {
        await widget.api.follow(current.username);
      }
      final updated = await widget.api.profile(current.username);
      if (mounted) { setState(() => profile = updated); await _load(); }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => notice = 'Could not update follow status.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _messageUser() async {
    final current = profile;
    if (current == null || messaging) return;
    setState(() {
      messaging = true;
      notice = '';
    });
    try {
      final conversation = await widget.api.createConversation(current.username);
      if (!mounted) return;
      await Navigator.of(context).push(CupertinoPageRoute(
        builder: (_) => ChatScreen(
          api: widget.api,
          conversationId: conversation.id,
          initial: conversation,
          onSessionExpired: widget.onSessionExpired,
        ),
      ));
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not start a conversation.');
    } finally {
      if (mounted) setState(() => messaging = false);
    }
  }

  Future<void> _editProfile() async {
    final current = profile;
    if (current == null) return;
    final updated = await Navigator.of(context).push<UserProfile>(
      CupertinoPageRoute(
          builder: (_) => EditProfileScreen(
              api: widget.api,
              initial: current,
              onSessionExpired: widget.onSessionExpired)),
    );
    if (updated != null && mounted) {
      setState(() => profile = updated);
      _load();
    }
  }

  Future<void> _openSessions() async {
    await Navigator.of(context).push(CupertinoPageRoute(
        builder: (_) => SessionsScreen(
            api: widget.api.auth, onSignedOut: widget.onSessionExpired)));
  }

  Future<void> _openBookmarks() async {
    await Navigator.of(context).push(CupertinoPageRoute(
        builder: (_) => BookmarksScreen(
            api: widget.api, onSessionExpired: widget.onSessionExpired)));
  }

  Future<void> _openFollowList(FollowListKind kind) async {
    final current = profile;
    if (current == null) return;
    await Navigator.of(context).push(CupertinoPageRoute(
        builder: (_) => FollowListScreen(
            api: widget.api,
            username: current.username,
            kind: kind,
            onSessionExpired: widget.onSessionExpired)));
    if (mounted) _load();
  }

  Future<void> _toggleBlock() async {
    final current = profile;
    if (current == null || busy) return;
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(current.isBlocked
            ? 'Unblock @${current.username}?'
            : 'Block @${current.username}?'),
        content: current.isBlocked
            ? null
            : const Text('You will no longer see each other’s posts or profile.'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: !current.isBlocked,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(current.isBlocked ? 'Unblock' : 'Block'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      if (current.isBlocked) {
        await widget.api.unblock(current.username);
      } else {
        await widget.api.block(current.username);
      }
      final updated = await widget.api.profile(current.username);
      if (mounted) { setState(() {profile = updated; posts = []; nextCursor = null;}); await _load(); }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not update block status.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _reportUser() async {
    final current = profile;
    if (current == null || busy) return;
    final controller = TextEditingController();
    final reason = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('Report @${current.username}'),
        content: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: CupertinoTextField(
            controller: controller,
            placeholder: 'Reason for report',
            maxLines: 3,
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Submit'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason == null || reason.isEmpty || !mounted) return;
    try {
      await widget.api.report(
        targetType: 'user',
        targetId: current.userId,
        reason: reason,
      );
      if (mounted) setState(() => notice = 'Report submitted.');
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not submit report.');
    }
  }

  Future<void> _signOut() async {
    final yes = await showCupertinoDialog<bool>(
        context: context,
        builder: (ctx) =>
            CupertinoAlertDialog(title: const Text('Sign out?'), actions: [
              CupertinoDialogAction(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel')),
              CupertinoDialogAction(
                  isDestructiveAction: true,
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Confirm'))
            ]));
    if (yes != true || !mounted) return;
    try {
      await widget.api.auth.logout();
      if (mounted) widget.onSessionExpired();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Sign out failed. Try again.');
    }
  }

  Future<void> _openPost(PostItem post) async {
    await Navigator.of(context).push(CupertinoPageRoute(builder: (_) => PostDetailScreen(
      api: widget.api, postId: post.id, onSessionExpired: widget.onSessionExpired)));
    if (mounted) _load();
  }

  Widget _actionRow({
    required ZinoPalette palette,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool destructive = false,
    bool showDivider = true,
  }) {
    final fg = destructive ? ZinoPalette.coral : palette.text;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          border: showDivider
              ? Border(bottom: BorderSide(color: palette.border))
              : null,
        ),
        child: Row(
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
            Icon(LucideIcons.chevron_right,
                size: 16, color: palette.textMuted),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = profile;
    final palette = ZinoPalette.of(context);
    final topPad = MediaQuery.of(context).padding.top;
    final isRootTab = widget.username == null;

    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      navigationBar: isRootTab
          ? null
          : CupertinoNavigationBar(
              backgroundColor: palette.surface,
              border: Border(bottom: BorderSide(color: palette.border)),
              middle: Text(current == null ? 'Profile' : '@${current.username}'),
            ),
      child: Column(
        children: [
          if (isRootTab)
            Container(
              padding: EdgeInsets.fromLTRB(18, topPad + 12, 18, 12),
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(bottom: BorderSide(color: palette.border)),
              ),
              child: Row(
                children: [
                  const ZinoMark(size: 24),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      current == null ? 'Profile' : '@${current.username}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: palette.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: loading && current == null
                ? const Center(child: CupertinoActivityIndicator())
                : current == null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                notice.isEmpty
                                    ? 'Could not load this profile.'
                                    : notice,
                                style: TextStyle(color: palette.textMuted),
                              ),
                              const SizedBox(height: 12),
                              CupertinoButton(
                                onPressed: _load,
                                child: const Text(
                                  'Try again',
                                  style: TextStyle(color: ZinoPalette.coral),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView(
                        padding: EdgeInsets.only(
                            bottom: MediaQuery.of(context).padding.bottom + 32),
                        children: [
                          Container(
                            color: palette.surface,
                            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                            decoration: null,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(2),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                            color: palette.border, width: 1.5),
                                      ),
                                      child: UserAvatar(
                                        username: current.username,
                                        avatarUrl: current.avatarUrl,
                                        radius: 34,
                                      ),
                                    ),
                                    const SizedBox(width: 18),
                                    Expanded(
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceAround,
                                        children: [
                                          _Stat(current.postCount, 'Posts'),
                                          _Stat(
                                            current.followerCount,
                                            'Followers',
                                            onTap: current.canViewContent
                                                ? () => _openFollowList(
                                                    FollowListKind.followers)
                                                : null,
                                          ),
                                          _Stat(
                                            current.followingCount,
                                            'Following',
                                            onTap: current.canViewContent
                                                ? () => _openFollowList(
                                                    FollowListKind.following)
                                                : null,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  current.displayName.isEmpty
                                      ? '@${current.username}'
                                      : current.displayName,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                    color: palette.text,
                                  ),
                                ),
                                if (current.displayName.isNotEmpty)
                                  Text(
                                    '@${current.username}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                if (current.bio.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(
                                      current.bio,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        height: 1.45,
                                        color: palette.text,
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 14),
                                if (current.isMe) ...[
                                  SizedBox(
                                    width: double.infinity,
                                    height: 38,
                                    child: CupertinoButton(
                                      padding: EdgeInsets.zero,
                                      color: palette.surfaceSubtle,
                                      borderRadius: BorderRadius.circular(12),
                                      onPressed: _editProfile,
                                      child: Text(
                                        'Edit profile',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: palette.text,
                                        ),
                                      ),
                                    ),
                                  ),
                                ] else ...[
                                  Row(
                                    children: [
                                      Expanded(
                                        child: SizedBox(
                                          height: 38,
                                          child: CupertinoButton(
                                            key: const ValueKey(
                                                'follow-profile'),
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            color: (current.isFollowing ||
                                                    current.followRequested ||
                                                    current.isBlocked)
                                                ? palette.surfaceSubtle
                                                : ZinoPalette.coral,
                                            disabledColor:
                                                palette.surfaceSubtle,
                                            onPressed: busy || current.isBlocked
                                                ? null
                                                : _toggleFollow,
                                            child: busy
                                                ? const CupertinoActivityIndicator()
                                                : Text(
                                                    current.isBlocked
                                                        ? 'Blocked'
                                                        : current.isFollowing
                                                            ? 'Following'
                                                            : current
                                                                    .followRequested
                                                                ? 'Requested'
                                                                : 'Follow',
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: (current
                                                                  .isFollowing ||
                                                              current
                                                                  .followRequested ||
                                                              current.isBlocked)
                                                          ? palette.text
                                                          : CupertinoColors
                                                              .white,
                                                    ),
                                                  ),
                                          ),
                                        ),
                                      ),
                                      if (!current.isBlocked) ...[
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: SizedBox(
                                            height: 38,
                                            child: CupertinoButton(
                                              key: const ValueKey(
                                                  'message-profile'),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              color: palette.surfaceSubtle,
                                              onPressed: busy || messaging
                                                  ? null
                                                  : _messageUser,
                                              child: messaging
                                                  ? const CupertinoActivityIndicator()
                                                  : Text(
                                                      'Message',
                                                      style: TextStyle(
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: palette.text,
                                                      ),
                                                    ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      CupertinoButton(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 4),
                                        minimumSize: const Size(0, 30),
                                        onPressed: busy ? null : _toggleBlock,
                                        child: Text(
                                          current.isBlocked
                                              ? 'Unblock'
                                              : 'Block',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            color: ZinoPalette.coral,
                                          ),
                                        ),
                                      ),
                                      CupertinoButton(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 4),
                                        minimumSize: const Size(0, 30),
                                        onPressed: busy ? null : _reportUser,
                                        child: Text(
                                          'Report',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: palette.textMuted,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                if (notice.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        notice,
                                        style: const TextStyle(
                                            color: ZinoPalette.coral,
                                            fontSize: 13.5),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Container(height: 1, color: palette.border),
                          if (current.isMe)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: palette.surface,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(color: palette.border),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: [
                                    _actionRow(
                                      palette: palette,
                                      icon: LucideIcons.user_plus,
                                      label: 'Follow requests',
                                      onTap: () async {
                                        await Navigator.of(context).push(
                                            CupertinoPageRoute(
                                                builder: (_) => PeopleScreen(
                                                    api: widget.api,
                                                    onSessionExpired: widget
                                                        .onSessionExpired)));
                                        if (mounted) _load();
                                      },
                                    ),
                                    _actionRow(
                                      palette: palette,
                                      icon: LucideIcons.bookmark,
                                      label: 'Saved posts',
                                      onTap: _openBookmarks,
                                    ),
                                    _actionRow(
                                      palette: palette,
                                      icon: LucideIcons.shield,
                                      label: 'Active sessions',
                                      onTap: _openSessions,
                                    ),
                                    _actionRow(
                                      palette: palette,
                                      icon: LucideIcons.log_out,
                                      label: 'Sign out',
                                      onTap: _signOut,
                                      destructive: true,
                                      showDivider: false,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          const SizedBox(height: 12),
                          if (!current.canViewContent)
                            Padding(
                              padding: const EdgeInsets.all(32),
                              child: Center(
                                child: Text(
                                  current.isBlocked
                                      ? 'This account is blocked.'
                                      : 'This account is private. Follow to request access.',
                                  style: TextStyle(color: palette.textMuted),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          else if (posts.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(32),
                              child: Center(
                                child: Text(
                                  loading ? 'Loading posts…' : 'No posts yet.',
                                  style: TextStyle(color: palette.textMuted),
                                ),
                              ),
                            )
                          else
                            GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              padding: const EdgeInsets.all(2),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 3,
                                      crossAxisSpacing: 2,
                                      mainAxisSpacing: 2,
                                      childAspectRatio: 0.75),
                              itemCount: posts.length,
                              itemBuilder: (context, index) {
                                final post = posts[index];
                                return GestureDetector(
                                  onTap: () => _openPost(post),
                                  child: PostImage(
                                      api: widget.api, postId: post.id),
                                );
                              },
                            ),
                          if (nextCursor != null)
                            Padding(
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
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label, {this.onTap});
  final int value;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final content = Column(
      children: [
        Text(
          '$value',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: palette.text,
          ),
        ),
        const SizedBox(height: 1),
        Text(
          label,
          style: TextStyle(fontSize: 11.5, color: palette.textMuted),
        ),
      ],
    );
    if (onTap == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: content,
      ),
    );
  }
}

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen(
      {super.key,
      required this.api,
      required this.initial,
      required this.onSessionExpired});
  final SocialApi api;
  final UserProfile initial;
  final VoidCallback onSessionExpired;

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final TextEditingController username, displayName, bio;
  late String avatarUrl;
  bool busy = false;
  late bool isPrivate;
  late bool showActiveStatus;
  String notice = '';

  @override
  void initState() {
    super.initState();
    username = TextEditingController(text: widget.initial.username);
    displayName = TextEditingController(text: widget.initial.displayName);
    bio = TextEditingController(text: widget.initial.bio);
    avatarUrl = widget.initial.avatarUrl;
    isPrivate = widget.initial.isPrivate;
    showActiveStatus = widget.initial.showActiveStatus;
  }

  Future<void> _changeAvatar() async {
    if (busy) return;
    try {
      final file = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 800,
          maxHeight: 800,
          imageQuality: 85);
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      setState(() {
        busy = true;
        notice = '';
      });
      final updated = await widget.api.uploadAvatar(
        imageBytes: bytes,
        filename: file.name.isEmpty ? 'avatar.jpg' : file.name,
      );
      if (mounted) setState(() => avatarUrl = updated.avatarUrl);
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not update photo.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _removeAvatar() async {
    if (busy || avatarUrl.isEmpty) return;
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      await widget.api.deleteAvatar();
      if (mounted) setState(() => avatarUrl = '');
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not remove photo.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    username.dispose();
    displayName.dispose();
    bio.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final value = username.text.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_]{3,30}$').hasMatch(value)) {
      setState(() => notice =
          'Use 3–30 lowercase letters, numbers, or underscores for the username.');
      return;
    }
    if (displayName.text.trim().runes.length > 60) {
      setState(() => notice = 'Display name must be 60 characters or fewer.');
      return;
    }
    if (bio.text.trim().runes.length > 300) {
      setState(() => notice = 'Bio must be 300 characters or fewer.');
      return;
    }
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      final updated = await widget.api.updateProfile(
        username: value,
        displayName: displayName.text.trim(),
        bio: bio.text.trim(),
        isPrivate: isPrivate,
        showActiveStatus: showActiveStatus,
      );
      if (mounted) Navigator.of(context).pop(updated);
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) {
        setState(
            () => notice = 'Could not save the profile. Please try again.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _fieldLabel(ZinoPalette palette, String text, {String? trailing}) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, right: 2, bottom: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            text.toUpperCase(),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: palette.textMuted,
            ),
          ),
          if (trailing != null)
            Text(
              trailing,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: palette.textMuted,
              ),
            ),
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
                  'Edit profile',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: palette.text,
                  ),
                ),
                const Spacer(),
                CupertinoButton(
                  key: const ValueKey('save-profile'),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  minimumSize: const Size(0, 34),
                  borderRadius: BorderRadius.circular(999),
                  color: ZinoPalette.coral,
                  disabledColor: ZinoPalette.coral.withValues(alpha: 0.55),
                  onPressed: busy ? null : _save,
                  child: busy
                      ? const CupertinoActivityIndicator(
                          color: CupertinoColors.white, radius: 8)
                      : const Text(
                          'Save',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: CupertinoColors.white,
                          ),
                        ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                  18, 18, 18, MediaQuery.of(context).padding.bottom + 24),
              children: [
                Center(
                  child: Column(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: busy ? null : _changeAvatar,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: palette.border, width: 1.5),
                              ),
                              child: UserAvatar(
                                username: widget.initial.username,
                                avatarUrl: avatarUrl,
                                radius: 42,
                              ),
                            ),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                width: 30,
                                height: 30,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: ZinoPalette.coral,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                      color: palette.phoneBg, width: 2.5),
                                ),
                                child: const Icon(LucideIcons.camera,
                                    size: 14, color: CupertinoColors.white),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CupertinoButton(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            minimumSize: const Size(0, 28),
                            onPressed: busy ? null : _changeAvatar,
                            child: const Text(
                              'Change photo',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: ZinoPalette.coral,
                              ),
                            ),
                          ),
                          if (avatarUrl.isNotEmpty)
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              minimumSize: const Size(0, 28),
                              onPressed: busy ? null : _removeAvatar,
                              child: Text(
                                'Remove',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: palette.textMuted,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                _fieldLabel(palette, 'Display name'),
                CupertinoTextField(
                  key: const ValueKey('profile-display-name'),
                  controller: displayName,
                  enabled: !busy,
                  placeholder: 'Display name',
                  style: TextStyle(
                      color: palette.text,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500),
                  placeholderStyle: TextStyle(
                      color: palette.textMuted.withValues(alpha: 0.72),
                      fontSize: 14.5),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: palette.border, width: 1.5),
                  ),
                ),
                const SizedBox(height: 14),
                _fieldLabel(palette, 'Username'),
                CupertinoTextField(
                  key: const ValueKey('profile-username'),
                  controller: username,
                  enabled: !busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  placeholder: 'username',
                  prefix: Padding(
                    padding: const EdgeInsets.only(left: 14),
                    child: Text(
                      '@',
                      style: TextStyle(
                        color: palette.textMuted,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  style: TextStyle(
                      color: palette.text,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500),
                  placeholderStyle: TextStyle(
                      color: palette.textMuted.withValues(alpha: 0.72),
                      fontSize: 14.5),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: palette.border, width: 1.5),
                  ),
                ),
                const SizedBox(height: 14),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: bio,
                  builder: (_, val, __) => _fieldLabel(
                    palette,
                    'Bio',
                    trailing: '${val.text.runes.length} / 300',
                  ),
                ),
                CupertinoTextField(
                  key: const ValueKey('profile-bio'),
                  controller: bio,
                  enabled: !busy,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: 300,
                  placeholder: 'Tell people about yourself',
                  style: TextStyle(
                      color: palette.text,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      height: 1.4),
                  placeholderStyle: TextStyle(
                      color: palette.textMuted.withValues(alpha: 0.72),
                      fontSize: 14.5),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: palette.border, width: 1.5),
                  ),
                ),
                if (notice.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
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
                              color: ZinoPalette.coral, fontSize: 13.5),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: palette.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Private account',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: palette.text,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Approve follow requests before people see posts',
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      CupertinoSwitch(
                        key: const ValueKey('private-account'),
                        value: isPrivate,
                        activeTrackColor: ZinoPalette.coral,
                        onChanged: busy
                            ? null
                            : (value) => setState(() => isPrivate = value),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: palette.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Show Active Status',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: palette.text,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Let people you message see when you’re active',
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      CupertinoSwitch(
                        key: const ValueKey('show-active-status'),
                        value: showActiveStatus,
                        activeTrackColor: ZinoPalette.coral,
                        onChanged: busy
                            ? null
                            : (value) =>
                                setState(() => showActiveStatus = value),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
