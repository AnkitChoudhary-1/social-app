import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';
import 'mention_suggestions.dart';
import 'zino_colors.dart';

class PickedImage {
  final Uint8List bytes;
  final String filename;
  const PickedImage(this.bytes, this.filename);

  bool get isGif => filename.toLowerCase().endsWith('.gif');
}

typedef PickImage = Future<PickedImage?> Function();

class CreatePostScreen extends StatefulWidget {
  const CreatePostScreen({
    super.key,
    required this.api,
    required this.onPosted,
    required this.onSessionExpired,
    this.pickImage,
    this.showCloseButton = false,
  });

  final SocialApi api;
  final VoidCallback onPosted;
  final VoidCallback onSessionExpired;
  final PickImage? pickImage;
  final bool showCloseButton;

  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  static const int _maxImages = 10;

  final caption = TextEditingController();
  final pageController = PageController();
  final List<PickedImage> images = [];
  int currentIndex = 0;
  bool busy = false;
  String notice = '';

  @override
  void dispose() {
    caption.dispose();
    pageController.dispose();
    super.dispose();
  }

  Future<void> _pickPhotos() async {
    if (busy || images.length >= _maxImages) return;
    setState(() => notice = '');
    try {
      if (widget.pickImage != null) {
        final picked = await widget.pickImage!();
        if (picked == null || !mounted) return;
        setState(() => images.add(picked));
        return;
      }
      final remaining = _maxImages - images.length;
      final files = await ImagePicker().pickMultiImage(
        limit: remaining > 1 ? remaining : null,
      );
      if (files.isEmpty || !mounted) return;
      final added = <PickedImage>[];
      for (final file in files.take(remaining)) {
        final bytes = await file.readAsBytes();
        added.add(PickedImage(bytes, file.name.isEmpty ? 'upload.jpg' : file.name));
      }
      if (!mounted || added.isEmpty) return;
      setState(() => images.addAll(added));
    } catch (_) {
      if (mounted) setState(() => notice = 'Unable to select those photos.');
    }
  }

  Future<void> _pickGif() async {
    if (busy || images.length >= _maxImages) return;
    setState(() => notice = '');
    try {
      // Omit maxWidth/maxHeight/imageQuality so Android preserves animated GIF bytes.
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      final name = file.name.isEmpty ? 'animation.gif' : file.name;
      setState(() => images.add(PickedImage(bytes, name)));
    } catch (_) {
      if (mounted) setState(() => notice = 'Unable to select that GIF.');
    }
  }

  void _removeAt(int idx) {
    setState(() {
      images.removeAt(idx);
      if (currentIndex >= images.length && images.isNotEmpty) {
        currentIndex = images.length - 1;
      } else if (images.isEmpty) {
        currentIndex = 0;
      }
    });
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (busy) return;
    if (images.isEmpty) {
      setState(() => notice = 'Choose at least one photo or GIF first.');
      return;
    }
    if (caption.text.trim().runes.length > 2200) {
      setState(() => notice = 'Caption must be 2,200 characters or fewer.');
      return;
    }
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      await widget.api.createPostMultiple(
        images: [
          for (final img in images) (bytes: img.bytes, filename: img.filename),
        ],
        caption: caption.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        images.clear();
        currentIndex = 0;
        caption.clear();
      });
      widget.onPosted();
    } on SessionExpired {
      if (mounted) widget.onSessionExpired();
    } on AuthException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } on SocialException catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => notice = 'Could not share the post. Please try again.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZinoPalette.of(context);
    return CupertinoPageScaffold(
      backgroundColor: palette.phoneBg,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: palette.surface,
        middle: Text(
          images.length > 1 ? 'New post (${images.length}/$_maxImages)' : 'New post',
        ),
        leading: widget.showCloseButton
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: busy ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              )
            : null,
        trailing: CupertinoButton(
          key: const ValueKey('share-post'),
          padding: EdgeInsets.zero,
          onPressed: busy ? null : _submit,
          child: busy
              ? const CupertinoActivityIndicator()
              : const Text(
                  'Share',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: ZinoPalette.coral,
                  ),
                ),
        ),
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    notice,
                    style: const TextStyle(color: ZinoPalette.coral),
                  ),
                ),
              ),
            if (images.isEmpty)
              GestureDetector(
                key: const ValueKey('choose-photo'),
                onTap: _pickPhotos,
                child: Container(
                  height: 260,
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: palette.border),
                  ),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.images, size: 38, color: palette.textMuted),
                      const SizedBox(height: 10),
                      Text(
                        'Tap to choose photos or GIFs',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: palette.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Up to $_maxImages items per post',
                        style: TextStyle(fontSize: 12.5, color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              Stack(
                children: [
                  SizedBox(
                    height: 300,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: PageView.builder(
                        controller: pageController,
                        itemCount: images.length,
                        onPageChanged: (i) => setState(() => currentIndex = i),
                        itemBuilder: (ctx, i) => Image.memory(
                          images[i].bytes,
                          fit: BoxFit.cover,
                          width: double.infinity,
                        ),
                      ),
                    ),
                  ),
                  if (images.length > 1)
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xAA000000),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${currentIndex + 1} / ${images.length}',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 10,
                    left: 10,
                    child: GestureDetector(
                      onTap: busy ? null : () => _removeAt(currentIndex),
                      child: Container(
                        width: 30,
                        height: 30,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          color: Color(0xAA000000),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          LucideIcons.x,
                          size: 16,
                          color: CupertinoColors.white,
                        ),
                      ),
                    ),
                  ),
                  if (images[currentIndex].isGif)
                    Positioned(
                      bottom: 10,
                      left: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xCC000000),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'GIF',
                          style: TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (images.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < images.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: i == currentIndex ? 16 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: i == currentIndex
                                ? ZinoPalette.coral
                                : palette.border,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(12),
                    onPressed: busy || images.length >= _maxImages
                        ? null
                        : _pickPhotos,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.image_plus,
                            size: 16, color: palette.text),
                        const SizedBox(width: 6),
                        Text(
                          images.isEmpty ? 'Choose photo' : 'Add more',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: CupertinoButton(
                    key: const ValueKey('choose-gif'),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(12),
                    onPressed:
                        busy || images.length >= _maxImages ? null : _pickGif,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(LucideIcons.sparkles,
                            size: 16, color: ZinoPalette.coral),
                        const SizedBox(width: 6),
                        Text(
                          'Add GIF',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            CupertinoTextField(
              key: const ValueKey('caption'),
              controller: caption,
              placeholder: 'Write a caption… (@mention or #tag)',
              maxLines: 5,
              minLines: 3,
              maxLength: 2200,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.border),
              ),
            ),
            const SizedBox(height: 8),
            MentionSuggestions(api: widget.api, controller: caption),
          ],
        ),
      ),
    );
  }
}
