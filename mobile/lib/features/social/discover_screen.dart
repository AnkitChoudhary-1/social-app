import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'profile_screen.dart';
import 'user_avatar.dart';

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
  String? nextCursor;
  String query = '';
  String notice = '';
  bool loading = false, loadingMore = false, searched = false;
  int requestId = 0;

  @override
  void initState() {
    super.initState();
    scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    debounce?.cancel();
    scroll.removeListener(_onScroll);
    scroll.dispose();
    search.dispose();
    super.dispose();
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
                    isFollowing: !wasFollowing && !user.followRequested && !user.isPrivate,
                    followRequested: !wasFollowing && !user.followRequested && user.isPrivate,
                    followerCount: wasFollowing
                        ? (item.followerCount > 0 ? item.followerCount - 1 : 0)
                        : (user.isPrivate || user.followRequested ? item.followerCount : item.followerCount + 1),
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

  @override
  Widget build(BuildContext context) {
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Discover'),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: CupertinoSearchTextField(
                key: const ValueKey('discover-search'),
                controller: search,
                placeholder: 'Search by username or name',
                onChanged: _onChanged,
                onSubmitted: _onSubmitted,
              ),
            ),
            if (notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Semantics(
                  liveRegion: true,
                  child: SizedBox(
                    width: double.infinity,
                    child: Text(notice),
                  ),
                ),
              ),
            Expanded(child: _body(muted)),
          ],
        ),
      ),
    );
  }

  Widget _body(Color muted) {
    if (!searched) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LucideIcons.search, size: 42),
              const SizedBox(height: 12),
              const Text('Find people to follow',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(
                'Search by username or display name. Tap a person to see their posts.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            ],
          ),
        ),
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
            style: TextStyle(color: muted),
          ),
        ),
      );
    }
    return ListView.separated(
      controller: scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: users.length + (nextCursor != null ? 1 : 0),
      separatorBuilder: (context, index) => Container(
        height: 1,
        margin: const EdgeInsets.only(left: 68),
        color: CupertinoColors.separator.resolveFrom(context),
      ),
      itemBuilder: (context, index) {
        if (index >= users.length) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Center(
              child: loadingMore
                  ? const CupertinoActivityIndicator()
                  : CupertinoButton(
                      onPressed: _loadMore,
                      child: const Text('Load more'),
                    ),
            ),
          );
        }
        final user = users[index];
        return _DiscoverTile(
          user: user,
          busy: busyUsernames.contains(user.username),
          onOpen: () => _openProfile(user.username),
          onToggleFollow: () => _toggleFollow(user),
        );
      },
    );
  }
}

class _DiscoverTile extends StatelessWidget {
  const _DiscoverTile({
    required this.user,
    required this.busy,
    required this.onOpen,
    required this.onToggleFollow,
  });
  final UserProfile user;
  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onToggleFollow;

  @override
  Widget build(BuildContext context) {
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    final followers = user.followerCount == 1
        ? '1 follower'
        : '${user.followerCount} followers';
    return GestureDetector(
      key: ValueKey('discover-user-${user.username}'),
      behavior: HitTestBehavior.opaque,
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        child: Row(
          children: [
            UserAvatar(username: user.username, avatarUrl: user.avatarUrl, radius: 22),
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
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text('@${user.username}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: muted, fontSize: 13)),
                  Text(followers,
                      style: TextStyle(color: muted, fontSize: 12)),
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
                color: user.isFollowing
                    ? CupertinoColors.systemGrey5.resolveFrom(context)
                    : CupertinoColors.activeBlue.resolveFrom(context),
                disabledColor: CupertinoColors.systemGrey4.resolveFrom(context),
                onPressed: busy ? null : onToggleFollow,
                child: busy
                    ? const CupertinoActivityIndicator(radius: 8)
                    : Text(
                        user.isFollowing ? 'Following' : user.followRequested ? 'Requested' : 'Follow',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: user.isFollowing
                              ? CupertinoColors.label.resolveFrom(context)
                              : CupertinoColors.white,
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
