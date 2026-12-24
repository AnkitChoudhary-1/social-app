import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'user_avatar.dart';
import 'zino_colors.dart';

/// Brand-colored (Zino coral) forward message picker sheet.
class ForwardSheet extends StatefulWidget {
  const ForwardSheet({
    super.key,
    required this.api,
    required this.message,
    required this.onSessionExpired,
    this.sheetScrollController,
  });

  final SocialApi api;
  final MessageItem message;
  final VoidCallback onSessionExpired;
  final ScrollController? sheetScrollController;

  static Future<void> show(
    BuildContext context, {
    required SocialApi api,
    required MessageItem message,
    required VoidCallback onSessionExpired,
  }) {
    return showCupertinoSheet<void>(
      context: context,
      scrollableBuilder: (_, controller) => ForwardSheet(
        api: api,
        message: message,
        onSessionExpired: onSessionExpired,
        sheetScrollController: controller,
      ),
    );
  }

  @override
  State<ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardTarget {
  final String key;
  final String username;
  final String displayName;
  final String avatarUrl;
  final String? conversationId;

  const _ForwardTarget({
    required this.key,
    required this.username,
    required this.displayName,
    this.avatarUrl = '',
    this.conversationId,
  });
}

class _ForwardSheetState extends State<ForwardSheet> {
  final search = TextEditingController();
  late final ScrollController scroll =
      widget.sheetScrollController ?? ScrollController();
  List<_ForwardTarget> targets = [];
  final Set<String> sentKeys = {};
  final Set<String> sendingKeys = {};
  bool loading = true;
  String query = '';
  String notice = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    search.dispose();
    if (widget.sheetScrollController == null) scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final convPage = await widget.api.conversations();
      final items = <_ForwardTarget>[];
      final seen = <String>{};
      for (final c in convPage.conversations) {
        if (seen.add(c.peerUsername.toLowerCase())) {
          items.add(_ForwardTarget(
            key: 'c:${c.id}',
            username: c.peerUsername,
            displayName: c.peerDisplayName,
            avatarUrl: c.peerAvatarUrl,
            conversationId: c.id,
          ));
        }
      }
      if (!mounted) return;
      setState(() {
        targets = items;
        loading = false;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) {
        setState(() {
          loading = false;
          notice = 'Could not load conversations.';
        });
      }
    }
  }

  Future<void> _forwardTo(_ForwardTarget target) async {
    if (sendingKeys.contains(target.key) || sentKeys.contains(target.key)) {
      return;
    }
    setState(() {
      sendingKeys.add(target.key);
      notice = '';
    });
    try {
      final convId = target.conversationId ??
          (await widget.api.createConversation(target.username)).id;
      await widget.api.forwardMessage(widget.message.id, convId);
      if (!mounted) return;
      setState(() => sentKeys.add(target.key));
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not forward message.');
    } finally {
      if (mounted) setState(() => sendingKeys.remove(target.key));
    }
  }

  String _preview() {
    final m = widget.message;
    if (m.body.isNotEmpty) return m.body;
    switch (m.messageType) {
      case 'video':
        return 'Video';
      case 'image':
        return 'Photo';
      case 'post_share':
        return 'Shared post';
      default:
        return 'Message';
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final q = query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? targets
        : targets
            .where((t) =>
                t.username.toLowerCase().contains(q) ||
                t.displayName.toLowerCase().contains(q))
            .toList();

    return CupertinoPageScaffold(
      backgroundColor: palette.surface,
      child: Column(
        children: [
          // Brand coral header
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            decoration: const BoxDecoration(
              color: ZinoPalette.coral,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: const Color(0x66FFFFFF),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Row(
                  children: [
                    const Icon(LucideIcons.send,
                        color: CupertinoColors.white, size: 19),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Forward message',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: CupertinoColors.white,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
                      child: const Text(
                        'Done',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: CupertinoColors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0x28FFFFFF),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _preview(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: CupertinoColors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Coral-accented search field
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: CupertinoSearchTextField(
              controller: search,
              placeholder: 'Search chats',
              onChanged: (v) => setState(() => query = v),
              decoration: BoxDecoration(
                color: palette.surfaceSubtle,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: ZinoPalette.coral.withValues(alpha: 0.45),
                ),
              ),
            ),
          ),
          if (notice.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
              child: Text(
                notice,
                style: const TextStyle(
                  color: ZinoPalette.coral,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Expanded(
            child: loading
                ? const Center(child: CupertinoActivityIndicator())
                : filtered.isEmpty
                    ? Center(
                        child: Text(
                          'No matching conversations',
                          style: TextStyle(color: palette.textMuted),
                        ),
                      )
                    : ListView.separated(
                        controller: scroll,
                        padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => Container(
                          height: 0.6,
                          color: palette.border,
                        ),
                        itemBuilder: (ctx, i) {
                          final target = filtered[i];
                          final sent = sentKeys.contains(target.key);
                          final sending = sendingKeys.contains(target.key);
                          final title = target.displayName.isEmpty
                              ? '@${target.username}'
                              : target.displayName;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: [
                                UserAvatar(
                                  username: target.username,
                                  avatarUrl: target.avatarUrl,
                                  radius: 21,
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                          color: palette.text,
                                        ),
                                      ),
                                      Text(
                                        '@${target.username}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: palette.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () => _forwardTo(target),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: sent
                                          ? ZinoPalette.coral
                                              .withValues(alpha: 0.14)
                                          : ZinoPalette.coral,
                                      borderRadius: BorderRadius.circular(999),
                                      border: sent
                                          ? Border.all(color: ZinoPalette.coral)
                                          : null,
                                    ),
                                    child: sending
                                        ? const CupertinoActivityIndicator(
                                            radius: 7,
                                            color: CupertinoColors.white,
                                          )
                                        : Text(
                                            sent ? 'Sent' : 'Send',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: sent
                                                  ? ZinoPalette.coral
                                                  : CupertinoColors.white,
                                            ),
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
