import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/social_api.dart';
import 'image_viewer_screen.dart';
import 'people_screen.dart';
import 'post_action_sheet.dart';
import 'post_image.dart';
import 'rich_text.dart';
import 'share_sheet.dart';
import 'time_format.dart';
import 'user_avatar.dart';
import 'zino_colors.dart';
import 'zino_like_animation.dart';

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

class _PostCardState extends State<PostCard> with TickerProviderStateMixin {
  final GlobalKey _imageKey = GlobalKey();
  final GlobalKey _likeIconKey = GlobalKey();
  final GlobalKey _bookmarkIconKey = GlobalKey();
  late final AnimationController _heartPulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  late final AnimationController _saveSnap = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );
  Offset? _lastDoubleTapLocal;
  Offset? _lastDoubleTapGlobal;
  int _mediaIndex = 0;

  @override
  void dispose() {
    _heartPulse.dispose();
    _saveSnap.dispose();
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
    launchZinoLikeAnimation(
      overlay: overlay,
      reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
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
      onArrive: () {
        if (mounted) _heartPulse.forward(from: 0);
      },
    );
  }

  void _handleToggleBookmark() {
    final post = widget.post;
    final willSave = !post.bookmarked;
    widget.onToggleBookmark?.call(post);
    if (!willSave) return;
    _saveSnap.forward(from: 0);
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final box =
        _bookmarkIconKey.currentContext?.findRenderObject() as RenderBox?;
    if (overlay == null || box == null || !box.hasSize) return;
    var lastCenter = box.localToGlobal(box.size.center(Offset.zero));
    launchZinoSaveBurst(
      overlay: overlay,
      reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
      getCenter: () {
        final b =
            _bookmarkIconKey.currentContext?.findRenderObject() as RenderBox?;
        if (b != null && b.hasSize && b.attached) {
          lastCenter = b.localToGlobal(b.size.center(Offset.zero));
        }
        return lastCenter;
      },
    );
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
    final palette = ZinoPalette.of(context);
    final label = palette.text;
    final red = zinoCoral;
    final accent = zinoCoral;
    final muted = palette.textMuted;
    final title = post.authorDisplayName.isEmpty
        ? '@${post.authorUsername}'
        : post.authorDisplayName;
    final showFollow = widget.onToggleFollow != null &&
        !post.authorIsMe &&
        !post.authorIsFollowing;

    final naturalRatio = post.naturalAspectRatio;
    final hasCarousel = post.media.length > 1;
    final isSingleGif = post.media.length == 1 && post.media.first.isGif;
    final carouselAspect = naturalRatio ?? 1.0;

    final image = GestureDetector(
      key: ValueKey('open-post-${post.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: (widget.allowFullScreenImage || widget.onOpenPost != null)
          ? _handleImageTap
          : null,
      onDoubleTapDown: _handleDoubleTapDown,
      onDoubleTap: _handleDoubleTap,
      child: hasCarousel
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  children: [
                    AspectRatio(
                      key: _imageKey,
                      aspectRatio: carouselAspect,
                      child: PageView.builder(
                        itemCount: post.media.length,
                        onPageChanged: (i) => setState(() => _mediaIndex = i),
                        itemBuilder: (ctx, i) => PostImage(
                          api: widget.api,
                          postId: post.id,
                          mediaIndex: i,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xAA000000),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${_mediaIndex + 1} / ${post.media.length}',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    if (_mediaIndex < post.media.length &&
                        post.media[_mediaIndex].isGif)
                      Positioned(
                        bottom: 10,
                        left: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xCC000000),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'GIF',
                            style: TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < post.media.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.symmetric(horizontal: 2.5),
                          width: i == _mediaIndex ? 14 : 5.5,
                          height: 5.5,
                          decoration: BoxDecoration(
                            color: i == _mediaIndex
                                ? ZinoPalette.coral
                                : palette.border,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            )
          : Stack(
              children: [
                naturalRatio != null
                    ? AspectRatio(
                        key: _imageKey,
                        aspectRatio: naturalRatio,
                        child: PostImage(
                          api: widget.api,
                          postId: post.id,
                          width: double.infinity,
                          fit: BoxFit.contain,
                        ),
                      )
                    : KeyedSubtree(
                        key: _imageKey,
                        child: PostImage(
                          api: widget.api,
                          postId: post.id,
                          width: double.infinity,
                          matchNaturalAspectRatio: true,
                        ),
                      ),
                if (isSingleGif)
                  Positioned(
                    bottom: 10,
                    left: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xCC000000),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'GIF',
                        style: TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );

    final pulseCurve = CurvedAnimation(
      parent: _heartPulse,
      curve: Curves.easeOutCubic,
    );
    final pulseScale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.42), weight: 35),
      TweenSequenceItem(tween: Tween(begin: 1.42, end: 0.90), weight: 35),
      TweenSequenceItem(tween: Tween(begin: 0.90, end: 1.0), weight: 30),
    ]).animate(pulseCurve);
    final pulseTurns = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: -6 / 360), weight: 35),
      TweenSequenceItem(tween: Tween(begin: -6 / 360, end: 2 / 360), weight: 35),
      TweenSequenceItem(tween: Tween(begin: 2 / 360, end: 0.0), weight: 30),
    ]).animate(pulseCurve);

    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.border, width: 0.6)),
      ),
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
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
                          radius: 19,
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
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: label,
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
                                          fontWeight: FontWeight.w700,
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
                    minimumSize: const Size(34, 34),
                    onPressed: _openPostMenu,
                    child: Icon(LucideIcons.ellipsis, size: 19, color: muted),
                  ),
                ),
              ],
            ),
          ),
          image,
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 10, 0),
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
                      padding: const EdgeInsets.fromLTRB(0, 6, 4, 2),
                      child: RotationTransition(
                        turns: pulseTurns,
                        child: ScaleTransition(
                          scale: pulseScale,
                          child: SizedBox(
                            key: _likeIconKey,
                            width: 24,
                            height: 24,
                            child: post.liked
                                ? CustomPaint(painter: _SolidHeartPainter(red))
                                : Icon(LucideIcons.heart,
                                    size: 22, color: label),
                          ),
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
                      padding: const EdgeInsets.fromLTRB(2, 6, 10, 2),
                      child: Text(
                        '${post.likeCount}',
                        style: TextStyle(
                          fontSize: 13.5,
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
                      size: 21, color: label),
                  color: label,
                  label: '${post.commentCount}',
                  semanticsLabel: 'Comments',
                  onTap: () => widget.onOpenComments(post),
                ),
                const SizedBox(width: 2),
                _PostAction(
                  key: ValueKey('share-${post.id}'),
                  iconWidget: Icon(LucideIcons.share, size: 20, color: label),
                  color: label,
                  label: post.shareCount > 0 ? '${post.shareCount}' : '',
                  semanticsLabel: 'Share post',
                  onTap: _openShareSheet,
                ),
                const Spacer(),
                if (widget.onToggleBookmark != null)
                  _PostAction(
                    key: ValueKey('bookmark-${post.id}'),
                    iconWidget: AnimatedBuilder(
                      animation: _saveSnap,
                      builder: (context, child) {
                        final t = Curves.easeOutCubic.transform(_saveSnap.value);
                        final double dy;
                        final double sx;
                        final double sy;
                        if (t < 0.32) {
                          final p = t / 0.32;
                          dy = 3.0 * p;
                          sx = 1.0 - 0.10 * p;
                          sy = 1.0 + 0.24 * p;
                        } else if (t < 0.68) {
                          final p = (t - 0.32) / 0.36;
                          dy = 3.0 - 5.0 * p;
                          sx = 0.90 + 0.20 * p;
                          sy = 1.24 - 0.32 * p;
                        } else {
                          final p = (t - 0.68) / 0.32;
                          dy = -2.0 + 2.0 * p;
                          sx = 1.10 - 0.10 * p;
                          sy = 0.92 + 0.08 * p;
                        }
                        return Transform.translate(
                          offset: Offset(0, dy),
                          child: Transform(
                            alignment: Alignment.topCenter,
                            transform: Matrix4.diagonal3Values(sx, sy, 1.0),
                            child: child,
                          ),
                        );
                      },
                      child: SizedBox(
                        key: _bookmarkIconKey,
                        width: 22,
                        height: 22,
                        child: post.bookmarked
                            ? const CustomPaint(
                                painter: _SolidBookmarkPainter(zinoCoral))
                            : Icon(LucideIcons.bookmark,
                                size: 21, color: label),
                      ),
                    ),
                    color: post.bookmarked ? zinoCoral : label,
                    label: '',
                    semanticsLabel:
                        post.bookmarked ? 'Remove bookmark' : 'Save post',
                    onTap: _handleToggleBookmark,
                  ),
              ],
            ),
          ),
          if (post.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '@${post.authorUsername} ',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: label,
                      ),
                    ),
                    ...buildSocialTextSpans(
                      context,
                      post.caption,
                      baseStyle: TextStyle(color: label),
                      api: widget.api,
                      onSessionExpired: widget.onSessionExpired,
                    ),
                  ],
                ),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, height: 1.45),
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
