import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/story_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Opens the story composer for a place (ATM, terminal, anywhere on the map).
///
/// The photo is optional; it is degraded to a small JPEG before sharing so it
/// fits through the peer network.
Future<void> showStoryComposer(
  BuildContext context, {
  required StoryPlace place,
  required String placeName,
  required String address,
  required double lat,
  required double lng,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _StoryComposer(
      place: place,
      placeName: placeName,
      address: address,
      lat: lat,
      lng: lng,
    ),
  );
}

/// Opens the story composer for wherever the user is right now.
///
/// Uses the shared location cache first; if GPS is not ready yet it asks for
/// a fix briefly and still opens the composer (a story can be posted without
/// a pin).
Future<void> showStoryComposerHere(BuildContext context) async {
  var pos = LiveLocationService.instance.current;
  pos ??= await LiveLocationService.instance.start();
  if (!context.mounted) return;
  final lat = pos?.latitude ?? 0;
  final lng = pos?.longitude ?? 0;
  return showStoryComposer(
    context,
    place: StoryPlace.other,
    placeName: pos == null ? 'Somewhere' : 'Here',
    address: pos == null
        ? 'Share where you are'
        : '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}',
    lat: lat,
    lng: lng,
  );
}

class _StoryComposer extends StatefulWidget {
  const _StoryComposer({
    required this.place,
    required this.placeName,
    required this.address,
    required this.lat,
    required this.lng,
  });

  final StoryPlace place;
  final String placeName;
  final String address;
  final double lat;
  final double lng;

  @override
  State<_StoryComposer> createState() => _StoryComposerState();
}

class _StoryComposerState extends State<_StoryComposer> {
  final _caption = TextEditingController();
  final _picker = ImagePicker();
  Uint8List? _photo;
  bool _sharing = false;

  @override
  void dispose() {
    _caption.dispose();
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

  Future<void> _share() async {
    if (_sharing) return;
    if (_caption.text.trim().isEmpty && _photo == null) {
      AppToast.warning(context, 'Add a caption or a photo first');
      return;
    }
    setState(() => _sharing = true);
    try {
      final sent = await StoryService.instance.publish(
        place: widget.place,
        placeName: widget.placeName,
        address: widget.address,
        lat: widget.lat,
        lng: widget.lng,
        caption: _caption.text,
        photo: _photo,
      );
      if (!mounted) return;
      Navigator.pop(context);
      AppToast.success(
        context,
        sent == 0
            ? 'Story saved. Add friends to share it.'
            : 'Story shared with $sent friend${sent == 1 ? '' : 's'}',
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, 'Could not share the story: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        decoration: const BoxDecoration(
          color: AppTheme.bg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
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
                const Icon(Icons.auto_stories, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Story at ${widget.placeName}',
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 16,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(widget.address,
                style: const TextStyle(
                    color: AppTheme.textMuted, fontSize: 11)),
            const SizedBox(height: 12),
            TextField(
              controller: _caption,
              maxLines: 3,
              minLines: 1,
              style: const TextStyle(color: AppTheme.textDark, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'What happened here?',
                hintStyle:
                    const TextStyle(color: AppTheme.textMuted, fontSize: 13),
                filled: true,
                fillColor: AppTheme.card,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (_photo != null)
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(
                      _photo!,
                      height: 120,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: IconButton(
                      onPressed: () => setState(() => _photo = null),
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
                      label: const Text('Photo'),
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
                onPressed: _sharing ? null : _share,
                icon: _sharing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send, size: 16),
                label: Text(_sharing ? 'Sharing…' : 'Share with friends'),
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
    );
  }
}
