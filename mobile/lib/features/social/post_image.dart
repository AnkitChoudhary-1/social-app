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
    this.mediaIndex = 0,
    this.fit = BoxFit.cover,
    this.width,
    this.matchNaturalAspectRatio = false,
  });
  final SocialApi api;
  final String postId;
  final int mediaIndex;
  final BoxFit fit;
  final double? width;
  final bool matchNaturalAspectRatio;

  @override
  State<PostImage> createState() => _PostImageState();
}

class _PostImageState extends State<PostImage> {
  Uint8List? _cached;
  Future<Uint8List>? _future;
  double? _decodedRatio;
  Uint8List? _ratioBytes;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(covariant PostImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId ||
        oldWidget.mediaIndex != widget.mediaIndex ||
        oldWidget.api != widget.api) {
      _decodedRatio = null;
      _ratioBytes = null;
      _bind();
    }
  }

  void _bind() {
    _cached = widget.api.cachedPostMedia(widget.postId, widget.mediaIndex);
    _future = _cached == null
        ? widget.api.postMediaBytes(widget.postId, widget.mediaIndex)
        : null;
  }

  void _retry() {
    setState(() {
      _cached = null;
      _decodedRatio = null;
      _ratioBytes = null;
      _future = widget.api.postMediaBytes(widget.postId, widget.mediaIndex);
    });
  }

  void _resolveNaturalRatio(Uint8List bytes) {
    if (!widget.matchNaturalAspectRatio || identical(_ratioBytes, bytes)) return;
    _ratioBytes = bytes;
    final provider = MemoryImage(bytes);
    final stream = provider.resolve(ImageConfiguration.empty);
    late ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        final w = info.image.width;
        final h = info.image.height;
        info.dispose();
        stream.removeListener(listener);
        if (mounted && identical(_ratioBytes, bytes) && w > 0 && h > 0) {
          final next = w / h;
          if (_decodedRatio != next) {
            setState(() => _decodedRatio = next);
          }
        }
      },
      onError: (_, __) => stream.removeListener(listener),
    );
    stream.addListener(listener);
  }

  Widget _image(Uint8List bytes) {
    _resolveNaturalRatio(bytes);
    final img = Image.memory(
      bytes,
      width: widget.width,
      fit: widget.matchNaturalAspectRatio ? BoxFit.contain : widget.fit,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) =>
          const Center(child: Icon(LucideIcons.image)),
    );
    if (!widget.matchNaturalAspectRatio) return img;
    return AspectRatio(
      aspectRatio: _decodedRatio ?? 1.0,
      child: img,
    );
  }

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
