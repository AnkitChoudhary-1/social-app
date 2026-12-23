import 'dart:math' as math;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/social_api.dart';
import 'image_viewer_screen.dart';
import 'post_image.dart';
import 'time_format.dart';
import 'user_avatar.dart';

class PostCard extends StatefulWidget {
  const PostCard({
    super.key,
    required this.api,
    required this.post,
    required this.onOpenProfile,
    required this.onToggleLike,
    this.onToggleBookmark,
    this.onShareCountChanged,
    required this.onOpenComments,
    this.onOpenPost,
    this.allowFullScreenImage = false,
  });

  final PostItem post;
  final SocialApi api;
  final ValueChanged<PostItem>? onOpenPost;
  final ValueChanged<String> onOpenProfile;
  final ValueChanged<PostItem> onToggleLike;
  final ValueChanged<PostItem>? onToggleBookmark;
  final ValueChanged<int>? onShareCountChanged;
  final ValueChanged<PostItem> onOpenComments;
  final bool allowFullScreenImage;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard>
    with SingleTickerProviderStateMixin {
  final GlobalKey _likeIconKey = GlobalKey();
  final GlobalKey _shareButtonKey = GlobalKey();
  late final AnimationController _heartPulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  Offset? _lastDoubleTapGlobal;

  @override
  void dispose() {
    _heartPulse.dispose();
    super.dispose();
  }

  void _handleDoubleTapDown(TapDownDetails details) {
    _lastDoubleTapGlobal = details.globalPosition;
  }

  void _handleDoubleTap() {
    final start = _lastDoubleTapGlobal;
    if (!widget.post.liked) {
      widget.onToggleLike(widget.post);
    }
    if (start != null) {
      _launchFlyingHeart(start);
    } else {
      _heartPulse.forward(from: 0);
    }
  }

  void _launchFlyingHeart(Offset startGlobal) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final likeBox =
        _likeIconKey.currentContext?.findRenderObject() as RenderBox?;
    if (overlay == null || likeBox == null || !likeBox.hasSize) {
      _heartPulse.forward(from: 0);
      return;
    }
    final targetGlobal =
        likeBox.localToGlobal(likeBox.size.center(Offset.zero));
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _FlyingHeartOverlay(
        start: startGlobal,
        end: targetGlobal,
        onComplete: () {
          entry.remove();
          if (mounted) _heartPulse.forward(from: 0);
        },
      ),
    );
    overlay.insert(entry);
  }

  Future<void> _showShareOptions() async {
    final action = await showCupertinoModalPopup<String>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Share post'),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(ctx, 'external'),
            child: const Text('Share link'),
          ),
          CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(ctx, 'message'),
            child: const Text('Send in Messages'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'external') {
      await _shareExternal();
    } else if (action == 'message') {
      await _shareInMessage();
    }
  }

  Future<void> _showNotice(String title, String message) async {
    if (!mounted) return;
    await showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _shareExternal() async {
    final post = widget.post;
    final box =
        _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    try {
      final result = await widget.api.sharePost(post.id, channel: 'external');
      widget.onShareCountChanged?.call(result.shareCount);
      if (result.isPrivate || result.shareUrl.isEmpty) {
        await _showNotice(
          'Private post',
          'This post is from a private account, so no public share link was created. You can send it in Messages to an approved follower.',
        );
        return;
      }
      final author = post.authorDisplayName.isEmpty
          ? '@${post.authorUsername}'
          : '${post.authorDisplayName} (@${post.authorUsername})';
      final parts = <String>[
        if (post.caption.isNotEmpty) '$author: ${post.caption}' else author,
        result.shareUrl,
      ];
      await SharePlus.instance.share(
        ShareParams(
          text: parts.join('\n'),
          subject: 'Post by @${post.authorUsername}',
          sharePositionOrigin: origin,
        ),
      );
    } catch (e) {
      await _showNotice('Could not share', e.toString());
    }
  }

  Future<void> _shareInMessage() async {
    final controller = TextEditingController();
    final recipient = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Send in Messages'),
        content: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: CupertinoTextField(
            key: const ValueKey('share-recipient-input'),
            controller: controller,
            placeholder: 'Recipient username',
            autocorrect: false,
            enableSuggestions: false,
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || recipient == null || recipient.isEmpty) return;
    try {
      final result = await widget.api.sharePost(
        widget.post.id,
        channel: 'message',
        recipientUsername: recipient,
      );
      widget.onShareCountChanged?.call(result.shareCount);
      await _showNotice('Sent', 'Shared this post with @$recipient.');
    } catch (e) {
      await _showNotice('Could not send', e.toString());
    }
  }

  void _handleImageTap() {
    if (widget.allowFullScreenImage) {
      ImageViewerScreen.show(
        context,
        api: widget.api,
        postId: widget.post.id,
        caption: widget.post.caption,
      );
      return;
    }
    widget.onOpenPost?.call(widget.post);
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final label = CupertinoColors.label.resolveFrom(context);
    final red = CupertinoColors.systemRed.resolveFrom(context);
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    final title = post.authorDisplayName.isEmpty
        ? '@${post.authorUsername}'
        : post.authorDisplayName;

    final image = GestureDetector(
      key: ValueKey('open-post-${post.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: (widget.allowFullScreenImage || widget.onOpenPost != null)
          ? _handleImageTap
          : null,
      onDoubleTapDown: _handleDoubleTapDown,
      onDoubleTap: _handleDoubleTap,
      child: AspectRatio(
        aspectRatio: 1,
        child: PostImage(api: widget.api, postId: post.id),
      ),
    );

    final pulseScale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.32), weight: 45),
      TweenSequenceItem(tween: Tween(begin: 1.32, end: 1.0), weight: 55),
    ]).animate(CurvedAnimation(parent: _heartPulse, curve: Curves.easeOut));

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.onOpenProfile(post.authorUsername),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: Row(
                children: [
                  UserAvatar(
                    username: post.authorUsername,
                    avatarUrl: post.authorAvatarUrl,
                    radius: 17,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (post.authorDisplayName.isNotEmpty)
                          Text(
                            '@${post.authorUsername}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: muted),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    relativeTime(post.createdAt),
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ),
            ),
          ),
          image,
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
            child: Row(
              children: [
                _PostAction(
                  key: ValueKey('like-${post.id}'),
                  iconWidget: ScaleTransition(
                    scale: pulseScale,
                    child: SizedBox(
                      key: _likeIconKey,
                      width: 24,
                      height: 24,
                      child: post.liked
                          ? CustomPaint(painter: _SolidHeartPainter(red))
                          : Icon(LucideIcons.heart, size: 23, color: label),
                    ),
                  ),
                  color: post.liked ? red : label,
                  label: '${post.likeCount}',
                  semanticsLabel: post.liked ? 'Unlike post' : 'Like post',
                  onTap: () {
                    widget.onToggleLike(post);
                    _heartPulse.forward(from: 0);
                  },
                ),
                const SizedBox(width: 2),
                _PostAction(
                  key: ValueKey('comments-${post.id}'),
                  iconWidget: Icon(LucideIcons.message_circle,
                      size: 23, color: label),
                  color: label,
                  label: '${post.commentCount}',
                  semanticsLabel: 'Comments',
                  onTap: () => widget.onOpenComments(post),
                ),
                const SizedBox(width: 2),
                _PostAction(
                  key: ValueKey('share-${post.id}'),
                  iconWidget: SizedBox(
                    key: _shareButtonKey,
                    child: Icon(LucideIcons.share, size: 22, color: label),
                  ),
                  color: label,
                  label: post.shareCount > 0 ? '${post.shareCount}' : '',
                  semanticsLabel: 'Share post',
                  onTap: _showShareOptions,
                ),
                const Spacer(),
                if (widget.onToggleBookmark != null)
                  _PostAction(
                    key: ValueKey('bookmark-${post.id}'),
                    iconWidget: SizedBox(
                      width: 23,
                      height: 23,
                      child: post.bookmarked
                          ? CustomPaint(painter: _SolidBookmarkPainter(label))
                          : Icon(LucideIcons.bookmark, size: 23, color: label),
                    ),
                    color: label,
                    label: '',
                    semanticsLabel:
                        post.bookmarked ? 'Remove bookmark' : 'Save post',
                    onTap: () => widget.onToggleBookmark!(post),
                  ),
              ],
            ),
          ),
          if (post.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '@${post.authorUsername} ',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: post.caption),
                  ],
                ),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, height: 1.3),
              ),
            ),
        ],
      ),
    );
  }
}

class _PostAction extends StatelessWidget {
  const _PostAction({
    super.key,
    required this.iconWidget,
    required this.color,
    required this.label,
    required this.semanticsLabel,
    required this.onTap,
  });

  final Widget iconWidget;
  final Color color;
  final String label;
  final String semanticsLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: semanticsLabel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                iconWidget,
                if (label.isNotEmpty) ...[
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
}

class _FlyingHeartOverlay extends StatefulWidget {
  const _FlyingHeartOverlay({
    required this.start,
    required this.end,
    required this.onComplete,
  });

  final Offset start;
  final Offset end;
  final VoidCallback onComplete;

  @override
  State<_FlyingHeartOverlay> createState() => _FlyingHeartOverlayState();
}

class _FlyingHeartOverlayState extends State<_FlyingHeartOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onComplete();
    });

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final red = CupertinoColors.systemRed.resolveFrom(context);
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final t = _controller.value;
          // Stage 1 (0..0.34): spring pop right at the tap location.
          // Stage 2 (0.34..1.0): fly smoothly along an arc to the like button.
          final Offset pos;
          final double scale;
          final double opacity;
          if (t < 0.34) {
            final p = t / 0.34;
            final pop = Curves.elasticOut.transform(p);
            pos = widget.start;
            scale = 0.35 + pop * 0.95;
            opacity = (p * 3).clamp(0.0, 1.0);
          } else {
            final p = Curves.easeInOutCubic.transform((t - 0.34) / 0.66);
            final midX = (widget.start.dx + widget.end.dx) / 2;
            final arcLift = math.sin(p * math.pi) * 34;
            pos = Offset(
              widget.start.dx + (widget.end.dx - widget.start.dx) * p +
                  (midX - widget.start.dx) * 0.08 * math.sin(p * math.pi),
              widget.start.dy +
                  (widget.end.dy - widget.start.dy) * p -
                  arcLift,
            );
            scale = 1.3 - p * 0.95;
            opacity = p > 0.85 ? (1.0 - (p - 0.85) / 0.15) : 1.0;
          }
          final size = 76 * scale.clamp(0.2, 1.6);
          return Stack(
            children: [
              Positioned(
                left: pos.dx - size / 2,
                top: pos.dy - size / 2,
                width: size,
                height: size,
                child: Opacity(
                  opacity: opacity.clamp(0.0, 1.0),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      boxShadow: [
                        BoxShadow(
                          color: red.withValues(alpha: 0.3),
                          blurRadius: 18,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: CustomPaint(painter: _SolidHeartPainter(red)),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SolidHeartPainter extends CustomPainter {
  const _SolidHeartPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.5, h * 0.88)
      ..cubicTo(w * 0.1, h * 0.62, w * 0.02, h * 0.3, w * 0.25, h * 0.16)
      ..cubicTo(w * 0.4, h * 0.07, w * 0.5, h * 0.21, w * 0.5, h * 0.26)
      ..cubicTo(w * 0.5, h * 0.21, w * 0.6, h * 0.07, w * 0.75, h * 0.16)
      ..cubicTo(w * 0.98, h * 0.3, w * 0.9, h * 0.62, w * 0.5, h * 0.88)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SolidHeartPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _SolidBookmarkPainter extends CustomPainter {
  const _SolidBookmarkPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.22, h * 0.12)
      ..lineTo(w * 0.78, h * 0.12)
      ..quadraticBezierTo(w * 0.84, h * 0.12, w * 0.84, h * 0.18)
      ..lineTo(w * 0.84, h * 0.88)
      ..lineTo(w * 0.5, h * 0.67)
      ..lineTo(w * 0.16, h * 0.88)
      ..lineTo(w * 0.16, h * 0.18)
      ..quadraticBezierTo(w * 0.16, h * 0.12, w * 0.22, h * 0.12)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SolidBookmarkPainter oldDelegate) =>
      oldDelegate.color != color;
}
