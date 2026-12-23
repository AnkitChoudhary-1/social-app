import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'user_avatar.dart';

class ShareSheet extends StatefulWidget {
  const ShareSheet({
    super.key,
    required this.api,
    required this.post,
    required this.onSessionExpired,
    this.onShareCountChanged,
    this.sheetScrollController,
  });

  final SocialApi api;
  final PostItem post;
  final VoidCallback onSessionExpired;
  final ValueChanged<int>? onShareCountChanged;
  final ScrollController? sheetScrollController;

  static Future<void> show(
    BuildContext context, {
    required SocialApi api,
    required PostItem post,
    required VoidCallback onSessionExpired,
    ValueChanged<int>? onShareCountChanged,
  }) {
    return showCupertinoSheet<void>(
      context: context,
      scrollableBuilder: (_, controller) => ShareSheet(
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
        onShareCountChanged: onShareCountChanged,
        sheetScrollController: controller,
      ),
    );
  }

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> {
  final TextEditingController _search = TextEditingController();
  final Set<String> _selected = <String>{};
  List<UserProfile> _following = [];
  List<UserProfile> _results = [];
  Timer? _debounce;
  bool _loading = true;
  bool _sending = false;
  bool _busyExternal = false;
  String _notice = '';
  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadFollowing();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadFollowing() async {
    setState(() {
      _loading = true;
      _notice = '';
    });
    try {
      final me = await widget.api.me();
      final page = await widget.api.following(me.username);
      if (!mounted) return;
      setState(() {
        _following = page.users;
        if (_query.isEmpty) _results = page.users;
        _loading = false;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _notice = 'Could not load people you follow.';
      });
    }
  }

  void _onSearchChanged(String raw) {
    final trimmed = raw.trim();
    _debounce?.cancel();
    setState(() {
      _query = trimmed;
      _notice = '';
    });
    if (trimmed.isEmpty) {
      setState(() {
        _results = _following;
        _loading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () => _runSearch(trimmed));
  }

  Future<void> _runSearch(String query) async {
    setState(() => _loading = true);
    try {
      final page = await widget.api.searchUsers(query);
      if (!mounted || query != _query) return;
      setState(() {
        _results = page.users.where((u) => !u.isMe).toList();
        _loading = false;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (!mounted || query != _query) return;
      setState(() {
        _loading = false;
        _notice = 'Search failed. Try again.';
      });
    }
  }

  void _toggleRecipient(String username) {
    setState(() {
      if (_selected.contains(username)) {
        _selected.remove(username);
      } else {
        _selected.add(username);
      }
    });
  }

  Future<void> _sendToSelected() async {
    if (_sending || _selected.isEmpty) return;
    setState(() {
      _sending = true;
      _notice = '';
    });
    final targets = _selected.toList();
    var sent = 0;
    String? lastError;
    for (final username in targets) {
      try {
        final result = await widget.api.sharePost(
          widget.post.id,
          channel: 'message',
          recipientUsername: username,
        );
        widget.onShareCountChanged?.call(result.shareCount);
        sent++;
      } on SessionExpired {
        if (mounted) widget.onSessionExpired();
        return;
      } catch (e) {
        lastError = e.toString();
      }
    }
    if (!mounted) return;
    setState(() => _sending = false);
    if (sent == targets.length) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _notice = sent > 0
          ? 'Sent to $sent of ${targets.length}. ${lastError ?? ''}'.trim()
          : (lastError ?? 'Could not send post.');
    });
  }

  Future<void> _shareExternal({bool copyOnly = false}) async {
    if (_busyExternal) return;
    setState(() {
      _busyExternal = true;
      _notice = '';
    });
    try {
      final result =
          await widget.api.sharePost(widget.post.id, channel: 'external');
      widget.onShareCountChanged?.call(result.shareCount);
      if (result.isPrivate || result.shareUrl.isEmpty) {
        if (mounted) {
          setState(() {
            _notice =
                'This post is from a private account, so no public link was created.';
          });
        }
        return;
      }
      if (copyOnly) {
        await Clipboard.setData(ClipboardData(text: result.shareUrl));
        if (mounted) setState(() => _notice = 'Link copied.');
        return;
      }
      final post = widget.post;
      final author = post.authorDisplayName.isEmpty
          ? '@${post.authorUsername}'
          : '${post.authorDisplayName} (@${post.authorUsername})';
      final text = post.caption.isNotEmpty
          ? '$author: ${post.caption}\n${result.shareUrl}'
          : '$author\n${result.shareUrl}';
      await SharePlus.instance.share(
        ShareParams(
          text: text,
          subject: 'Post by @${post.authorUsername}',
        ),
      );
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (e) {
      if (mounted) setState(() => _notice = e.toString());
    } finally {
      if (mounted) setState(() => _busyExternal = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = CupertinoColors.label.resolveFrom(context);
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    final accent = CupertinoColors.activeBlue.resolveFrom(context);
    final separator = CupertinoColors.separator.resolveFrom(context);

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Column(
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
            const Text('Share'),
          ],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
              child: CupertinoSearchTextField(
                key: const ValueKey('share-search-input'),
                controller: _search,
                placeholder: 'Search users or following',
                onChanged: _onSearchChanged,
              ),
            ),
            if (_notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _notice,
                    style: TextStyle(color: muted, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            Expanded(
              child: _loading && _results.isEmpty
                  ? const Center(child: CupertinoActivityIndicator())
                  : _results.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _query.isEmpty
                                  ? 'Follow people or search by username to share.'
                                  : 'No matching users found.',
                              style: TextStyle(color: muted),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : GridView.builder(
                          controller: widget.sheetScrollController,
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 14,
                            childAspectRatio: 0.85,
                          ),
                          itemCount: _results.length,
                          itemBuilder: (context, index) {
                            final user = _results[index];
                            final selected = _selected.contains(user.username);
                            return GestureDetector(
                              key: ValueKey('share-user-${user.username}'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _toggleRecipient(user.username),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: selected
                                                ? accent
                                                : const Color(0x00000000),
                                            width: 2.5,
                                          ),
                                        ),
                                        child: UserAvatar(
                                          username: user.username,
                                          avatarUrl: user.avatarUrl,
                                          radius: 30,
                                        ),
                                      ),
                                      if (selected)
                                        Positioned(
                                          right: 0,
                                          bottom: 0,
                                          child: Container(
                                            width: 22,
                                            height: 22,
                                            decoration: BoxDecoration(
                                              color: accent,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: CupertinoColors.white,
                                                width: 2,
                                              ),
                                            ),
                                            child: const Icon(
                                              LucideIcons.check,
                                              size: 12,
                                              color: CupertinoColors.white,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    user.displayName.isEmpty
                                        ? '@${user.username}'
                                        : user.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: selected
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: label,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: separator)),
              ),
              child: _selected.isNotEmpty
                  ? SizedBox(
                      width: double.infinity,
                      child: CupertinoButton.filled(
                        key: const ValueKey('share-send-button'),
                        onPressed: _sending ? null : _sendToSelected,
                        child: _sending
                            ? const CupertinoActivityIndicator(
                                color: CupertinoColors.white)
                            : Text(_selected.length == 1
                                ? 'Send to @${_selected.first}'
                                : 'Send to ${_selected.length} people'),
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _QuickShareAction(
                          key: const ValueKey('share-copy-link'),
                          icon: LucideIcons.link,
                          label: 'Copy link',
                          busy: _busyExternal,
                          onTap: () => _shareExternal(copyOnly: true),
                        ),
                        _QuickShareAction(
                          key: const ValueKey('share-external'),
                          icon: LucideIcons.share,
                          label: 'Share via…',
                          busy: _busyExternal,
                          onTap: () => _shareExternal(),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickShareAction extends StatelessWidget {
  const _QuickShareAction({
    super.key,
    required this.icon,
    required this.label,
    required this.busy,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = CupertinoColors.systemGrey5.resolveFrom(context);
    final fg = CupertinoColors.label.resolveFrom(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: busy ? null : onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 50,
            height: 50,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: busy
                ? const CupertinoActivityIndicator()
                : Icon(icon, size: 22, color: fg),
          ),
          const SizedBox(height: 6),
          Text(label, style: TextStyle(fontSize: 12, color: fg)),
        ],
      ),
    );
  }
}
