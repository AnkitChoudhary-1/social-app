import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/social_api.dart';
import 'user_avatar.dart';
import 'zino_colors.dart';

final RegExp _activeMentionRegex = RegExp(r'(?:^|\s)@([A-Za-z0-9_]{0,20})$');

/// Compact `@mention` autocomplete strip that attaches to any [TextEditingController].
/// Appears above/below comments, DM composers, and post captions while typing `@...`.
class MentionSuggestions extends StatefulWidget {
  const MentionSuggestions({
    super.key,
    required this.api,
    required this.controller,
  });

  final SocialApi api;
  final TextEditingController controller;

  @override
  State<MentionSuggestions> createState() => _MentionSuggestionsState();
}

class _MentionSuggestionsState extends State<MentionSuggestions> {
  Timer? _debounce;
  List<UserProfile> _results = const [];
  String _lastQuery = '';
  int _mentionStart = -1;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant MentionSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    final text = widget.controller.text;
    final sel = widget.controller.selection;
    final cursor = sel.isValid ? sel.baseOffset.clamp(0, text.length) : text.length;
    final before = text.substring(0, cursor);
    final match = _activeMentionRegex.firstMatch(before);
    if (match == null) {
      _debounce?.cancel();
      if (_results.isNotEmpty || _mentionStart != -1) {
        setState(() {
          _results = const [];
          _lastQuery = '';
          _mentionStart = -1;
        });
      }
      return;
    }
    final query = match.group(1) ?? '';
    final start = before.lastIndexOf('@');
    if (query == _lastQuery && _mentionStart == start) return;
    _lastQuery = query;
    _mentionStart = start;

    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), () => _search(query));
  }

  Future<void> _search(String query) async {
    if (!mounted) return;
    if (query.isEmpty) {
      setState(() {
        _results = const [];
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final page = await widget.api.searchUsers(query);
      if (!mounted || query != _lastQuery) return;
      setState(() {
        _results = page.users.take(6).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _selectUser(UserProfile user) {
    final text = widget.controller.text;
    final sel = widget.controller.selection;
    final cursor = sel.isValid ? sel.baseOffset.clamp(0, text.length) : text.length;
    if (_mentionStart < 0 || _mentionStart > cursor) return;
    final replacement = '@${user.username} ';
    final updated = text.replaceRange(_mentionStart, cursor, replacement);
    final nextOffset = _mentionStart + replacement.length;
    widget.controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
    setState(() {
      _results = const [];
      _lastQuery = '';
      _mentionStart = -1;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_results.isEmpty && !_loading) return const SizedBox.shrink();
    final palette = ZinoPalette.of(context);
    return Container(
      height: 54,
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ZinoPalette.coral.withValues(alpha: 0.35)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14181224),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: _loading && _results.isEmpty
          ? const Center(child: CupertinoActivityIndicator(radius: 9))
          : ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              itemCount: _results.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final user = _results[i];
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _selectUser(user),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: palette.surfaceSubtle,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        UserAvatar(
                          username: user.username,
                          avatarUrl: user.avatarUrl,
                          radius: 13,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '@${user.username}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
