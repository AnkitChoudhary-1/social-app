import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/social_api.dart';
import 'post_image.dart';
import 'time_format.dart';
import 'user_avatar.dart';

class PostCard extends StatelessWidget {
  const PostCard({
    super.key,
    required this.api,
    required this.post,
    required this.onOpenProfile,
    required this.onToggleLike,
    this.onToggleBookmark,
    required this.onOpenComments,
    this.onOpenPost,
  });

  final PostItem post;
  final SocialApi api;
  final ValueChanged<PostItem>? onOpenPost;
  final ValueChanged<String> onOpenProfile;
  final ValueChanged<PostItem> onToggleLike;
  final ValueChanged<PostItem>? onToggleBookmark;
  final ValueChanged<PostItem> onOpenComments;

  @override
  Widget build(BuildContext context) {
    final label = CupertinoColors.label.resolveFrom(context);
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    final title = post.authorDisplayName.isEmpty
        ? '@${post.authorUsername}'
        : post.authorDisplayName;

    Widget image = AspectRatio(
      aspectRatio: 1,
      child: PostImage(api: api, postId: post.id),
    );
    if (onOpenPost != null) {
      image = GestureDetector(
        key: ValueKey('open-post-${post.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => onOpenPost!(post),
        child: image,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onOpenProfile(post.authorUsername),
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
                            style: TextStyle(
                              fontSize: 12,
                              color: muted,
                            ),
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
                  icon: post.liked
                      ? CupertinoIcons.heart_fill
                      : CupertinoIcons.heart,
                  color: post.liked
                      ? CupertinoColors.systemRed.resolveFrom(context)
                      : label,
                  label: '${post.likeCount}',
                  semanticsLabel: post.liked ? 'Unlike post' : 'Like post',
                  onTap: () => onToggleLike(post),
                ),
                const SizedBox(width: 2),
                _PostAction(
                  key: ValueKey('comments-${post.id}'),
                  icon: CupertinoIcons.chat_bubble,
                  color: label,
                  label: '${post.commentCount}',
                  semanticsLabel: 'Comments',
                  onTap: () => onOpenComments(post),
                ),
                const Spacer(),
                if (onToggleBookmark != null)
                  _PostAction(
                    key: ValueKey('bookmark-${post.id}'),
                    icon: post.bookmarked
                        ? CupertinoIcons.bookmark_fill
                        : CupertinoIcons.bookmark,
                    color: label,
                    label: '',
                    semanticsLabel:
                        post.bookmarked ? 'Remove bookmark' : 'Save post',
                    onTap: () => onToggleBookmark!(post),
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
    required this.icon,
    required this.color,
    required this.label,
    required this.semanticsLabel,
    required this.onTap,
  });

  final IconData icon;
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
                Icon(icon, size: 25, color: color),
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
