import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'package:buckme_savings/models/post.dart';
import 'package:buckme_savings/services/post_service.dart';
import 'package:buckme_savings/services/story_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Opens the composer for a public post (text and/or photo) that lasts 24h.
///
/// Posts are public: no friendship is needed to publish or to see them in
/// the feed on other phones. When opened from a map spot, pass its
/// [placeName], [address] and coordinates so the post carries the place.
Future<void> showPostComposer(
  BuildContext context, {
  String placeName = '',
  String address = '',
  double? lat,
  double? lng,
}) {
  if (!StoryService.canSharePublicStory) {
    AppToast.warning(
        context, 'Install the Feed or Community extension to post');
    return Future<void>.value();
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _PostComposer(
      placeName: placeName,
      address: address,
      lat: lat,
      lng: lng,
    ),
  );
}

class _PostComposer extends StatefulWidget {
  const _PostComposer({
    this.placeName = '',
    this.address = '',
    this.lat,
    this.lng,
  });

  final String placeName;
  final String address;
  final double? lat;
  final double? lng;

  @override
  State<_PostComposer> createState() => _PostComposerState();
}

class _PostComposerState extends State<_PostComposer> {
  final _text = TextEditingController();
  final _picker = ImagePicker();
  Uint8List? _photo;
  bool _posting = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() => _photo = bytes);
    } catch (e) {
      if (!mounted) return;
      AppToast.warning(context, 'Could not open the photo: $e');
    }
  }

  Future<void> _publish() async {
    if (_posting) return;
    if (_text.text.trim().isEmpty && _photo == null) {
      AppToast.warning(context, 'Write something or add a photo first');
      return;
    }
    setState(() => _posting = true);
    try {
      final sent = await PostService.instance.publish(
        text: _text.text,
        photo: _photo,
        placeName: widget.placeName,
        address: widget.address,
        lat: widget.lat,
        lng: widget.lng,
      );
      if (!mounted) return;
      final nav = Navigator.of(context);
      AppToast.success(
        context,
        sent == 0
            ? 'Public post is live for 24 hours'
            : 'Public post shared with $sent phone${sent == 1 ? '' : 's'} '
                '· 24h',
      );
      nav.pop();
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, 'Could not publish the post: $e');
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final maxHeight = MediaQuery.of(context).size.height * 0.9;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: const BoxDecoration(
          color: AppTheme.bg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.locked,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.public_rounded, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Public post',
                      style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text(
                      '24h',
                      style: TextStyle(
                        color: AppTheme.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Anyone on BuckMe can see this in their feed. No friendship '
                'needed. It disappears after 24 hours.',
                style: TextStyle(color: AppTheme.textMuted, fontSize: 11.5),
              ),
              if (widget.placeName.trim().isNotEmpty ||
                  widget.address.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppTheme.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.place_rounded,
                          color: AppTheme.accent, size: 16),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          [
                            if (widget.placeName.trim().isNotEmpty)
                              widget.placeName.trim(),
                            if (widget.address.trim().isNotEmpty &&
                                widget.address.trim() !=
                                    widget.placeName.trim())
                              widget.address.trim(),
                          ].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textDark,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                maxLength: Post.maxLength,
                maxLines: 6,
                minLines: 3,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(color: AppTheme.textDark, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: 'Share a money win, a tip, or what is on your mind…',
                  hintStyle:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 13),
                  filled: true,
                  fillColor: AppTheme.card,
                  counterStyle: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 10.5),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              if (_photo != null)
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        _photo!,
                        height: 150,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: IconButton(
                        onPressed: () => setState(() => _photo = null),
                        tooltip: 'Remove photo',
                        icon: const Icon(Icons.close,
                            size: 18, color: Colors.white),
                        style: IconButton.styleFrom(
                            backgroundColor: Colors.black54),
                      ),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pick(ImageSource.camera),
                        icon: const Icon(Icons.photo_camera_outlined, size: 16),
                        label: const Text('Camera'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.textDark,
                          side: const BorderSide(color: AppTheme.locked),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pick(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined, size: 16),
                        label: const Text('Gallery'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.textDark,
                          side: const BorderSide(color: AppTheme.locked),
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _posting ? null : _publish,
                  icon: _posting
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.public_rounded, size: 16),
                  label: Text(_posting ? 'Posting…' : 'Post publicly'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 44),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
