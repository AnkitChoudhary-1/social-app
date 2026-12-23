import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'profile_screen.dart';
import 'user_avatar.dart';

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
  List<UserProfile> users = [];
  String? cursor;
  String notice = '';
  bool loading = false;
  final busy = <String>{};
  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load({bool more = false}) async {
    if (loading || (more && cursor == null)) return;
    setState(() {loading = true; notice = '';});
    try {
      final page = widget.postId == null
        ? await widget.api.followRequests(cursor: more ? cursor : null)
        : await widget.api.postLikes(widget.postId!, cursor: more ? cursor : null);
      if (!mounted) return;
      setState(() {users = more ? [...users, ...page.users] : page.users; cursor = page.nextCursor;});
    } on SessionExpired { if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) { if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) { if (mounted) setState(() => notice = e.message);
    } catch (_) { if (mounted) setState(() => notice = 'Could not load people. Please try again.');
    } finally { if (mounted) setState(() => loading = false); }
  }

  Future<void> _respond(UserProfile user, bool accept) async {
    if (!busy.add(user.userId)) return;
    setState(() {});
    try {
      await widget.api.respondFollowRequest(user.userId, accept: accept);
      if (mounted) setState(() => users.removeWhere((u) => u.userId == user.userId));
    } on SessionExpired { if (mounted) widget.onSessionExpired();
    } catch (_) { if (mounted) setState(() => notice = 'Could not update the request. Refresh and try again.');
    } finally { busy.remove(user.userId); if (mounted) setState(() {}); }
  }

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    navigationBar: CupertinoNavigationBar(
      middle: widget.sheetScrollController == null
          ? Text(widget.postId == null ? 'Follow requests' : 'Likes')
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(
                    color: CupertinoColors.systemGrey3.resolveFrom(context),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Text(widget.postId == null ? 'Follow requests' : 'Likes'),
              ],
            ),
    ),
    child: SafeArea(
      child: CustomScrollView(
        controller: widget.sheetScrollController,
        slivers: [
      CupertinoSliverRefreshControl(onRefresh: _load),
      SliverToBoxAdapter(child: Column(children: [
        if (notice.isNotEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(notice)),
        if (loading && users.isEmpty) const Padding(padding: EdgeInsets.all(32), child: CupertinoActivityIndicator()),
        if (!loading && users.isEmpty) Padding(padding: const EdgeInsets.all(32),
          child: Text(widget.postId == null ? 'No pending follow requests.' : 'No likes yet.')),
        for (final user in users) Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), child: Row(children: [
          Expanded(child: CupertinoButton(padding: EdgeInsets.zero, onPressed: () async {
            await Navigator.of(context).push(CupertinoPageRoute(builder: (_) => ProfileScreen(
              api: widget.api, username: user.username, onSessionExpired: widget.onSessionExpired)));
            if (mounted) _load();
          }, child: Row(children: [UserAvatar(username: user.username, avatarUrl: user.avatarUrl),
            const SizedBox(width: 10), Flexible(child: Text('@${user.username}'))]))),
          if (widget.postId == null) ...[
            CupertinoButton(key: ValueKey('accept-request-${user.username}'),
              onPressed: busy.contains(user.userId) ? null : () => _respond(user, true), child: const Text('Accept')),
            CupertinoButton(key: ValueKey('decline-request-${user.username}'),
              onPressed: busy.contains(user.userId) ? null : () => _respond(user, false), child: const Text('Decline')),
          ],
        ])),
        if (cursor != null && cursor!.isNotEmpty) CupertinoButton(onPressed: loading ? null : () => _load(more: true), child: const Text('Load more')),
        if (notice.isNotEmpty) CupertinoButton(onPressed: loading ? null : _load, child: const Text('Retry')),
      ])),
    ])),
  );
}
