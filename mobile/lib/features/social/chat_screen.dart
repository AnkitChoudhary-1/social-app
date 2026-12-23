import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'time_format.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.api,
    required this.conversationId,
    required this.onSessionExpired,
    this.initial,
    this.pollInterval = const Duration(seconds: 5),
  });

  final SocialApi api;
  final String conversationId;
  final VoidCallback onSessionExpired;
  final ConversationItem? initial;
  final Duration pollInterval;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final compose = TextEditingController();
  final scroll = ScrollController();
  ConversationItem? conversation;
  List<MessageItem> messages = [];
  String? nextCursor;
  String notice = '';
  bool loading = true;
  bool loadingEarlier = false;
  bool sending = false;
  bool polling = false;
  bool loadFailed = false;
  Timer? pollTimer;

  @override
  void initState() {
    super.initState();
    conversation = widget.initial;
    _loadInitial();
  }

  @override
  void dispose() {
    pollTimer?.cancel();
    compose.dispose();
    scroll.dispose();
    super.dispose();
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
      setState(() {
        conversation = loadedConversation;
        messages = page.messages.reversed.toList();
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

  Future<void> _markReadIfNeeded() async {
    if (!messages.any((message) => !message.isMine && !message.read)) return;
    try {
      await widget.api.markConversationRead(widget.conversationId);
      if (!mounted) return;
      setState(() {
        messages = [
          for (final message in messages)
            if (!message.isMine && !message.read)
              message.copyWith(read: true)
            else
              message,
        ];
      });
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } catch (_) {
      // Read receipts are best-effort; the next refresh retries.
    }
  }

  Future<void> _loadEarlier() async {
    final cursor = nextCursor;
    if (cursor == null || loadingEarlier) return;
    setState(() {
      loadingEarlier = true;
      notice = '';
    });
    try {
      final page =
          await widget.api.messages(widget.conversationId, cursor: cursor);
      if (!mounted) return;
      final existing = messages.map((message) => message.id).toSet();
      final older = page.messages.reversed
          .where((message) => !existing.contains(message.id))
          .toList();
      setState(() {
        messages = [...older, ...messages];
        nextCursor = page.nextCursor;
      });
      await _markReadIfNeeded();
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

  Future<void> _poll() async {
    if (!mounted || polling || loading || loadingEarlier || sending) return;
    polling = true;
    try {
      final page = await widget.api.messages(widget.conversationId);
      if (!mounted) return;
      final latestById = {
        for (final message in page.messages) message.id: message,
      };
      final existingIds = messages.map((message) => message.id).toSet();
      var changed = false;
      final merged = <MessageItem>[];
      for (final message in messages) {
        final latest = latestById[message.id];
        if (latest != null && latest.read != message.read) {
          merged.add(message.copyWith(read: latest.read));
          changed = true;
        } else {
          merged.add(message);
        }
      }
      var addedIncoming = false;
      for (final message in page.messages.reversed) {
        if (!existingIds.contains(message.id)) {
          merged.add(message);
          changed = true;
          if (!message.isMine && !message.read) addedIncoming = true;
        }
      }
      if (changed) {
        merged.sort(_compareMessages);
        final wasEmpty = messages.isEmpty;
        setState(() {
          messages = merged;
          if (wasEmpty && nextCursor == null) nextCursor = page.nextCursor;
        });
        if (addedIncoming) {
          _scrollToBottom();
          await _markReadIfNeeded();
        }
      }
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException {
      // Polling is best-effort.
    } on SocialException catch (e) {
      if (!mounted) return;
      pollTimer?.cancel();
      pollTimer = null;
      setState(() => notice = e.message);
    } catch (_) {
      // Transient network failures are retried by the next poll.
    } finally {
      polling = false;
    }
  }

  Future<void> _send() async {
    final body = compose.text.trim();
    if (body.isEmpty || sending || conversation == null) return;
    if (body.runes.length > 2000) {
      setState(() => notice = 'Message must be 1–2,000 characters.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      sending = true;
      notice = '';
    });
    try {
      final created =
          await widget.api.sendMessage(widget.conversationId, body);
      if (!mounted) return;
      setState(() {
        if (!messages.any((message) => message.id == created.id)) {
          messages = [...messages, created];
        }
        compose.clear();
      });
      _scrollToBottom();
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

  Widget _bubble(BuildContext context, MessageItem message) {
    final mine = message.isMine;
    final accent = CupertinoTheme.of(context).primaryColor;
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    final label = CupertinoColors.label.resolveFrom(context);
    final status = mine
        ? (message.read ? 'Read' : 'Sent')
        : relativeTime(message.createdAt);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            key: ValueKey('message-${message.id}'),
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.76,
            ),
            margin: EdgeInsets.fromLTRB(
                mine ? 48 : 12, 4, mine ? 12 : 48, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: mine
                  ? accent
                  : CupertinoColors.systemGrey5.resolveFrom(context),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              message.body,
              style: TextStyle(
                fontSize: 15,
                color: mine ? CupertinoColors.white : label,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 2),
            child: Text(
              status,
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, ConversationItem? current) {
    if (loading && messages.isEmpty) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (loadFailed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                notice.isEmpty
                    ? 'Could not load this conversation.'
                    : notice,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              CupertinoButton(
                onPressed: loading ? null : _loadInitial,
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      children: [
        if (nextCursor != null)
          Center(
            child: CupertinoButton(
              key: const ValueKey('load-earlier-messages'),
              onPressed: loadingEarlier ? null : _loadEarlier,
              child: loadingEarlier
                  ? const CupertinoActivityIndicator()
                  : const Text('Load earlier messages'),
            ),
          ),
        if (messages.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Center(
              child: Text(
                current == null
                    ? 'No messages yet.'
                    : 'Say hello to @${current.peerUsername}.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            ),
          ),
        for (final message in messages) _bubble(context, message),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = conversation;
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    final title = current == null
        ? 'Chat'
        : current.peerDisplayName.isEmpty
            ? '@${current.peerUsername}'
            : current.peerDisplayName;
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (current != null && current.peerDisplayName.isNotEmpty)
              Text(
                '@${current.peerUsername}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: muted),
              ),
          ],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child: Column(
            children: [
              if (notice.isNotEmpty && !loadFailed)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Semantics(liveRegion: true, child: Text(notice)),
                ),
              Expanded(child: _buildBody(context, current)),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                        color: CupertinoColors.separator.resolveFrom(context)),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: CupertinoTextField(
                        key: const ValueKey('message-input'),
                        controller: compose,
                        enabled: !sending && current != null && !loadFailed,
                        minLines: 1,
                        maxLines: 4,
                        maxLength: 2000,
                        placeholder: 'Message…',
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                    const SizedBox(width: 4),
                    CupertinoButton(
                      key: const ValueKey('send-message'),
                      padding: const EdgeInsets.all(10),
                      onPressed: sending || current == null || loadFailed
                          ? null
                          : _send,
                      child: sending
                          ? const CupertinoActivityIndicator()
                          : const Icon(LucideIcons.send),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
