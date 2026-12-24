import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/social_api.dart';
import 'time_format.dart';
import 'zino_colors.dart';

const _defaultReactions = ['❤️', '😂', '😮', '😢', '👏', '🔥'];

/// Instagram/Zino-style swipe-to-reply wrapper with haptic pop at threshold.
class SwipeToReply extends StatefulWidget {
  const SwipeToReply({
    super.key,
    required this.isMine,
    required this.onReply,
    required this.child,
    this.enabled = true,
  });

  final bool isMine;
  final VoidCallback onReply;
  final Widget child;
  final bool enabled;

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply>
    with SingleTickerProviderStateMixin {
  static const double _trigger = 56.0;
  static const double _maxDrag = 78.0;

  double _offset = 0;
  bool _triggered = false;

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    // Outgoing messages swipe left, incoming messages swipe right.
    final delta = details.delta.dx;
    final next = widget.isMine
        ? (_offset + delta).clamp(-_maxDrag, 0.0)
        : (_offset + delta).clamp(0.0, _maxDrag);
    if (next == _offset) return;
    setState(() => _offset = next);
    if (!_triggered && next.abs() >= _trigger) {
      _triggered = true;
      HapticFeedback.lightImpact();
    }
  }

  void _onDragEnd(DragEndDetails details) {
    if (_triggered) {
      widget.onReply();
    }
    _triggered = false;
    if (_offset != 0) setState(() => _offset = 0);
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final progress = (_offset.abs() / _trigger).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: widget.enabled ? _onDragUpdate : null,
      onHorizontalDragEnd: widget.enabled ? _onDragEnd : null,
      onHorizontalDragCancel: () {
        _triggered = false;
        if (_offset != 0) setState(() => _offset = 0);
      },
      child: Stack(
        alignment:
            widget.isMine ? Alignment.centerRight : Alignment.centerLeft,
        children: [
          if (_offset != 0)
            Padding(
              padding: EdgeInsets.only(
                left: widget.isMine ? 0 : 14,
                right: widget.isMine ? 14 : 0,
              ),
              child: Transform.scale(
                scale: 0.65 + (0.35 * progress),
                child: Opacity(
                  opacity: progress,
                  child: Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: progress >= 1.0
                          ? ZinoPalette.coral
                          : palette.surfaceSubtle,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: progress >= 1.0
                            ? ZinoPalette.coral
                            : palette.border,
                      ),
                    ),
                    child: Icon(
                      LucideIcons.reply,
                      size: 15,
                      color: progress >= 1.0
                          ? CupertinoColors.white
                          : palette.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          AnimatedContainer(
            duration: _offset == 0
                ? const Duration(milliseconds: 220)
                : Duration.zero,
            curve: Curves.easeOutBack,
            transform: Matrix4.translationValues(_offset, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

/// Custom Zino DM Hold Menu ("Wink Popover") matching zino-dm-hold-menu-prototype.html.
Future<void> showZinoDmHoldMenu(
  BuildContext context, {
  required MessageItem message,
  required bool canEdit,
  required ValueChanged<String> onReact,
  required VoidCallback onReply,
  VoidCallback? onCopy,
  VoidCallback? onForward,
  VoidCallback? onEdit,
  VoidCallback? onUnsend,
}) {
  HapticFeedback.mediumImpact();
  final palette = ZinoPalette.of(context);
  final myReaction = message.reactions
      .cast<MessageReactionItem?>()
      .firstWhere((r) => r != null && r.isMine, orElse: () => null)
      ?.emoji;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss message menu',
    barrierColor: const Color(0x00000000),
    transitionDuration: const Duration(milliseconds: 210),
    pageBuilder: (ctx, animation, secondaryAnimation) {
      final isMine = message.isMine;
      final bubbleBg = isMine
          ? ZinoPalette.coral
          : (palette.isDark
              ? const Color(0xFF2C2C2E)
              : const Color(0xFFF2ECEE));
      final bubbleFg = isMine ? CupertinoColors.white : palette.text;
      final previewText = message.body.isNotEmpty
          ? message.body
          : (message.messageType == 'image' ? 'Photo' : 'Shared post');
      final menuBg = palette.isDark ? const Color(0xFF211A30) : palette.surface;
      final menuBorder = palette.isDark
          ? const Color(0x1AFFFFFF)
          : const Color(0x14181224);
      final scrim = palette.isDark
          ? const Color(0x8F08050E)
          : const Color(0x47181224);
      final statusLabel = isMine ? (message.read ? 'Seen' : 'Sent') : '';

      return Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: () => Navigator.of(ctx).pop(),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
              child: Container(color: scrim),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
              child: Align(
                alignment:
                    isMine ? Alignment.centerRight : Alignment.centerLeft,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: isMine
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [
                    // 1. Wink-Bubble Reaction Pill with diamond tail
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          bottom: -5,
                          right: isMine ? 24 : null,
                          left: isMine ? null : 24,
                          child: Transform.rotate(
                            angle: math.pi / 4,
                            child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: menuBg,
                                border: Border(
                                  right: BorderSide(color: menuBorder),
                                  bottom: BorderSide(color: menuBorder),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 6),
                          decoration: BoxDecoration(
                            color: menuBg,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: menuBorder),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x33181224),
                                blurRadius: 34,
                                offset: Offset(0, 14),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final emoji in _defaultReactions)
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    onReact(emoji);
                                  },
                                  child: Container(
                                    width: 38,
                                    height: 38,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: myReaction == emoji
                                          ? ZinoPalette.coral
                                              .withValues(alpha: 0.14)
                                          : const Color(0x00000000),
                                      border: myReaction == emoji
                                          ? Border.all(
                                              color: ZinoPalette.coral,
                                              width: 1.5)
                                          : null,
                                    ),
                                    child: Text(emoji,
                                        style: const TextStyle(fontSize: 21)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 11),
                    // 2. Spotlight Clone of the Held Message
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 290),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: bubbleBg,
                          borderRadius: BorderRadius.only(
                            topLeft: const Radius.circular(19),
                            topRight: const Radius.circular(19),
                            bottomLeft: Radius.circular(isMine ? 19 : 6),
                            bottomRight: Radius.circular(isMine ? 6 : 19),
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x47181224),
                              blurRadius: 30,
                              offset: Offset(0, 14),
                            ),
                          ],
                        ),
                        child: Text(
                          previewText,
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: bubbleFg,
                            fontSize: 14,
                            height: 1.42,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    // 3. Compact Floating Action Card (228px)
                    Container(
                      width: 228,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: menuBg,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: menuBorder),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x38181224),
                            blurRadius: 48,
                            offset: Offset(0, 22),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Meta bar
                          Container(
                            padding: const EdgeInsets.fromLTRB(14, 9, 14, 8),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(color: palette.border),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 8,
                                      height: 8,
                                      decoration: const BoxDecoration(
                                        color: ZinoPalette.coral,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      relativeTime(message.createdAt).isEmpty
                                          ? 'Just now'
                                          : relativeTime(message.createdAt),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: palette.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                                if (statusLabel.isNotEmpty)
                                  Text(
                                    statusLabel,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: message.read
                                          ? ZinoPalette.coral
                                          : palette.textMuted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          // Top 3-up Quick Grid
                          Container(
                            decoration: BoxDecoration(
                              border: (canEdit || isMine)
                                  ? Border(
                                      bottom: BorderSide(color: palette.border))
                                  : null,
                            ),
                            child: Row(
                              children: [
                                _QuickAction(
                                  icon: LucideIcons.reply,
                                  label: 'Reply',
                                  palette: palette,
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    onReply();
                                  },
                                ),
                                if (onCopy != null) ...[
                                  Container(
                                      width: 1,
                                      height: 52,
                                      color: palette.border),
                                  _QuickAction(
                                    icon: LucideIcons.copy,
                                    label: 'Copy',
                                    palette: palette,
                                    onTap: () {
                                      Navigator.of(ctx).pop();
                                      onCopy();
                                    },
                                  ),
                                ],
                                if (onForward != null) ...[
                                  Container(
                                      width: 1,
                                      height: 52,
                                      color: palette.border),
                                  _QuickAction(
                                    icon: LucideIcons.send,
                                    label: 'Forward',
                                    palette: palette,
                                    onTap: () {
                                      Navigator.of(ctx).pop();
                                      onForward();
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                          // Contextual rows
                          if (canEdit && onEdit != null)
                            _MenuRow(
                              icon: LucideIcons.pencil,
                              label: 'Edit message',
                              palette: palette,
                              danger: false,
                              hasTopBorder: false,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                onEdit();
                              },
                            ),
                          if (isMine && onUnsend != null)
                            _MenuRow(
                              icon: LucideIcons.trash,
                              label: 'Unsend',
                              palette: palette,
                              danger: true,
                              hasTopBorder: canEdit && onEdit != null,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                onUnsend();
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    },
    transitionBuilder: (ctx, anim, secondary, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutBack);
      return FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.93, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final ZinoPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: palette.text),
              const SizedBox(height: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: palette.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    required this.palette,
    required this.danger,
    required this.hasTopBorder,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final ZinoPalette palette;
  final bool danger;
  final bool hasTopBorder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = danger ? ZinoPalette.coral : palette.text;
    final badgeBg = danger
        ? ZinoPalette.coral.withValues(alpha: 0.12)
        : palette.surfaceSubtle;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          border: hasTopBorder
              ? Border(top: BorderSide(color: palette.border))
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 14, color: fg),
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
