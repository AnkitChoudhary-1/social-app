import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'profile_screen.dart';
import 'user_avatar.dart';
import 'zino_colors.dart';

class PeopleScreen extends StatefulWidget {
  const PeopleScreen({
    super.key,
    required this.api,
    required this.onSessionExpired,
    this.postId,
    this.sheetScrollController,
  });
  final SocialApi api;
  final VoidCallback onSessionExpired;
  // Null selects the current user's incoming follow requests.
  final String? postId;
  final ScrollController? sheetScrollController;

  static Future<void> showLikes(
    BuildContext context, {
    required SocialApi api,
    required String postId,
    required VoidCallback onSessionExpired,
  }) {
    return showCupertinoSheet<void>(
      context: context,
      scrollableBuilder: (_, controller) => PeopleScreen(
        api: api,
        postId: postId,
        onSessionExpired: onSessionExpired,
        sheetScrollController: controller,
      ),
    );
  }

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  final searchController = TextEditingController();
  List<UserProfile> users = [];
  String filterQuery = '';
  String? cursor;
  String notice = '';
  bool loading = false;
  final busy = <String>{};

  bool get _isLikes => widget.postId != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  List<UserProfile> get _filtered {
    final q = filterQuery.trim().toLowerCase();
    if (q.isEmpty) return users;
    return users
        .where((u) =>
            u.username.toLowerCase().contains(q) ||
            u.displayName.toLowerCase().contains(q))
        .toList();
  }

  Future<void> _load({bool more = false}) async {
    if (loading || (more && cursor == null)) return;
    setState(() {
      loading = true;
      notice = '';
    });
    try {
      final page = _isLikes
          ? await widget.api
              .postLikes(widget.postId!, cursor: more ? cursor : null)
          : await widget.api.followRequests(cursor: more ? cursor : null);
      if (!mounted) return;
      setState(() {
        users = more ? [...users, ...page.users] : page.users;
        cursor = page.nextCursor;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => notice = 'Could not load people. Please try again.');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _respond(UserProfile user, bool accept) async {
    if (!busy.add(user.userId)) return;
    setState(() {});
    try {
      await widget.api.respondFollowRequest(user.userId, accept: accept);
      if (mounted) {
        setState(() => users.removeWhere((u) => u.userId == user.userId));
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        setState(() =>
            notice = 'Could not update the request. Refresh and try again.');
      }
    } finally {
      busy.remove(user.userId);
      if (mounted) setState(() {});
    }
  }

  Future<void> _toggleFollow(UserProfile user) async {
    if (!busy.add(user.userId)) return;
    final wasFollowing = user.isFollowing;
    final wasRequested = user.followRequested;
    setState(() {});
    try {
      if (wasFollowing || wasRequested) {
        await widget.api.unfollow(user.username);
      } else {
        await widget.api.follow(user.username);
      }
      if (!mounted) return;
      setState(() {
        users = users
            .map((u) => u.userId == user.userId
                ? u.copyWith(
                    isFollowing: !wasFollowing && !wasRequested && !u.isPrivate,
                    followRequested:
                        !wasFollowing && !wasRequested && u.isPrivate,
                  )
                : u)
            .toList();
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        setState(() => notice = 'Could not update follow status.');
      }
    } finally {
      busy.remove(user.userId);
      if (mounted) setState(() {});
    }
  }

  Widget _header(ZinoPalette palette) {
    final isSheet = widget.sheetScrollController != null;
    final topPad = isSheet ? 0.0 : MediaQuery.of(context).padding.top;
    return Container(
      padding: EdgeInsets.fromLTRB(16, topPad + (isSheet ? 10 : 12), 16, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Column(
        children: [
          if (isSheet)
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: palette.border,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          Row(
            children: [
              if (!isSheet) ...[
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
              ],
              if (_isLikes) ...[
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: ZinoPalette.coral.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(LucideIcons.heart,
                      size: 14, color: ZinoPalette.coral),
                ),
                const SizedBox(width: 8),
              ],
              Text(
                _isLikes ? 'Likes' : 'Follow requests',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: palette.text,
                ),
              ),
              if (users.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  '· ${users.length}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textMuted,
                  ),
                ),
              ],
              const Spacer(),
              if (isSheet)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).maybePop(),
                  child: Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.surfaceSubtle,
                      shape: BoxShape.circle,
                      border: Border.all(color: palette.border),
                    ),
                    child: Icon(LucideIcons.x,
                        size: 16, color: palette.textMuted),
                  ),
                ),
            ],
          ),
          if (users.isNotEmpty) ...[
            const SizedBox(height: 10),
            CupertinoTextField(
              controller: searchController,
              placeholder: _isLikes ? 'Search likes…' : 'Search requests…',
              placeholderStyle: TextStyle(
                color: palette.textMuted,
                fontSize: 13.5,
              ),
              style: TextStyle(color: palette.text, fontSize: 13.5),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              prefix: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Icon(LucideIcons.search,
                    size: 16, color: palette.textMuted),
              ),
              clearButtonMode: OverlayVisibilityMode.editing,
              onChanged: (v) => setState(() => filterQuery = v),
              decoration: BoxDecoration(
                color: palette.surfaceSubtle,
                borderRadius: BorderRadius.circular(13),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _userRow(ZinoPalette palette, UserProfile user) {
    final isBusy = busy.contains(user.userId);
    final isSecondary = user.isFollowing || user.followRequested;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                await Navigator.of(context).push(CupertinoPageRoute(
                  builder: (_) => ProfileScreen(
                    api: widget.api,
                    username: user.username,
                    onSessionExpired: widget.onSessionExpired,
                  ),
                ));
                if (mounted) _load();
              },
              child: Row(
                children: [
                  UserAvatar(
                    username: user.username,
                    avatarUrl: user.avatarUrl,
                    radius: 21,
                  ),
                  const SizedBox(width: 11),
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
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: palette.text,
                          ),
                        ),
                        Text(
                          '@${user.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (!_isLikes) ...[
            CupertinoButton(
              key: ValueKey('accept-request-${user.username}'),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
              minimumSize: const Size(0, 32),
              borderRadius: BorderRadius.circular(999),
              color: ZinoPalette.coral,
              disabledColor: palette.surfaceSubtle,
              onPressed: isBusy ? null : () => _respond(user, true),
              child: const Text(
                'Accept',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: CupertinoColors.white,
                ),
              ),
            ),
            const SizedBox(width: 6),
            CupertinoButton(
              key: ValueKey('decline-request-${user.username}'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(0, 32),
              borderRadius: BorderRadius.circular(999),
              color: palette.surfaceSubtle,
              disabledColor: palette.surfaceSubtle,
              onPressed: isBusy ? null : () => _respond(user, false),
              child: Text(
                'Decline',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: palette.text,
                ),
              ),
            ),
          ] else if (user.isMe)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                'You',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: palette.textMuted,
                ),
              ),
            )
          else
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              minimumSize: const Size(0, 32),
              borderRadius: BorderRadius.circular(999),
              color: isSecondary ? palette.surfaceSubtle : ZinoPalette.coral,
              disabledColor: palette.surfaceSubtle,
              onPressed: isBusy ? null : () => _toggleFollow(user),
              child: isBusy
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final visible = _filtered;

    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      child: Column(
        children: [
          _header(palette),
          Expanded(
            child: CustomScrollView(
              controller: widget.sheetScrollController,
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
                          color: ZinoPalette.coral.withValues(alpha: 0.12),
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
                if (loading && users.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: CupertinoActivityIndicator()),
                  )
                else if (users.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          _isLikes
                              ? 'No likes yet.'
                              : 'No pending follow requests.',
                          style: TextStyle(color: palette.textMuted),
                        ),
                      ),
                    ),
                  )
                else if (visible.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          'No matching people found.',
                          style: TextStyle(color: palette.textMuted),
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _userRow(palette, visible[index]),
                        childCount: visible.length,
                      ),
                    ),
                  ),
                if (cursor != null && cursor!.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Center(
                      child: CupertinoButton(
                        onPressed: loading ? null : () => _load(more: true),
                        child: const Text(
                          'Load more',
                          style: TextStyle(color: ZinoPalette.coral),
                        ),
                      ),
                    ),
                  ),
                if (notice.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Center(
                      child: CupertinoButton(
                        onPressed: loading ? null : _load,
                        child: const Text(
                          'Retry',
                          style: TextStyle(color: ZinoPalette.coral),
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(
                      height: MediaQuery.of(context).padding.bottom + 20),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
