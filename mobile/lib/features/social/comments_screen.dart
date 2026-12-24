import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'mention_suggestions.dart';
import 'rich_text.dart';
import 'time_format.dart';
import 'user_avatar.dart';
import 'zino_colors.dart';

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
  static const _quickReplies = ['Nice shot', 'Love this', 'So good', 'Clean'];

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

  Future<void> _toggleCommentLike(CommentItem comment) async {
    final idx = comments.indexWhere((c) => c.id == comment.id);
    if (idx < 0) return;
    final wasLiked = comment.likedByMe;
    final prevCount = comment.likeCount;
    setState(() {
      comments[idx] = comment.copyWith(
        likedByMe: !wasLiked,
        likeCount: (prevCount + (wasLiked ? -1 : 1)).clamp(0, 1 << 30),
      );
    });
    try {
      final serverCount = wasLiked
          ? await widget.api.unlikeComment(comment.id)
          : await widget.api.likeComment(comment.id);
      if (!mounted) return;
      final currentIdx = comments.indexWhere((c) => c.id == comment.id);
      if (currentIdx >= 0) {
        setState(() {
          comments[currentIdx] = comments[currentIdx].copyWith(
            likedByMe: !wasLiked,
            likeCount: serverCount,
          );
        });
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (!mounted) return;
      final currentIdx = comments.indexWhere((c) => c.id == comment.id);
      if (currentIdx >= 0) {
        setState(() {
          comments[currentIdx] = comments[currentIdx].copyWith(
            likedByMe: wasLiked,
            likeCount: prevCount,
          );
        });
      }
    }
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
    final palette = ZinoPalette.of(context);
    final isSheet = widget.sheetScrollController != null;
    final topPad = isSheet ? 0.0 : MediaQuery.of(context).padding.top;

    return CupertinoPageScaffold(
      backgroundColor: palette.surface,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          children: [
            Container(
              padding:
                  EdgeInsets.fromLTRB(18, topPad + (isSheet ? 10 : 12), 16, 12),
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
                      Text(
                        'Comments',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: palette.text,
                        ),
                      ),
                      if (count > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          '· $count',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                      const Spacer(),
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
                ],
              ),
            ),
            if (notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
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
            Expanded(
              child: loading && comments.isEmpty
                  ? const Center(child: CupertinoActivityIndicator())
                  : comments.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              'No comments yet. Start the conversation.',
                              style: TextStyle(color: palette.textMuted),
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: scroll,
                          padding: const EdgeInsets.fromLTRB(16, 10, 8, 12),
                          itemCount:
                              comments.length + (nextCursor == null ? 0 : 1),
                          itemBuilder: (context, index) {
                            if (index == comments.length) {
                              return Padding(
                                padding: const EdgeInsets.all(12),
                                child: Center(
                                  child: CupertinoButton(
                                    onPressed: loadingMore ? null : _loadMore,
                                    child: loadingMore
                                        ? const CupertinoActivityIndicator()
                                        : const Text(
                                            'Load more',
                                            style: TextStyle(
                                                color: ZinoPalette.coral),
                                          ),
                                  ),
                                ),
                              );
                            }
                            final comment = comments[index];
                            final isAuthor = comment.authorUsername ==
                                widget.post.authorUsername;
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  UserAvatar(
                                    username: comment.authorUsername,
                                    radius: 17,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                comment.authorDisplayName.isEmpty
                                                    ? '@${comment.authorUsername}'
                                                    : comment.authorDisplayName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13,
                                                  color: palette.text,
                                                ),
                                              ),
                                            ),
                                            if (isAuthor) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 1),
                                                decoration: BoxDecoration(
                                                  color: ZinoPalette.coral
                                                      .withValues(alpha: 0.12),
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          999),
                                                ),
                                                child: const Text(
                                                  'Author',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w700,
                                                    color: ZinoPalette.coral,
                                                  ),
                                                ),
                                              ),
                                            ],
                                            const SizedBox(width: 6),
                                            Text(
                                              relativeTime(comment.createdAt),
                                              style: TextStyle(
                                                color: palette.textMuted,
                                                fontSize: 11.5,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text.rich(
                                          TextSpan(
                                            children: buildSocialTextSpans(
                                              context,
                                              comment.body,
                                              baseStyle: TextStyle(
                                                fontSize: 13.5,
                                                height: 1.4,
                                                color: palette.text,
                                              ),
                                              api: widget.api,
                                              onSessionExpired:
                                                  widget.onSessionExpired,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  GestureDetector(
                                    key:
                                        ValueKey('like-comment-${comment.id}'),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _toggleCommentLike(comment),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 6),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            LucideIcons.heart,
                                            size: 16,
                                            color: comment.likedByMe
                                                ? ZinoPalette.coral
                                                : palette.textMuted,
                                          ),
                                          if (comment.likeCount > 0)
                                            Padding(
                                              padding:
                                                  const EdgeInsets.only(top: 2),
                                              child: Text(
                                                '${comment.likeCount}',
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: comment.likedByMe
                                                      ? ZinoPalette.coral
                                                      : palette.textMuted,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (comment.isMine)
                                    GestureDetector(
                                      key: ValueKey(
                                          'delete-comment-${comment.id}'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => _delete(comment),
                                      child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: Icon(LucideIcons.trash,
                                            size: 16, color: palette.textMuted),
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
              padding: EdgeInsets.fromLTRB(
                  14, 8, 14, 12 + MediaQuery.of(context).padding.bottom),
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(top: BorderSide(color: palette.border)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 30,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _quickReplies.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, i) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          compose.text = _quickReplies[i];
                          compose.selection = TextSelection.fromPosition(
                            TextPosition(offset: compose.text.length),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: palette.surfaceSubtle,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: palette.border),
                          ),
                          child: Text(
                            _quickReplies[i],
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: palette.text,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 9),
                  MentionSuggestions(api: widget.api, controller: compose),
                  Row(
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
                          placeholderStyle: TextStyle(
                            color: palette.textMuted,
                            fontSize: 13.5,
                          ),
                          style: TextStyle(color: palette.text, fontSize: 13.5),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _send(),
                          decoration: BoxDecoration(
                            color: palette.phoneBg,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(color: palette.border),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        key: const ValueKey('send-comment'),
                        behavior: HitTestBehavior.opaque,
                        onTap: sending ? null : _send,
                        child: Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: sending
                                ? ZinoPalette.coral.withValues(alpha: 0.55)
                                : ZinoPalette.coral,
                            shape: BoxShape.circle,
                          ),
                          child: sending
                              ? const CupertinoActivityIndicator(
                                  color: CupertinoColors.white, radius: 8)
                              : const Icon(LucideIcons.send,
                                  size: 17, color: CupertinoColors.white),
                        ),
                      ),
                    ],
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
