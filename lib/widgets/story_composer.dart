import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/story_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Opens the story composer for a place (ATM, terminal, anywhere on the map).
///
/// The user picks Public (shared for 24 hours) or Local only (saved on this
/// phone). A photo from the camera or gallery is optional; text-only stories
/// work too. Photos are degraded to a small JPEG before sharing.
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
  // Public sharing needs the social extensions; without them a story can
  // only be kept on this phone.
  final bool _canSharePublic = StoryService.canSharePublicStory;
  late bool _isPublic = _canSharePublic;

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
    final caption = _caption.text.trim();
    if (caption.isEmpty && _photo == null) {
      AppToast.warning(
        context,
        _isPublic
            ? 'Add a caption, photo, or both to share'
            : 'Add a caption or photo to save',
      );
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
        caption: caption,
        photo: _photo,
        isPublic: _isPublic,
      );
      if (!mounted) return;
      final nav = Navigator.of(context);
      if (!_isPublic) {
        AppToast.success(context, 'Story saved locally · only you can see it');
      } else if (sent == 0) {
        AppToast.info(
          context,
          AppData.instance.friends.isEmpty
              ? 'Story saved · add friends to share it'
              : 'Story saved · queued for when friends connect',
        );
      } else {
        AppToast.success(
          context,
          'Story shared with $sent phone${sent == 1 ? '' : 's'}',
        );
      }
      nav.pop();
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, 'Could not save the story: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Widget _visibilityChoice({
    required bool isPublic,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final selected = _isPublic == isPublic;
    return Expanded(
      child: GestureDetector(
        onTap: _sharing ? null : () => setState(() => _isPublic = isPublic),
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.primary.withValues(alpha: 0.2)
                : AppTheme.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? AppTheme.primary : AppTheme.locked,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon,
                      size: 15,
                      color: selected ? AppTheme.accent : AppTheme.textMuted),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color:
                            selected ? AppTheme.textDark : AppTheme.textMuted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 10,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final safeBottom = MediaQuery.of(context).padding.bottom;
    final maxHeight = MediaQuery.of(context).size.height * 0.9;
    final title = widget.placeName.trim().isEmpty
        ? 'Story'
        : 'Story at ${widget.placeName.trim()}';
    final address = widget.address.trim();
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: const BoxDecoration(
          color: AppTheme.bg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 20 + safeBottom),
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
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              if (address.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  address,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'Who can see this?',
                style: TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  if (_canSharePublic) ...[
                    _visibilityChoice(
                      isPublic: true,
                      icon: Icons.public_rounded,
                      title: 'Public',
                      subtitle: 'Shared for 24h with friends and peers',
                    ),
                    const SizedBox(width: 8),
                  ],
                  _visibilityChoice(
                    isPublic: false,
                    icon: Icons.lock_outline_rounded,
                    title: 'Local only',
                    subtitle: 'Saved on this phone, never shared',
                  ),
                ],
              ),
              if (!_canSharePublic)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Install the Feed or Community extension to share a story publicly.',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 10.5),
                  ),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _caption,
                maxLength: Story.maxCaptionLength,
                maxLines: 4,
                minLines: 2,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(color: AppTheme.textDark, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'What happened here? (optional with a photo)',
                  hintStyle:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 13),
                  filled: true,
                  fillColor: AppTheme.card,
                  counterStyle: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              if (_photo != null) ...[
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        _photo!,
                        height: 140,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: IconButton(
                        onPressed: _sharing
                            ? null
                            : () => setState(() => _photo = null),
                        tooltip: 'Remove photo',
                        icon: const Icon(Icons.close,
                            size: 18, color: Colors.white),
                        style: IconButton.styleFrom(
                            backgroundColor: Colors.black54),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed:
                          _sharing ? null : () => _pick(ImageSource.camera),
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
                      onPressed:
                          _sharing ? null : () => _pick(ImageSource.gallery),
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
                              strokeWidth: 2, color: Colors.white),
                        )
                      : Icon(
                          _isPublic
                              ? Icons.send_rounded
                              : Icons.lock_outline_rounded,
                          size: 16,
                        ),
                  label: Text(
                    _sharing
                        ? (_isPublic ? 'Sharing…' : 'Saving…')
                        : (_isPublic ? 'Share story' : 'Save story locally'),
                  ),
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
