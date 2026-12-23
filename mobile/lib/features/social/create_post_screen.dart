import 'dart:typed_data';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/auth_api.dart';
import '../../core/social_api.dart';

class PickedImage {
  final Uint8List bytes;
  final String filename;
  const PickedImage(this.bytes, this.filename);
}

typedef PickImage = Future<PickedImage?> Function();

class CreatePostScreen extends StatefulWidget {
  const CreatePostScreen(
      {super.key,
      required this.api,
      required this.onPosted,
      required this.onSessionExpired,
      this.pickImage,
      this.showCloseButton = false});
  final SocialApi api;
  final VoidCallback onPosted;
  final VoidCallback onSessionExpired;
  final PickImage? pickImage;
  final bool showCloseButton;

  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  final caption = TextEditingController();
  Uint8List? imageBytes;
  String imageName = 'upload.jpg';
  bool busy = false;
  String notice = '';

  @override
  void dispose() {
    caption.dispose();
    super.dispose();
  }

  Future<PickedImage?> _defaultPick() async {
    final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85);
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    return PickedImage(bytes, file.name.isEmpty ? 'upload.jpg' : file.name);
  }

  Future<void> _pick() async {
    if (busy) return;
    setState(() => notice = '');
    try {
      final picked = await (widget.pickImage ?? _defaultPick)();
      if (picked == null || !mounted) return;
      setState(() {
        imageBytes = picked.bytes;
        imageName = picked.filename;
      });
    } catch (_) {
      if (mounted) setState(() => notice = 'Unable to select that photo.');
    }
  }

  Future<void> _submit() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (busy) return;
    final bytes = imageBytes;
    if (bytes == null) {
      setState(() => notice = 'Choose a photo first.');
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
      await widget.api.createPost(
          imageBytes: bytes, filename: imageName, caption: caption.text.trim());
      if (!mounted) return;
      setState(() {
        imageBytes = null;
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
    final muted = CupertinoColors.secondaryLabel.resolveFrom(context);
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('New post'),
        leading: widget.showCloseButton
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => Navigator.of(context).pop(),
                child: const Icon(LucideIcons.x, size: 22),
              )
            : null,
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: imageBytes == null
                  ? Container(
                      height: 220,
                      color: CupertinoColors.systemGrey5.resolveFrom(context),
                      alignment: Alignment.center,
                      child: Text('No photo selected',
                          style: TextStyle(color: muted)))
                  : Image.memory(imageBytes!,
                      height: 300, width: double.infinity, fit: BoxFit.cover),
            ),
            const SizedBox(height: 12),
            CupertinoButton.filled(
              onPressed: busy ? null : _pick,
              child: Text(imageBytes == null ? 'Choose photo' : 'Change photo'),
            ),
            const SizedBox(height: 12),
            CupertinoTextField(
              key: const ValueKey('caption'),
              controller: caption,
              enabled: !busy,
              minLines: 3,
              maxLines: 6,
              maxLength: 2200,
              placeholder: 'Write a caption (optional)',
              padding: const EdgeInsets.all(16),
            ),
            if (notice.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Semantics(liveRegion: true, child: Text(notice)),
              ),
            const SizedBox(height: 8),
            CupertinoButton.filled(
              key: const ValueKey('share-post'),
              onPressed: busy || imageBytes == null ? null : _submit,
              child: busy
                  ? const CupertinoActivityIndicator()
                  : const Text('Share'),
            ),
          ],
        ),
      ),
    );
  }
}
