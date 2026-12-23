import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/social_api.dart';

// Never attaches credentials to storage URLs. Every post image is loaded from
// the API by ID and cached in memory inside SocialApi (LRU, cleared on logout)
// so scrolling back and forth renders instantaneously without refetching.
class PostImage extends StatefulWidget {
  const PostImage({
    super.key,
    required this.api,
    required this.postId,
    this.fit = BoxFit.cover,
  });
  final SocialApi api;
  final String postId;
  final BoxFit fit;

  @override
  State<PostImage> createState() => _PostImageState();
}

class _PostImageState extends State<PostImage> {
  Uint8List? _cached;
  Future<Uint8List>? _future;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(covariant PostImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId || oldWidget.api != widget.api) {
      _bind();
    }
  }

  void _bind() {
    _cached = widget.api.cachedPostImage(widget.postId);
    _future = _cached == null ? widget.api.postImage(widget.postId) : null;
  }

  void _retry() {
    setState(() {
      _cached = null;
      _future = widget.api.postImage(widget.postId);
    });
  }

  Widget _image(Uint8List bytes) => Image.memory(
        bytes,
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) =>
            const Center(child: Icon(LucideIcons.image)),
      );

  @override
  Widget build(BuildContext context) {
    final cached = _cached;
    if (cached != null) return _image(cached);
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          _cached = snapshot.data;
          return _image(snapshot.data!);
        }
        if (snapshot.hasError) {
          return Center(
            child: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
              onPressed: _retry,
              child: const Icon(
                LucideIcons.refresh_cw,
                semanticLabel: 'Retry photo',
              ),
            ),
          );
        }
        return Container(
          color: CupertinoColors.systemGrey6.resolveFrom(context),
          alignment: Alignment.center,
          child: const CupertinoActivityIndicator(),
        );
      },
    );
  }
}
