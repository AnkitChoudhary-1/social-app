import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'time_format.dart';
import 'user_avatar.dart';

class CommentsScreen extends StatefulWidget {
  const CommentsScreen({
    super.key,
    required this.api,
    required this.post,
    required this.onSessionExpired,
    this.onCountChanged,
    this.sheetScrollController,
  });

  final SocialApi api;
  final PostItem post;
  final VoidCallback onSessionExpired;
  final ValueChanged<int>? onCountChanged;
  final ScrollController? sheetScrollController;

  static Future<void> show(
    BuildContext context, {
    required SocialApi api,
    required PostItem post,
    required VoidCallback onSessionExpired,
    ValueChanged<int>? onCountChanged,
  }) {
    return showCupertinoSheet<void>(
      context: context,
      scrollableBuilder: (_, controller) => CommentsScreen(
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
        onCountChanged: onCountChanged,
        sheetScrollController: controller,
      ),
    );
  }

  @override
  State<CommentsScreen> createState() => _CommentsScreenState();
}

class _CommentsScreenState extends State<CommentsScreen> {
  final compose = TextEditingController();
  late final ScrollController scroll =
      widget.sheetScrollController ?? ScrollController();
  List<CommentItem> comments = [];
  String? nextCursor;
  bool loading = true, loadingMore = false, sending = false;
  late int count;
  String notice = '';

  @override
  void initState() {
    super.initState();
    count = widget.post.commentCount;
    _load();
  }

  @override
  void dispose() {
    compose.dispose();
    if (widget.sheetScrollController == null) scroll.dispose();
    super.dispose();
  }

  void _notifyCount() {
    widget.onCountChanged?.call(count);
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        notice = '';
      });
    }
    try {
      final page = await widget.api.comments(widget.post.id);
      if (!mounted) return;
      var countChanged = false;
      setState(() {
        comments = page.comments;
        nextCursor = page.nextCursor;
        loading = false;
        if (comments.length > count) {
          count = comments.length;
          countChanged = true;
        }
      });
      if (countChanged) _notifyCount();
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
          notice = 'Could not load comments. Please try again.';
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
      final page = await widget.api.comments(widget.post.id, cursor: cursor);
      if (!mounted) return;
      var countChanged = false;
      setState(() {
        comments = [...comments, ...page.comments];
        nextCursor = page.nextCursor;
        if (comments.length > count) {
          count = comments.length;
          countChanged = true;
        }
      });
      if (countChanged) _notifyCount();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not load more comments.');
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  Future<void> _send() async {
    final body = compose.text.trim();
    if (body.isEmpty || sending) return;
    if (body.runes.length > 1000) {
      setState(() => notice = 'Comment must be 1–1,000 characters.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      sending = true;
      notice = '';
    });
    try {
      final created = await widget.api.addComment(widget.post.id, body);
      if (!mounted) return;
      setState(() {
        comments = [...comments, created];
        count += 1;
        compose.clear();
      });
      _notifyCount();
      if (scroll.hasClients) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not post the comment.');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _delete(CommentItem comment) async {
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Delete comment?'),
        actions: [
          CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.api.deleteComment(comment.id);
      if (!mounted) return;
      setState(() {
        comments = comments.where((item) => item.id != comment.id).toList();
        if (count > 0) count -= 1;
      });
      _notifyCount();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not delete the comment.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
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
            const Text('Comments'),
          ],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child: Column(
            children: [
              if (notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Semantics(liveRegion: true, child: Text(notice)),
                ),
              Expanded(
                child: loading && comments.isEmpty
                    ? const Center(child: CupertinoActivityIndicator())
                    : comments.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                'No comments yet. Start the conversation.',
                                style: TextStyle(color: muted),
                              ),
                            ),
                          )
                        : ListView.separated(
                            controller: scroll,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: comments.length + (nextCursor == null ? 0 : 1),
                            separatorBuilder: (_, __) => const SizedBox(height: 2),
                            itemBuilder: (context, index) {
                              if (index == comments.length) {
                                return Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: CupertinoButton(
                                    onPressed: loadingMore ? null : _loadMore,
                                    child: loadingMore
                                        ? const CupertinoActivityIndicator()
                                        : const Text('Load more'),
                                  ),
                                );
                              }
                              final comment = comments[index];
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    UserAvatar(username: comment.authorUsername, radius: 16),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  comment.authorDisplayName.isEmpty
                                                      ? '@${comment.authorUsername}'
                                                      : '${comment.authorDisplayName}  @${comment.authorUsername}',
                                                  style: const TextStyle(
                                                      fontWeight: FontWeight.w600,
                                                      fontSize: 14),
                                                ),
                                              ),
                                              Text(relativeTime(comment.createdAt),
                                                  style: TextStyle(color: muted, fontSize: 12)),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(comment.body),
                                        ],
                                      ),
                                    ),
                                    if (comment.isMine)
                                      GestureDetector(
                                        key: ValueKey('delete-comment-${comment.id}'),
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () => _delete(comment),
                                        child: Padding(
                                          padding: const EdgeInsets.all(8),
                                          child: Icon(LucideIcons.trash,
                                              size: 18, color: muted),
                                        ),
                                      )
                                    else
                                      const SizedBox(width: 8),
                                  ],
                                ),
                              );
                            },
                          ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                        color: CupertinoColors.separator.resolveFrom(context)),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: CupertinoTextField(
                        key: const ValueKey('comment-input'),
                        controller: compose,
                        enabled: !sending,
                        minLines: 1,
                        maxLines: 4,
                        maxLength: 1000,
                        placeholder: 'Add a comment…',
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                    const SizedBox(width: 4),
                    CupertinoButton(
                      key: const ValueKey('send-comment'),
                      padding: const EdgeInsets.all(10),
                      onPressed: sending ? null : _send,
                      child: sending
                          ? const CupertinoActivityIndicator()
                          : const Icon(LucideIcons.send),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
