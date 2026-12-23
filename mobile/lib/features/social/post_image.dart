import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart';
import '../../core/social_api.dart';

// Never attaches credentials to storage URLs. Every post image is loaded from
// the API by ID, with the normal single-flight token renewal flow.
class PostImage extends StatefulWidget {
  const PostImage({super.key, required this.api, required this.postId, this.fit = BoxFit.cover});
  final SocialApi api;
  final String postId;
  final BoxFit fit;
  @override
  State<PostImage> createState() => _PostImageState();
}

class _PostImageState extends State<PostImage> {
  late Future<List<int>> bytes;
  @override
  void initState() { super.initState(); bytes = widget.api.postImage(widget.postId); }
  @override
  void didUpdateWidget(covariant PostImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId || oldWidget.api != widget.api) {
      bytes = widget.api.postImage(widget.postId);
    }
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<List<int>>(
    future: bytes,
    builder: (context, snapshot) {
      if (snapshot.hasData) return Image.memory(Uint8List.fromList(snapshot.data!), fit: widget.fit,
        gaplessPlayback: false, errorBuilder: (_, __, ___) => const Center(child: Icon(CupertinoIcons.photo)));
      if (snapshot.hasError) return Center(child: CupertinoButton(
        padding: EdgeInsets.zero, minimumSize: const Size(44, 44),
        onPressed: () => setState(() => bytes = widget.api.postImage(widget.postId)),
        child: const Icon(CupertinoIcons.refresh, semanticLabel: 'Retry photo')));
      return const Center(child: CupertinoActivityIndicator());
    },
  );
}
