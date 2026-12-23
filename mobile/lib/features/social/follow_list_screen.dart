import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'profile_screen.dart';
import 'user_avatar.dart';

enum FollowListKind { followers, following }

class FollowListScreen extends StatefulWidget {
  const FollowListScreen({
    super.key,
    required this.api,
    required this.username,
    required this.kind,
    required this.onSessionExpired,
  });
  final SocialApi api;
  final String username;
  final FollowListKind kind;
  final VoidCallback onSessionExpired;

  @override
  State<FollowListScreen> createState() => _FollowListScreenState();
}

class _FollowListScreenState extends State<FollowListScreen> {
  List<UserProfile> users = [];
  String? nextCursor;
  bool loading = true, loadingMore = false;
  String notice = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<UserSearchPage> _fetch({String? cursor}) =>
      widget.kind == FollowListKind.followers
          ? widget.api.followers(widget.username, cursor: cursor)
          : widget.api.following(widget.username, cursor: cursor);

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        notice = '';
      });
    }
    try {
      final page = await _fetch();
      if (!mounted) return;
      setState(() {
        users = page.users;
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
          notice = 'Could not load this list.';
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
      final page = await _fetch(cursor: cursor);
      if (!mounted) return;
      setState(() {
        users = [...users, ...page.users];
        nextCursor = page.nextCursor;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not load more users.');
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.kind == FollowListKind.followers
        ? 'Followers'
        : 'Following';
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(middle: Text(title)),
      child: SafeArea(
        child: loading && users.isEmpty
            ? const Center(child: CupertinoActivityIndicator())
            : ListView(
                children: [
                  if (notice.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(notice),
                    ),
                  if (!loading && users.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Center(
                        child: Text('No users yet.',
                            style: TextStyle(color: muted)),
                      ),
                    ),
                  for (final user in users)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.of(context).push(
                        CupertinoPageRoute(
                          builder: (_) => ProfileScreen(
                            api: widget.api,
                            username: user.username,
                            onSessionExpired: widget.onSessionExpired,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                        child: Row(
                          children: [
                            UserAvatar(
                              username: user.username,
                              avatarUrl: user.avatarUrl,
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
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600),
                                  ),
                                  Text('@${user.username}',
                                      style:
                                          TextStyle(color: muted, fontSize: 13)),
                                ],
                              ),
                            ),
                            const Icon(LucideIcons.chevron_right, size: 16),
                          ],
                        ),
                      ),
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
