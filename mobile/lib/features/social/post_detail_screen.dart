import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'comments_screen.dart';
import 'post_card.dart';
import 'people_screen.dart';
import 'profile_screen.dart';

class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({super.key, required this.api, required this.postId, required this.onSessionExpired});
  final SocialApi api;
  final String postId;
  final VoidCallback onSessionExpired;
  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  PostItem? post;
  String? me;
  String notice = '';
  bool loading = true, busy = false;
  @override
  void initState() { super.initState(); _load(); }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {busy = true; notice = '';});
    try { await action();
    } on SessionExpired { if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) { if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) { if (mounted) setState(() => notice = e.message);
    } catch (_) { if (mounted) setState(() => notice = 'Could not complete the request. Please try again.');
    } finally { if (mounted) setState(() {busy = false; loading = false;}); }
  }

  Future<void> _load() => _run(() async {
    final loaded = await widget.api.post(widget.postId);
    final profile = await widget.api.me();
    if (mounted) setState(() {post = loaded; me = profile.userId;});
  });

  Future<void> _edit() async {
    final current = post; if (current == null) return;
    final caption = await Navigator.of(context).push<String>(CupertinoPageRoute(
      builder: (_) => _CaptionEditor(initial: current.caption)));
    if (caption == null || !mounted) return;
    await _run(() async {
      final updated = await widget.api.updateCaption(current.id, caption);
      if (mounted) setState(() => post = updated);
    });
  }

  Future<void> _delete() async {
    final confirmed = await showCupertinoDialog<bool>(context: context, builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Delete post?'), content: const Text('This cannot be undone.'), actions: [
        CupertinoDialogAction(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        CupertinoDialogAction(isDestructiveAction: true, onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
      ]));
    if (confirmed != true || !mounted) return;
    await _run(() async {await widget.api.deletePost(widget.postId); if (mounted) Navigator.pop(context);});
  }

  Future<void> _report() async {
    final reason = await Navigator.of(context).push<String>(CupertinoPageRoute(
      builder: (_) => const _CaptionEditor(initial: '', report: true)));
    if (reason == null || !mounted) return;
    await _run(() async {
      await widget.api.report(targetType: 'post', targetId: widget.postId, reason: reason);
      if (mounted) setState(() => notice = 'Report submitted.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = post;
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(middle: Text('Post')),
      child: SafeArea(child: loading ? const Center(child: CupertinoActivityIndicator()) : ListView(children: [
        if (notice.isNotEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(notice)),
        if (current == null) CupertinoButton(onPressed: busy ? null : _load, child: const Text('Retry'))
        else ...[
          PostCard(
            api: widget.api,
            post: current,
            allowFullScreenImage: true,
            onSessionExpired: widget.onSessionExpired,
            onShareCountChanged: (count) {
              if (mounted) {
                setState(() => post = post?.copyWith(shareCount: count));
              }
            },
            onOpenProfile: (u) => Navigator.of(context).push(CupertinoPageRoute(
                builder: (_) => ProfileScreen(
                    api: widget.api,
                    username: u,
                    onSessionExpired: widget.onSessionExpired))),
            onToggleLike: (_) => _run(() async {
              if (current.liked) {await widget.api.unlikePost(current.id);} else {await widget.api.likePost(current.id);}
              final updated = await widget.api.post(current.id); if (mounted) setState(() => post = updated);
            }),
            onToggleBookmark: (_) => _run(() async {
              if (current.bookmarked) {await widget.api.unbookmarkPost(current.id);} else {await widget.api.bookmarkPost(current.id);}
              final updated = await widget.api.post(current.id); if (mounted) setState(() => post = updated);
            }),
            onOpenComments: (_) async {
              await CommentsScreen.show(
                context,
                api: widget.api,
                post: current,
                onSessionExpired: widget.onSessionExpired,
              );
              if (mounted) _load();
            },
          ),
          CupertinoButton(onPressed: () => Navigator.of(context).push(CupertinoPageRoute(builder: (_) => PeopleScreen(
            api: widget.api, postId: current.id, onSessionExpired: widget.onSessionExpired))), child: Text('View likes (${current.likeCount})')),
          if (me == current.authorUserId) ...[
            CupertinoButton(onPressed: busy ? null : _edit, child: const Text('Edit caption')),
            CupertinoButton(onPressed: busy ? null : _delete, child: const Text('Delete post', style: TextStyle(color: CupertinoColors.systemRed))),
          ] else CupertinoButton(onPressed: busy ? null : _report, child: const Text('Report post')),
          if (busy) const Center(child: CupertinoActivityIndicator()),
        ],
      ])),
    );
  }
}

class _CaptionEditor extends StatefulWidget {
  const _CaptionEditor({required this.initial, this.report = false});
  final String initial;
  final bool report;
  @override
  State<_CaptionEditor> createState() => _CaptionEditorState();
}
class _CaptionEditorState extends State<_CaptionEditor> {
  late final controller = TextEditingController(text: widget.initial);
  String notice = '';
  @override
  void dispose() {controller.dispose(); super.dispose();}
  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    navigationBar: CupertinoNavigationBar(middle: Text(widget.report ? 'Report post' : 'Edit caption')),
    child: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
      CupertinoTextField(key: const ValueKey('edit-caption'), controller: controller, minLines: 4, maxLines: 10,
        maxLength: widget.report ? 500 : 2200, placeholder: widget.report ? 'Reason for report' : 'Write a caption'),
      if (notice.isNotEmpty) Text(notice),
      CupertinoButton.filled(onPressed: () {
        final text = controller.text.trim();
        if (widget.report && text.isEmpty) {setState(() => notice = 'Enter a reason.'); return;}
        Navigator.pop(context, text);
      }, child: Text(widget.report ? 'Submit' : 'Save caption')),
    ])),
  );
}
