import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'dm_hold_menu.dart';
import 'forward_sheet.dart';
import 'mention_suggestions.dart';
import 'post_detail_screen.dart';
import 'post_image.dart';
import 'rich_text.dart';
import 'time_format.dart';
import 'user_avatar.dart';
import 'video_viewer_screen.dart';
import 'zino_colors.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.api,
    required this.conversationId,
    required this.onSessionExpired,
    this.initial,
    this.presenceUpdates,
    this.realtimeEvents,
    this.pollInterval = const Duration(seconds: 5),
  });

  final SocialApi api;
  final String conversationId;
  final VoidCallback onSessionExpired;
  final ConversationItem? initial;
  final ValueListenable<Map<String, PresenceUpdate>>? presenceUpdates;
  final ValueListenable<RealtimeEvent?>? realtimeEvents;
  final Duration pollInterval;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final compose = TextEditingController();
  final scroll = ScrollController();
  final Map<String, Uint8List> _mediaCache = {};
  final Set<String> _mediaLoading = {};
  final Map<String, GlobalKey> _messageKeys = {};
  ConversationItem? conversation;
  List<MessageItem> messages = [];
  MessageItem? replyingTo;
  MessageItem? editingMessage;
  String? nextCursor;
  String? firstUnreadId;
  String? highlightedMessageId;
  String notice = '';
  bool loading = true;
  bool loadingEarlier = false;
  bool sending = false;
  bool polling = false;
  bool loadFailed = false;
  bool peerTyping = false;
  Timer? pollTimer;
  Timer? typingCooldown;
  Timer? peerTypingTimer;
  Timer? highlightTimer;

  @override
  void initState() {
    super.initState();
    conversation = widget.initial;
    widget.presenceUpdates?.addListener(_onPresenceUpdated);
    widget.realtimeEvents?.addListener(_onRealtimeEvent);
    _loadInitial();
  }

  @override
  void dispose() {
    widget.presenceUpdates?.removeListener(_onPresenceUpdated);
    widget.realtimeEvents?.removeListener(_onRealtimeEvent);
    pollTimer?.cancel();
    typingCooldown?.cancel();
    peerTypingTimer?.cancel();
    highlightTimer?.cancel();
    compose.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _onRealtimeEvent() {
    final evt = widget.realtimeEvents?.value;
    if (evt == null || !mounted) return;
    if (evt.conversationId != widget.conversationId) return;
    if (evt.type == 'typing') {
      final peerId = conversation?.peerUserId ?? '';
      if (peerId.isNotEmpty && evt.senderId != peerId) return;
      peerTypingTimer?.cancel();
      if (!peerTyping) setState(() => peerTyping = true);
      peerTypingTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && peerTyping) setState(() => peerTyping = false);
      });
      return;
    }
    if (evt.type == 'message.new' && peerTyping) {
      peerTypingTimer?.cancel();
      setState(() => peerTyping = false);
    }
    if (evt.type == 'message.new' ||
        evt.type == 'message.updated' ||
        evt.type == 'message.reaction' ||
        evt.type == 'message.read') {
      _poll();
    }
  }

  void _jumpToMessage(String targetId) {
    final key = _messageKeys[targetId];
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 280),
        alignment: 0.4,
        curve: Curves.easeOutCubic,
      );
      highlightTimer?.cancel();
      setState(() => highlightedMessageId = targetId);
      highlightTimer = Timer(const Duration(milliseconds: 1200), () {
        if (mounted) setState(() => highlightedMessageId = null);
      });
    }
  }

  void _onPresenceUpdated() {
    final current = conversation;
    if (current == null || !mounted) return;
    final u = widget.presenceUpdates?.value[current.peerUserId];
    if (u == null) return;
    if (u.isActive == current.isActive &&
        u.lastActiveAt == current.lastActiveAt) {
      return;
    }
    setState(() {
      conversation = current.copyWith(
        isActive: u.isActive,
        lastActiveAt: u.lastActiveAt,
      );
    });
  }

  String _presenceText(ConversationItem peer) {
    if (peer.isActive) return 'Active now';
    final seen = peer.lastActiveAt;
    if (seen != null) {
      final diff = DateTime.now().toUtc().difference(seen.toUtc());
      if (diff.inMinutes < 1) return 'Active just now';
      if (diff.inDays >= 7) return 'Active ${relativeTime(seen)}';
      return 'Active ${relativeTime(seen)} ago';
    }
    return '@${peer.peerUsername}';
  }

  void _startPolling() {
    if (pollTimer != null || widget.pollInterval <= Duration.zero) return;
    pollTimer = Timer.periodic(widget.pollInterval, (_) => _poll());
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      scroll.jumpTo(scroll.position.maxScrollExtent);
    });
  }

  int _compareMessages(MessageItem a, MessageItem b) {
    final aTime = a.createdAt;
    final bTime = b.createdAt;
    if (aTime != null && bTime != null) {
      final byTime = aTime.compareTo(bTime);
      if (byTime != 0) return byTime;
    } else if (aTime != null) {
      return 1;
    } else if (bTime != null) {
      return -1;
    }
    return a.id.compareTo(b.id);
  }

  void _replaceMessage(MessageItem updated) {
    final idx = messages.indexWhere((m) => m.id == updated.id);
    if (idx >= 0) {
      setState(() => messages[idx] = updated);
    }
  }

  void _onComposerChanged(String text) {
    if (text.trim().isEmpty || typingCooldown != null) return;
    typingCooldown = Timer(const Duration(seconds: 3), () {
      typingCooldown = null;
    });
    widget.api.sendTyping(widget.conversationId);
  }

  Future<void> _loadInitial() async {
    if (mounted) {
      setState(() {
        loading = true;
        loadFailed = false;
        notice = '';
      });
    }
    try {
      final results = await Future.wait([
        widget.api.conversation(widget.conversationId),
        widget.api.messages(widget.conversationId),
      ]);
      if (!mounted) return;
      final loadedConversation = results[0] as ConversationItem;
      final page = results[1] as MessagePage;
      final loaded = page.messages.reversed.toList();
      String? firstUnread;
      for (final m in loaded) {
        if (!m.isMine && !m.read) {
          firstUnread = m.id;
          break;
        }
      }
      setState(() {
        conversation = loadedConversation;
        messages = loaded;
        firstUnreadId = firstUnread;
        nextCursor = page.nextCursor;
        loading = false;
        loadFailed = false;
      });
      _startPolling();
      _scrollToBottom();
      await _markReadIfNeeded();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) {
        setState(() {
          notice = e.message;
          loading = false;
          loadFailed = true;
        });
      }
    } on SocialException catch (e) {
      if (mounted) {
        setState(() {
          notice = e.message;
          loading = false;
          loadFailed = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          notice = 'Could not load this conversation. Please try again.';
          loading = false;
          loadFailed = true;
        });
      }
    }
  }

  Future<void> _poll() async {
    if (!mounted || loading || sending || polling) return;
    polling = true;
    try {
      final page = await widget.api.messages(widget.conversationId);
      if (!mounted || page.messages.isEmpty) return;
      final merged = <String, MessageItem>{
        for (final message in messages) message.id: message,
      };
      var added = false;
      var updated = false;
      for (final incoming in page.messages) {
        final existing = merged[incoming.id];
        if (existing == null) {
          added = true;
        } else if (existing.read != incoming.read ||
            existing.body != incoming.body ||
            existing.unsent != incoming.unsent ||
            existing.editedAt != incoming.editedAt ||
            existing.reactions.length != incoming.reactions.length) {
          updated = true;
        }
        merged[incoming.id] = incoming;
      }
      if (added || updated) {
        final sorted = merged.values.toList()..sort(_compareMessages);
        setState(() => messages = sorted);
        if (added) {
          _scrollToBottom();
          await _markReadIfNeeded();
        }
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      // Transient polling errors are retried on the next interval.
    } finally {
      polling = false;
    }
  }

  Future<void> _loadEarlier() async {
    final cursor = nextCursor;
    if (cursor == null || loadingEarlier) return;
    setState(() => loadingEarlier = true);
    try {
      final page = await widget.api.messages(
        widget.conversationId,
        cursor: cursor,
      );
      if (!mounted) return;
      final merged = <String, MessageItem>{
        for (final message in messages) message.id: message,
        for (final message in page.messages) message.id: message,
      };
      final sorted = merged.values.toList()..sort(_compareMessages);
      setState(() {
        messages = sorted;
        nextCursor = page.nextCursor;
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not load earlier messages.');
    } finally {
      if (mounted) setState(() => loadingEarlier = false);
    }
  }

  Future<void> _markReadIfNeeded() async {
    final hasUnread =
        messages.any((message) => !message.isMine && !message.read && !message.unsent);
    if (!hasUnread) return;
    try {
      await widget.api.markConversationRead(widget.conversationId);
      if (!mounted) return;
      setState(() {
        messages = messages
            .map((message) => message.isMine || message.read
                ? message
                : message.copyWith(read: true))
            .toList();
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      // Read state is reconciled on the next load or poll.
    }
  }

  Future<void> _send() async {
    final body = compose.text.trim();
    if (body.isEmpty || sending) return;
    if (body.runes.length > 2000) {
      setState(() => notice = 'Message must be 1–2,000 characters.');
      return;
    }
    setState(() {
      sending = true;
      notice = '';
    });
    try {
      final editing = editingMessage;
      if (editing != null) {
        final updated = await widget.api.editMessage(editing.id, body);
        if (!mounted) return;
        _replaceMessage(updated);
        setState(() {
          editingMessage = null;
          compose.clear();
        });
      } else {
        final created = await widget.api.sendMessage(
          widget.conversationId,
          body,
          replyToId: replyingTo?.id,
        );
        if (!mounted) return;
        final merged = <String, MessageItem>{
          for (final message in messages) message.id: message,
          created.id: created,
        };
        final sorted = merged.values.toList()..sort(_compareMessages);
        setState(() {
          messages = sorted;
          replyingTo = null;
          compose.clear();
        });
        _scrollToBottom();
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not send the message.');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  void _openMediaPicker() {
    if (sending) return;
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _pickAndSendPhoto();
            },
            child: const Text('Send Photo'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _pickAndSendVideo();
            },
            child: const Text('Send Video (max 25 MB)'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  Future<void> _pickAndSendVideo() async {
    if (sending) return;
    try {
      final file = await ImagePicker().pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 2),
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > (25 << 20)) {
        setState(() => notice = 'Video must be 25 MB or smaller.');
        return;
      }
      setState(() {
        sending = true;
        notice = '';
      });
      final created = await widget.api.sendMediaMessage(
        widget.conversationId,
        imageBytes: bytes,
        filename: file.name.isEmpty ? 'video.mp4' : file.name,
        caption: compose.text.trim(),
        replyToId: replyingTo?.id,
      );
      if (!mounted) return;
      _mediaCache[created.id] = bytes;
      setState(() {
        messages = [...messages, created]..sort(_compareMessages);
        replyingTo = null;
        compose.clear();
      });
      _scrollToBottom();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not send video.');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _pickAndSendPhoto() async {
    if (sending) return;
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      setState(() {
        sending = true;
        notice = '';
      });
      final created = await widget.api.sendMediaMessage(
        widget.conversationId,
        imageBytes: bytes,
        filename: file.name.isEmpty ? 'photo.jpg' : file.name,
        caption: compose.text.trim(),
        replyToId: replyingTo?.id,
      );
      if (!mounted) return;
      _mediaCache[created.id] = bytes;
      setState(() {
        messages = [...messages, created]..sort(_compareMessages);
        replyingTo = null;
        compose.clear();
      });
      _scrollToBottom();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not send photo.');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _toggleReaction(MessageItem message, String emoji) async {
    if (message.unsent) return;
    final alreadyMine =
        message.reactions.any((r) => r.isMine && r.emoji == emoji);
    try {
      final updated = alreadyMine
          ? await widget.api.removeMessageReaction(message.id)
          : await widget.api.setMessageReaction(message.id, emoji);
      if (mounted) _replaceMessage(updated);
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not update reaction.');
    }
  }

  Future<void> _unsend(MessageItem message) async {
    try {
      final updated = await widget.api.unsendMessage(message.id);
      if (mounted) {
        _mediaCache.remove(message.id);
        _replaceMessage(updated);
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      if (mounted) setState(() => notice = 'Could not unsend message.');
    }
  }

  void _ensureMediaLoaded(String messageId) {
    if (_mediaCache.containsKey(messageId) || _mediaLoading.contains(messageId)) {
      return;
    }
    _mediaLoading.add(messageId);
    widget.api.messageMedia(messageId).then((bytes) {
      if (mounted) setState(() => _mediaCache[messageId] = bytes);
    }).catchError((_) {
      // Allow retry later on rebuild.
    }).whenComplete(() => _mediaLoading.remove(messageId));
  }

  bool _canEdit(MessageItem m) {
    if (!m.isMine || m.unsent || m.messageType != 'text') return false;
    final created = m.createdAt;
    if (created == null) return false;
    return DateTime.now().difference(created) < const Duration(minutes: 15);
  }

  void _showMessageActions(MessageItem message) {
    if (message.unsent) return;
    showZinoDmHoldMenu(
      context,
      message: message,
      canEdit: _canEdit(message),
      onReact: (emoji) => _toggleReaction(message, emoji),
      onReply: () {
        setState(() {
          editingMessage = null;
          replyingTo = message;
        });
      },
      onCopy: message.body.isNotEmpty
          ? () => Clipboard.setData(ClipboardData(text: message.body))
          : null,
      onForward: () => ForwardSheet.show(
        context,
        api: widget.api,
        message: message,
        onSessionExpired: widget.onSessionExpired,
      ),
      onEdit: _canEdit(message)
          ? () {
              setState(() {
                replyingTo = null;
                editingMessage = message;
                compose.text = message.body;
                compose.selection = TextSelection.fromPosition(
                  TextPosition(offset: compose.text.length),
                );
              });
            }
          : null,
      onUnsend: message.isMine ? () => _unsend(message) : null,
    );
  }

  void _openMediaViewer(Uint8List bytes, String caption) {
    Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (ctx) => CupertinoPageScaffold(
          backgroundColor: CupertinoColors.black,
          child: Stack(
            children: [
              Center(
                child: InteractiveViewer(
                  maxScale: 4,
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.topRight,
                  child: CupertinoButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Icon(LucideIcons.x,
                        color: CupertinoColors.white, size: 24),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _title() {
    final current = conversation;
    if (current == null) return 'Chat';
    if (current.peerDisplayName.isNotEmpty) return current.peerDisplayName;
    if (current.peerUsername.isNotEmpty) return '@${current.peerUsername}';
    return 'Chat';
  }

  Widget _bubbleContent(
    ZinoPalette palette,
    MessageItem message,
    bool showAvatar,
    bool groupedWithPrev,
    bool groupedWithNext,
  ) {
    final isMine = message.isMine;
    final bg = message.unsent
        ? const Color(0x00000000)
        : (isMine
            ? ZinoPalette.coral
            : (palette.isDark
                ? const Color(0xFF2C2C2E)
                : const Color(0xFFF2ECEE)));
    final fg = message.unsent
        ? palette.textMuted
        : (isMine ? CupertinoColors.white : palette.text);

    final radius = BorderRadius.only(
      topLeft: Radius.circular(!isMine && groupedWithPrev ? 6 : 18),
      bottomLeft: Radius.circular(!isMine && groupedWithNext ? 6 : (isMine ? 18 : 6)),
      topRight: Radius.circular(isMine && groupedWithPrev ? 6 : 18),
      bottomRight: Radius.circular(isMine && groupedWithNext ? 6 : (!isMine ? 18 : 6)),
    );

    Widget bubble;
    if (message.unsent) {
      bubble = Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: palette.border),
        ),
        child: Text(
          'Message unsent',
          style: TextStyle(
            color: palette.textMuted,
            fontSize: 13,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    } else if (message.messageType == 'video' && message.mediaUrl.isNotEmpty) {
      _ensureMediaLoaded(message.id);
      final bytes = _mediaCache[message.id];
      bubble = GestureDetector(
        onTap: bytes == null
            ? null
            : () => VideoViewerScreen.show(
                  context,
                  bytes: bytes,
                  messageId: message.id,
                  caption: message.body,
                ),
        child: Container(
          width: 224,
          decoration: BoxDecoration(
            color: const Color(0xFF181224),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 140,
                alignment: Alignment.center,
                color: const Color(0xFF110C1B),
                child: bytes == null
                    ? const CupertinoActivityIndicator(
                        color: CupertinoColors.white)
                    : Container(
                        width: 50,
                        height: 50,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: ZinoPalette.coral.withValues(alpha: 0.92),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          LucideIcons.play,
                          color: CupertinoColors.white,
                          size: 22,
                        ),
                      ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                child: Row(
                  children: [
                    const Icon(LucideIcons.video,
                        size: 13, color: CupertinoColors.white),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        message.body.isNotEmpty ? message.body : 'Video',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    } else if (message.messageType == 'image' && message.mediaUrl.isNotEmpty) {
      _ensureMediaLoaded(message.id);
      final bytes = _mediaCache[message.id];
      bubble = GestureDetector(
        onTap: bytes == null ? null : () => _openMediaViewer(bytes, message.body),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 230),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 170,
                child: bytes != null
                    ? Image.memory(bytes, fit: BoxFit.cover)
                    : Container(
                        color: palette.surfaceSubtle,
                        alignment: Alignment.center,
                        child: const CupertinoActivityIndicator(),
                      ),
              ),
              if (message.body.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  child: Text(
                    message.body,
                    style: TextStyle(color: palette.text, fontSize: 13),
                  ),
                ),
            ],
          ),
        ),
      );
    } else if (message.sharedPost != null) {
      final sp = message.sharedPost!;
      bubble = GestureDetector(
        onTap: () => Navigator.of(context).push(
          CupertinoPageRoute(
            builder: (_) => PostDetailScreen(
              api: widget.api,
              postId: sp.id,
              onSessionExpired: widget.onSessionExpired,
            ),
          ),
        ),
        child: Container(
          width: 228,
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Text(
                  '@${sp.authorUsername}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: palette.text,
                  ),
                ),
              ),
              SizedBox(
                height: 150,
                child: PostImage(api: widget.api, postId: sp.id, fit: BoxFit.cover),
              ),
              if (sp.caption.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Text(
                    sp.caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: palette.textMuted),
                  ),
                ),
            ],
          ),
        ),
      );
    } else {
      bubble = Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(color: bg, borderRadius: radius),
        child: Text.rich(
          TextSpan(
            children: [
              ...buildSocialTextSpans(
                context,
                message.body,
                baseStyle: TextStyle(color: fg, fontSize: 14, height: 1.4),
                api: widget.api,
                onSessionExpired: widget.onSessionExpired,
              ).map((span) {
                if (isMine &&
                    span is TextSpan &&
                    span.style?.color == ZinoPalette.coral) {
                  return TextSpan(
                    text: span.text,
                    recognizer: span.recognizer,
                    style: span.style?.copyWith(
                      color: CupertinoColors.white,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.underline,
                    ),
                  );
                }
                return span;
              }),
              if (message.editedAt != null)
                TextSpan(
                  text: '  edited',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: fg.withValues(alpha: 0.72),
                  ),
                ),
            ],
          ),
          style: TextStyle(color: fg, fontSize: 14, height: 1.4),
        ),
      );
    }

    return Row(
      mainAxisAlignment:
          isMine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!isMine) ...[
          SizedBox(
            width: 28,
            child: showAvatar && conversation != null
                ? UserAvatar(
                    username: conversation!.peerUsername,
                    avatarUrl: conversation!.peerAvatarUrl,
                    radius: 13,
                  )
                : null,
          ),
          const SizedBox(width: 7),
        ],
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Column(
              crossAxisAlignment:
                  isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                if (message.replyTo != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _jumpToMessage(message.replyTo!.id),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 4),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: palette.surfaceSubtle,
                        borderRadius: BorderRadius.circular(8),
                        border: const Border(
                          left: BorderSide(color: ZinoPalette.coral, width: 2.5),
                        ),
                      ),
                      child: Text(
                        message.replyTo!.unsent
                            ? 'Original message unsent'
                            : message.replyTo!.messageType == 'image'
                                ? 'Photo'
                                : message.replyTo!.body,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(fontSize: 11.5, color: palette.textMuted),
                      ),
                    ),
                  ),
                GestureDetector(
                  key: ValueKey('message-${message.id}'),
                  onDoubleTap: () => _toggleReaction(message, '❤️'),
                  onLongPress: () => _showMessageActions(message),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      bubble,
                      if (message.reactions.isNotEmpty)
                        Positioned(
                          bottom: -11,
                          right: isMine ? 8 : null,
                          left: isMine ? null : 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: palette.surface,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: palette.border),
                            ),
                            child: Text(
                              message.reactions
                                  .map((r) =>
                                      r.count > 1 ? '${r.emoji}${r.count}' : r.emoji)
                                  .join(' '),
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _messageBubble(ZinoPalette palette, int index) {
    final message = messages[index];
    final prev = index > 0 ? messages[index - 1] : null;
    final next = index < messages.length - 1 ? messages[index + 1] : null;
    final groupedWithPrev = prev != null && prev.isMine == message.isMine;
    final groupedWithNext = next != null && next.isMine == message.isMine;
    final isLastOutgoing = message.isMine &&
        index == messages.lastIndexWhere((item) => item.isMine);
    final hasReact = message.reactions.isNotEmpty;
    final key = _messageKeys.putIfAbsent(message.id, GlobalKey.new);
    final isHighlighted = highlightedMessageId == message.id;
    final showUnreadDivider =
        firstUnreadId != null && firstUnreadId == message.id;

    return Column(
      key: key,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showUnreadDivider)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(child: Container(height: 0.8, color: ZinoPalette.coral.withValues(alpha: 0.35))),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    'New messages',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: ZinoPalette.coral,
                    ),
                  ),
                ),
                Expanded(child: Container(height: 0.8, color: ZinoPalette.coral.withValues(alpha: 0.35))),
              ],
            ),
          ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          color: isHighlighted
              ? ZinoPalette.coral.withValues(alpha: 0.14)
              : const Color(0x00000000),
          padding: EdgeInsets.fromLTRB(
            12,
            groupedWithPrev ? 2 : 6,
            12,
            hasReact ? 16 : (groupedWithNext ? 2 : 6),
          ),
          child: Column(
            crossAxisAlignment: message.isMine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              SwipeToReply(
                isMine: message.isMine,
                enabled: !message.unsent,
                onReply: () {
                  setState(() {
                    editingMessage = null;
                    replyingTo = message;
                  });
                },
                child: _bubbleContent(
                  palette,
                  message,
                  !message.isMine && !groupedWithNext,
                  groupedWithPrev,
                  groupedWithNext,
                ),
              ),
              if (isLastOutgoing || !groupedWithNext)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    message.isMine ? 0 : 35,
                    hasReact ? 14 : 3,
                    4,
                    0,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        relativeTime(message.createdAt),
                        style:
                            TextStyle(fontSize: 10.5, color: palette.textMuted),
                      ),
                      if (isLastOutgoing) ...[
                        Text(
                          ' · ',
                          style: TextStyle(
                              fontSize: 10.5, color: palette.textMuted),
                        ),
                        Text(
                          message.read ? 'Read' : 'Sent',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: message.read
                                ? ZinoPalette.coral
                                : palette.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _body(ZinoPalette palette) {
    if (loading && messages.isEmpty) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (loadFailed && messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(notice,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: palette.textMuted)),
              const SizedBox(height: 12),
              CupertinoButton(
                onPressed: _loadInitial,
                child: const Text(
                  'Try again',
                  style: TextStyle(color: ZinoPalette.coral),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (messages.isEmpty) {
      final peerName = conversation?.peerUsername ?? '';
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            peerName.isEmpty
                ? 'Say hello to start this conversation.'
                : 'Say hello to @$peerName.',
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.textMuted),
          ),
        ),
      );
    }
    final showEarlier = nextCursor != null;
    return ListView.builder(
      controller: scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.symmetric(vertical: 10),
      itemCount: messages.length + (showEarlier ? 1 : 0) + (peerTyping ? 1 : 0),
      itemBuilder: (context, index) {
        if (showEarlier && index == 0) {
          return Center(
            child: CupertinoButton(
              key: const ValueKey('load-earlier-messages'),
              onPressed: loadingEarlier ? null : _loadEarlier,
              child: loadingEarlier
                  ? const CupertinoActivityIndicator()
                  : const Text(
                      'Load earlier messages',
                      style: TextStyle(color: ZinoPalette.coral),
                    ),
            ),
          );
        }
        final msgIndex = showEarlier ? index - 1 : index;
        if (peerTyping && msgIndex == messages.length) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(47, 4, 12, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: palette.surfaceSubtle,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  'typing…',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: palette.textMuted,
                  ),
                ),
              ),
            ),
          );
        }
        return _messageBubble(palette, msgIndex);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    final topPad = MediaQuery.of(context).padding.top;
    final peer = conversation;
    final bannerMsg = editingMessage ?? replyingTo;

    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.fromLTRB(14, topPad + 10, 14, 10),
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border(bottom: BorderSide(color: palette.border)),
            ),
            child: Row(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).maybePop(),
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.surfaceSubtle,
                      shape: BoxShape.circle,
                      border: Border.all(color: palette.border),
                    ),
                    child: Icon(LucideIcons.chevron_left,
                        size: 18, color: palette.text),
                  ),
                ),
                const SizedBox(width: 10),
                if (peer != null) ...[
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      UserAvatar(
                        username: peer.peerUsername,
                        avatarUrl: peer.peerAvatarUrl,
                        radius: 19,
                      ),
                      if (peer.isActive)
                        Positioned(
                          right: -1,
                          bottom: -1,
                          child: Container(
                            width: 11,
                            height: 11,
                            decoration: BoxDecoration(
                              color: const Color(0xFF34C759),
                              shape: BoxShape.circle,
                              border: Border.all(
                                  color: palette.surface, width: 2),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _title(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: palette.text,
                        ),
                      ),
                      if (peer != null &&
                          (peerTyping ||
                              peer.isActive ||
                              peer.lastActiveAt != null ||
                              peer.peerUsername.isNotEmpty))
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!peerTyping && peer.isActive) ...[
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF34C759),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                            ],
                            Flexible(
                              child: Text(
                                peerTyping ? 'typing…' : _presenceText(peer),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: (peerTyping || peer.isActive)
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                  color: peerTyping
                                      ? ZinoPalette.coral
                                      : (peer.isActive
                                          ? const Color(0xFF34C759)
                                          : palette.textMuted),
                                ),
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
          if (notice.isNotEmpty && !(loadFailed && messages.isEmpty))
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: ZinoPalette.coral.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    notice,
                    style:
                        const TextStyle(color: ZinoPalette.coral, fontSize: 13),
                  ),
                ),
              ),
            ),
          Expanded(child: _body(palette)),
          Container(
            padding: EdgeInsets.fromLTRB(
              12,
              8,
              12,
              10 +
                  MediaQuery.of(context).padding.bottom +
                  MediaQuery.of(context).viewInsets.bottom,
            ),
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border(top: BorderSide(color: palette.border)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (bannerMsg != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: palette.surfaceSubtle,
                      borderRadius: BorderRadius.circular(10),
                      border: const Border(
                        left: BorderSide(color: ZinoPalette.coral, width: 3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                editingMessage != null
                                    ? 'Editing message'
                                    : (bannerMsg.isMine
                                        ? 'Replying to yourself'
                                        : 'Replying to ${_title()}'),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: ZinoPalette.coral,
                                ),
                              ),
                              Text(
                                bannerMsg.messageType == 'image'
                                    ? 'Photo'
                                    : bannerMsg.body,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        GestureDetector(
                          onTap: () => setState(() {
                            replyingTo = null;
                            if (editingMessage != null) {
                              editingMessage = null;
                              compose.clear();
                            }
                          }),
                          child: Icon(LucideIcons.x,
                              size: 16, color: palette.textMuted),
                        ),
                      ],
                    ),
                  ),
                MentionSuggestions(api: widget.api, controller: compose),
                Row(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: sending ? null : _openMediaPicker,
                      child: Container(
                        width: 36,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: palette.surfaceSubtle,
                          shape: BoxShape.circle,
                          border: Border.all(color: palette.border),
                        ),
                        child: Icon(LucideIcons.camera,
                            size: 17, color: palette.text),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: CupertinoTextField(
                        key: const ValueKey('message-input'),
                        controller: compose,
                        enabled: !sending,
                        placeholder: 'Message…',
                        placeholderStyle: TextStyle(
                          color: palette.textMuted,
                          fontSize: 14,
                        ),
                        style: TextStyle(color: palette.text, fontSize: 14),
                        minLines: 1,
                        maxLines: 4,
                        maxLength: 2000,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        textInputAction: TextInputAction.send,
                        onChanged: _onComposerChanged,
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
                      key: const ValueKey('send-message'),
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
    );
  }
}
