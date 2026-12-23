import 'dart:math' as math;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/social_api.dart';
import 'image_viewer_screen.dart';
import 'people_screen.dart';
import 'post_action_sheet.dart';
import 'post_image.dart';
import 'share_sheet.dart';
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
    this.onToggleFollow,
    this.onShareCountChanged,
    this.onPostChanged,
    this.onPostDeleted,
    required this.onOpenComments,
    required this.onSessionExpired,
    this.onOpenPost,
    this.allowFullScreenImage = false,
  });

  final PostItem post;
  final SocialApi api;
  final ValueChanged<PostItem>? onOpenPost;
  final ValueChanged<String> onOpenProfile;
  final ValueChanged<PostItem> onToggleLike;
  final ValueChanged<PostItem>? onToggleBookmark;
  final ValueChanged<PostItem>? onToggleFollow;
  final ValueChanged<int>? onShareCountChanged;
  final ValueChanged<PostItem>? onPostChanged;
  final ValueChanged<PostItem>? onPostDeleted;
  final ValueChanged<PostItem> onOpenComments;
  final VoidCallback onSessionExpired;
  final bool allowFullScreenImage;

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard>
    with SingleTickerProviderStateMixin {
  final GlobalKey _imageKey = GlobalKey();
  final GlobalKey _likeIconKey = GlobalKey();
  late final AnimationController _heartPulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  Offset? _lastDoubleTapLocal;
  Offset? _lastDoubleTapGlobal;

  @override
  void dispose() {
    _heartPulse.dispose();
    super.dispose();
  }

  void _handleDoubleTapDown(TapDownDetails details) {
    _lastDoubleTapLocal = details.localPosition;
    _lastDoubleTapGlobal = details.globalPosition;
  }

  void _handleDoubleTap() {
    final startLocal = _lastDoubleTapLocal;
    final startGlobal = _lastDoubleTapGlobal;
    if (!widget.post.liked) {
      widget.onToggleLike(widget.post);
    }
    if (startGlobal != null) {
      _launchFlyingHeart(startLocal, startGlobal);
    } else {
      _heartPulse.forward(from: 0);
    }
  }

  Offset? _currentStartGlobal(Offset? startLocal, Offset fallback) {
    if (startLocal == null) return fallback;
    final box = _imageKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return fallback;
    return box.localToGlobal(startLocal);
  }

  Offset? _currentLikeCenterGlobal(Offset fallback) {
    final box = _likeIconKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return fallback;
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  void _launchFlyingHeart(Offset? startLocal, Offset startGlobal) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final likeBox =
        _likeIconKey.currentContext?.findRenderObject() as RenderBox?;
    if (overlay == null || likeBox == null || !likeBox.hasSize) {
      _heartPulse.forward(from: 0);
      return;
    }
    var lastStart = startGlobal;
    var lastEnd = likeBox.localToGlobal(likeBox.size.center(Offset.zero));
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _FlyingHeartOverlay(
        getStart: () {
          final next = _currentStartGlobal(startLocal, lastStart);
          if (next != null) lastStart = next;
          return lastStart;
        },
        getEnd: () {
          final next = _currentLikeCenterGlobal(lastEnd);
          if (next != null) lastEnd = next;
          return lastEnd;
        },
        onComplete: () {
          entry.remove();
          if (mounted) _heartPulse.forward(from: 0);
        },
      ),
    );
    overlay.insert(entry);
  }

  void _openPostMenu() {
    showPostActionSheet(
      context,
      api: widget.api,
      post: widget.post,
      onSessionExpired: widget.onSessionExpired,
      onPostChanged: widget.onPostChanged,
      onPostDeleted: widget.onPostDeleted,
      onShareCountChanged: widget.onShareCountChanged,
    );
  }

  void _openShareSheet() {
    ShareSheet.show(
      context,
      api: widget.api,
      post: widget.post,
      onSessionExpired: widget.onSessionExpired,
      onShareCountChanged: widget.onShareCountChanged,
    );
  }

  void _openLikesSheet() {
    PeopleScreen.showLikes(
      context,
      api: widget.api,
      postId: widget.post.id,
      onSessionExpired: widget.onSessionExpired,
    );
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
    final accent = CupertinoColors.activeBlue.resolveFrom(context);
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    final title = post.authorDisplayName.isEmpty
        ? '@${post.authorUsername}'
        : post.authorDisplayName;
    final showFollow = widget.onToggleFollow != null &&
        !post.authorIsMe &&
        !post.authorIsFollowing;

    final image = GestureDetector(
      key: ValueKey('open-post-${post.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: (widget.allowFullScreenImage || widget.onOpenPost != null)
          ? _handleImageTap
          : null,
      onDoubleTapDown: _handleDoubleTapDown,
      onDoubleTap: _handleDoubleTap,
      child: AspectRatio(
        key: _imageKey,
        aspectRatio: post.displayAspectRatio,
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
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onOpenProfile(post.authorUsername),
                    child: Row(
                      children: [
                        UserAvatar(
                          username: post.authorUsername,
                          avatarUrl: post.authorAvatarUrl,
                          radius: 17,
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (showFollow) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      '·',
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: muted,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    GestureDetector(
                                      key: ValueKey(
                                          'follow-author-${post.id}'),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () =>
                                          widget.onToggleFollow!(post),
                                      child: Text(
                                        post.authorFollowRequested
                                            ? 'Requested'
                                            : 'Follow',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: post.authorFollowRequested
                                              ? muted
                                              : accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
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
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  relativeTime(post.createdAt),
                  style: TextStyle(fontSize: 12, color: muted),
                ),
                const SizedBox(width: 2),
                Semantics(
                  button: true,
                  label: 'Post options',
                  child: CupertinoButton(
                    key: ValueKey('post-menu-${post.id}'),
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(38, 38),
                    onPressed: _openPostMenu,
                    child: Icon(LucideIcons.ellipsis, size: 19, color: muted),
                  ),
                ),
              ],
            ),
          ),
          image,
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: post.liked ? 'Unlike post' : 'Like post',
                  child: GestureDetector(
                    key: ValueKey('like-${post.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      widget.onToggleLike(post);
                      _heartPulse.forward(from: 0);
                    },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
                      child: ScaleTransition(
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
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'View likes',
                  child: GestureDetector(
                    key: ValueKey('like-count-${post.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: _openLikesSheet,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(2, 8, 10, 8),
                      child: Text(
                        '${post.likeCount}',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: post.liked ? red : label,
                        ),
                      ),
                    ),
                  ),
                ),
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
                  iconWidget: Icon(LucideIcons.share, size: 22, color: label),
                  color: label,
                  label: post.shareCount > 0 ? '${post.shareCount}' : '',
                  semanticsLabel: 'Share post',
                  onTap: _openShareSheet,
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
    required this.getStart,
    required this.getEnd,
    required this.onComplete,
  });

  final Offset Function() getStart;
  final Offset Function() getEnd;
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
          // Recompute both endpoints every frame so sudden scrolling keeps
          // the heart locked onto the photo and aimed at the moving icon.
          final start = widget.getStart();
          final end = widget.getEnd();
          final t = _controller.value;
          final Offset pos;
          final double scale;
          final double opacity;
          if (t < 0.34) {
            final p = t / 0.34;
            final pop = Curves.elasticOut.transform(p);
            pos = start;
            scale = 0.35 + pop * 0.95;
            opacity = (p * 3).clamp(0.0, 1.0);
          } else {
            final p = Curves.easeInOutCubic.transform((t - 0.34) / 0.66);
            final arcLift = math.sin(p * math.pi) * 34;
            pos = Offset(
              start.dx + (end.dx - start.dx) * p,
              start.dy + (end.dy - start.dy) * p - arcLift,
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
