import 'package:cupertino_ui/cupertino_ui.dart';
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

  @override
  Widget build(BuildContext context) {
    final current = profile;
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(current == null ? 'Profile' : '@${current.username}'),
      ),
      child: SafeArea(
        child: loading && current == null
            ? const Center(child: CupertinoActivityIndicator())
            : current == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(notice.isEmpty
                              ? 'Could not load this profile.'
                              : notice),
                          const SizedBox(height: 12),
                          CupertinoButton(
                              onPressed: _load, child: const Text('Try again')),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 32),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                UserAvatar(
                                    username: current.username,
                                    avatarUrl: current.avatarUrl,
                                    radius: 34),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('@${current.username}',
                                          style: const TextStyle(
                                              fontSize: 22,
                                              fontWeight: FontWeight.bold)),
                                      if (current.displayName.isNotEmpty)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 2),
                                          child: Text(current.displayName),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (current.bio.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Text(current.bio),
                              ),
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                _Stat(current.postCount, 'Posts'),
                                _Stat(
                                  current.followerCount,
                                  'Followers',
                                  onTap: current.canViewContent ? () =>
                                      _openFollowList(FollowListKind.followers) : null,
                                ),
                                _Stat(
                                  current.followingCount,
                                  'Following',
                                  onTap: current.canViewContent ? () =>
                                      _openFollowList(FollowListKind.following) : null,
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            if (current.isMe) ...[
                              CupertinoButton.filled(
                                onPressed: _editProfile,
                                child: const Text('Edit profile'),
                              ),
                              const SizedBox(height: 8),
                              CupertinoButton(
                                onPressed: () async {
                                  await Navigator.of(context).push(CupertinoPageRoute(builder: (_) => PeopleScreen(
                                    api: widget.api, onSessionExpired: widget.onSessionExpired)));
                                  if (mounted) _load();
                                }, child: const Text('Follow requests')),
                              CupertinoButton(
                                onPressed: _openBookmarks,
                                child: const Text('Saved posts'),
                              ),
                              CupertinoButton(
                                onPressed: _openSessions,
                                child: const Text('Active sessions'),
                              ),
                              CupertinoButton(
                                onPressed: _signOut,
                                child: const Text('Sign out'),
                              ),
                            ] else ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: CupertinoButton.filled(
                                      key: const ValueKey('follow-profile'),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8),
                                      onPressed: busy || current.isBlocked
                                          ? null
                                          : _toggleFollow,
                                      child: busy
                                          ? const CupertinoActivityIndicator()
                                          : Text(current.isBlocked
                                              ? 'Blocked'
                                              : current.isFollowing
                                                  ? 'Following'
                                                  : current.followRequested
                                                      ? 'Requested'
                                                      : 'Follow'),
                                    ),
                                  ),
                                  if (!current.isBlocked) ...[
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: CupertinoButton(
                                        key: const ValueKey('message-profile'),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8),
                                        onPressed:
                                            busy || messaging ? null : _messageUser,
                                        child: messaging
                                            ? const CupertinoActivityIndicator()
                                            : const Text('Message'),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  CupertinoButton(
                                    onPressed: busy ? null : _toggleBlock,
                                    child: Text(
                                      current.isBlocked ? 'Unblock' : 'Block',
                                      style: TextStyle(
                                          color: CupertinoColors.systemRed
                                              .resolveFrom(context)),
                                    ),
                                  ),
                                  CupertinoButton(
                                    onPressed: busy ? null : _reportUser,
                                    child: const Text('Report'),
                                  ),
                                ],
                              ),
                            ],
                            if (notice.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Semantics(
                                    liveRegion: true, child: Text(notice)),
                              ),
                          ],
                        ),
                      ),
                      Container(
                        height: 1,
                        color: CupertinoColors.separator.resolveFrom(context),
                      ),
                       if (!current.canViewContent)
                         Padding(padding: const EdgeInsets.all(32), child: Center(child: Text(
                           current.isBlocked ? 'This account is blocked.' : 'This account is private. Follow to request access.')))
                       else if (posts.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(32),
                          child: Center(
                            child: Text(
                                loading ? 'Loading posts…' : 'No posts yet.'),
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
                              child: PostImage(api: widget.api, postId: post.id),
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
                                : const Text('Load more'),
                          ),
                        ),
                    ],
                  ),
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
    final content = Column(
      children: [
        Text('$value',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        Text(label,
            style: TextStyle(
                color: CupertinoColors.secondaryLabel.resolveFrom(context))),
      ],
    );
    if (onTap == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
  String notice = '';

  @override
  void initState() {
    super.initState();
    username = TextEditingController(text: widget.initial.username);
    displayName = TextEditingController(text: widget.initial.displayName);
    bio = TextEditingController(text: widget.initial.bio);
    avatarUrl = widget.initial.avatarUrl;
    isPrivate = widget.initial.isPrivate;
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
          bio: bio.text.trim(), isPrivate: isPrivate);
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

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Edit profile'),
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Center(
              child: Column(
                children: [
                  UserAvatar(
                    username: widget.initial.username,
                    avatarUrl: avatarUrl,
                    radius: 40,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CupertinoButton(
                        onPressed: busy ? null : _changeAvatar,
                        child: const Text('Change photo'),
                      ),
                      if (avatarUrl.isNotEmpty)
                        CupertinoButton(
                          onPressed: busy ? null : _removeAvatar,
                          child: const Text('Remove'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Text('Username'),
            const SizedBox(height: 6),
            CupertinoTextField(
              key: const ValueKey('profile-username'),
              controller: username,
              enabled: !busy,
              autocorrect: false,
              enableSuggestions: false,
              placeholder: 'username',
              padding: const EdgeInsets.all(14),
            ),
            const SizedBox(height: 14),
            const Text('Display name'),
            const SizedBox(height: 6),
            CupertinoTextField(
              key: const ValueKey('profile-display-name'),
              controller: displayName,
              enabled: !busy,
              placeholder: 'Display name',
              padding: const EdgeInsets.all(14),
            ),
            const SizedBox(height: 14),
            const Text('Bio'),
            const SizedBox(height: 6),
            CupertinoTextField(
              key: const ValueKey('profile-bio'),
              controller: bio,
              enabled: !busy,
              minLines: 3,
              maxLines: 5,
              maxLength: 300,
              placeholder: 'Tell people about yourself',
              padding: const EdgeInsets.all(14),
            ),
            if (notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Semantics(liveRegion: true, child: Text(notice)),
              ),
            Row(children: [
              const Expanded(child: Text('Private account')),
              CupertinoSwitch(key: const ValueKey('private-account'), value: isPrivate,
                onChanged: busy ? null : (value) => setState(() => isPrivate = value)),
            ]),
            const Text('Only approved followers can see your posts and follower lists. Existing followers stay. Switching to public accepts pending requests.'),
            const SizedBox(height: 12),
            CupertinoButton.filled(
              key: const ValueKey('save-profile'),
              onPressed: busy ? null : _save,
              child: busy
                  ? const CupertinoActivityIndicator()
                  : const Text('Save changes'),
            ),
          ],
        ),
      ),
    );
  }
}
