import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../core/social_api.dart';
import 'post_image.dart';

class ImageViewerScreen extends StatefulWidget {
  const ImageViewerScreen({
    super.key,
    required this.api,
    required this.postId,
    this.caption = '',
  });

  final SocialApi api;
  final String postId;
  final String caption;

  static Future<void> show(
    BuildContext context, {
    required SocialApi api,
    required String postId,
    String caption = '',
  }) {
    return Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute(
        fullscreenDialog: true,
        builder: (_) => ImageViewerScreen(
          api: api,
          postId: postId,
          caption: caption,
        ),
      ),
    );
  }

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  final TransformationController _transform = TransformationController();
  TapDownDetails? _doubleTapDetails;
  bool _showChrome = true;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _handleDoubleTap() {
    final current = _transform.value;
    if (current != Matrix4.identity()) {
      _transform.value = Matrix4.identity();
      return;
    }
    final position = _doubleTapDetails?.localPosition;
    if (position == null) return;
    const scale = 2.5;
    _transform.value = Matrix4.identity()
      ..translateByDouble(
          -position.dx * (scale - 1), -position.dy * (scale - 1), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: CupertinoColors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: () => setState(() => _showChrome = !_showChrome),
            onDoubleTapDown: (details) => _doubleTapDetails = details,
            onDoubleTap: _handleDoubleTap,
            child: InteractiveViewer(
              transformationController: _transform,
              minScale: 1,
              maxScale: 4,
              clipBehavior: Clip.none,
              child: Center(
                child: PostImage(
                  api: widget.api,
                  postId: widget.postId,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
          if (_showChrome)
            SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Semantics(
                    button: true,
                    label: 'Close photo',
                    child: CupertinoButton(
                      key: const ValueKey('close-image-viewer'),
                      padding: const EdgeInsets.all(10),
                      color: CupertinoColors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(22),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Icon(
                        LucideIcons.x,
                        size: 20,
                        color: CupertinoColors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
