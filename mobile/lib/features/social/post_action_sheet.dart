import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'share_sheet.dart';

enum PostAction {
  share,
  editCaption,
  revokeShareLinks,
  deletePost,
  reportPost,
}

Future<void> showPostActionSheet(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
  ValueChanged<PostItem>? onPostChanged,
  ValueChanged<PostItem>? onPostDeleted,
  ValueChanged<int>? onShareCountChanged,
}) async {
  final isOwner = post.authorIsMe;
  final action = await showCupertinoModalPopup<PostAction>(
    context: context,
    builder: (ctx) => CupertinoActionSheet(
      actions: [
        CupertinoActionSheetAction(
          key: const ValueKey('post-action-share'),
          onPressed: () => Navigator.pop(ctx, PostAction.share),
          child: const Text('Share…'),
        ),
        if (isOwner) ...[
          CupertinoActionSheetAction(
            key: const ValueKey('post-action-edit'),
            onPressed: () => Navigator.pop(ctx, PostAction.editCaption),
            child: const Text('Edit caption'),
          ),
          if (post.shareCount > 0)
            CupertinoActionSheetAction(
              key: const ValueKey('post-action-revoke-links'),
              onPressed: () => Navigator.pop(ctx, PostAction.revokeShareLinks),
              child: const Text('Revoke share links'),
            ),
          CupertinoActionSheetAction(
            key: const ValueKey('post-action-delete'),
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, PostAction.deletePost),
            child: const Text('Delete post'),
          ),
        ] else
          CupertinoActionSheetAction(
            key: const ValueKey('post-action-report'),
            onPressed: () => Navigator.pop(ctx, PostAction.reportPost),
            child: const Text('Report post'),
          ),
      ],
      cancelButton: CupertinoActionSheetAction(
        key: const ValueKey('post-action-cancel'),
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Cancel'),
      ),
    ),
  );
  if (!context.mounted || action == null) return;

  switch (action) {
    case PostAction.share:
      await ShareSheet.show(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
        onShareCountChanged: onShareCountChanged,
      );
    case PostAction.editCaption:
      await _editCaption(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
        onPostChanged: onPostChanged,
      );
    case PostAction.revokeShareLinks:
      await _revokeShareLinks(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
      );
    case PostAction.deletePost:
      await _deletePost(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
        onPostDeleted: onPostDeleted,
      );
    case PostAction.reportPost:
      await _reportPost(
        context,
        api: api,
        post: post,
        onSessionExpired: onSessionExpired,
      );
  }
}

Future<void> _showInfo(BuildContext context, String title, String body) async {
  if (!context.mounted) return;
  await showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

Future<void> _editCaption(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
  ValueChanged<PostItem>? onPostChanged,
}) async {
  final caption = await Navigator.of(context).push<String>(
    CupertinoPageRoute(
      builder: (_) => PostTextEditorScreen(initial: post.caption),
    ),
  );
  if (caption == null || !context.mounted) return;
  try {
    final updated = await api.updateCaption(post.id, caption);
    onPostChanged?.call(updated);
  } on SessionExpired {
    if (context.mounted) onSessionExpired();
  } on AuthException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not update', e.message);
  } on SocialException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not update', e.message);
  } catch (_) {
    if (context.mounted) {
      await _showInfo(context, 'Could not update', 'Please try again.');
    }
  }
}

Future<void> _deletePost(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
  ValueChanged<PostItem>? onPostDeleted,
}) async {
  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Delete post?'),
      content: const Text('This can’t be undone.'),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await api.deletePost(post.id);
    onPostDeleted?.call(post);
  } on SessionExpired {
    if (context.mounted) onSessionExpired();
  } on AuthException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not delete', e.message);
  } on SocialException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not delete', e.message);
  } catch (_) {
    if (context.mounted) {
      await _showInfo(context, 'Could not delete', 'Please try again.');
    }
  }
}

Future<void> _revokeShareLinks(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
}) async {
  final confirmed = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Revoke all share links?'),
      content:
          const Text('Existing public links for this post will stop working.'),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Revoke'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await api.revokeShareLinks(post.id);
    if (context.mounted) {
      await _showInfo(
        context,
        'Share links revoked',
        'Previous share links for this post are no longer active.',
      );
    }
  } on SessionExpired {
    if (context.mounted) onSessionExpired();
  } on AuthException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not revoke', e.message);
  } on SocialException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not revoke', e.message);
  } catch (_) {
    if (context.mounted) {
      await _showInfo(context, 'Could not revoke', 'Please try again.');
    }
  }
}

Future<void> _reportPost(
  BuildContext context, {
  required SocialApi api,
  required PostItem post,
  required VoidCallback onSessionExpired,
}) async {
  final reason = await Navigator.of(context).push<String>(
    CupertinoPageRoute(
      builder: (_) => const PostTextEditorScreen(initial: '', report: true),
    ),
  );
  if (reason == null || !context.mounted) return;
  try {
    await api.report(targetType: 'post', targetId: post.id, reason: reason);
    if (context.mounted) {
      await _showInfo(context, 'Report submitted', 'Thanks for letting us know.');
    }
  } on SessionExpired {
    if (context.mounted) onSessionExpired();
  } on AuthException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not report', e.message);
  } on SocialException catch (e) {
    if (context.mounted) await _showInfo(context, 'Could not report', e.message);
  } catch (_) {
    if (context.mounted) {
      await _showInfo(context, 'Could not report', 'Please try again.');
    }
  }
}

class PostTextEditorScreen extends StatefulWidget {
  const PostTextEditorScreen({
    super.key,
    required this.initial,
    this.report = false,
  });

  final String initial;
  final bool report;

  @override
  State<PostTextEditorScreen> createState() => _PostTextEditorScreenState();
}

class _PostTextEditorScreenState extends State<PostTextEditorScreen> {
  late final TextEditingController controller =
      TextEditingController(text: widget.initial);
  String notice = '';

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
        navigationBar: CupertinoNavigationBar(
          middle: Text(widget.report ? 'Report post' : 'Edit caption'),
        ),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              CupertinoTextField(
                key: const ValueKey('edit-caption'),
                controller: controller,
                minLines: 4,
                maxLines: 10,
                maxLength: widget.report ? 500 : 2200,
                placeholder:
                    widget.report ? 'Reason for report' : 'Write a caption',
                padding: const EdgeInsets.all(14),
              ),
              if (notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(notice),
                ),
              const SizedBox(height: 12),
              CupertinoButton.filled(
                key: const ValueKey('submit-post-text'),
                onPressed: () {
                  final text = controller.text.trim();
                  if (widget.report && text.isEmpty) {
                    setState(() => notice = 'Enter a reason.');
                    return;
                  }
                  Navigator.pop(context, text);
                },
                child: Text(widget.report ? 'Submit' : 'Save caption'),
              ),
            ],
          ),
        ),
      );
}
