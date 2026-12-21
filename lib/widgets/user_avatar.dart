import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:buckme_savings/services/story_image.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// Circular avatar with an optional Instagram-style story ring.
///
/// Shows the story photo when [imageBase64] decodes, otherwise a colored
/// initial circle so every author still has a recognisable face in the feed.
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    this.name = '',
    this.imageBase64,
    this.size = 40,
    this.ring = false,
    this.icon,
    this.background,
  });

  final String name;
  final String? imageBase64;
  final double size;

  /// Draws the warm gradient ring used for live stories.
  final bool ring;

  /// Optional icon instead of the initial.
  final IconData? icon;

  /// Overrides the default purple gradient behind the initial.
  final Color? background;

  static const List<Color> _ringColors = [
    Color(0xFFFEDA75),
    Color(0xFFFA7E1E),
    Color(0xFFD62976),
    Color(0xFF962FBF),
    Color(0xFF4F5BD5),
  ];

  Uint8List? _photo() {
    final raw = imageBase64;
    if (raw == null || raw.isEmpty) return null;
    try {
      return decodeStoryImage(raw);
    } catch (_) {
      return null;
    }
  }

  String get _initial {
    final n = name.trim();
    if (n.isEmpty) return '?';
    return n[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final avatarSize = ring ? size - 6 : size;
    final bytes = _photo();
    final inner = Container(
      width: avatarSize,
      height: avatarSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: bytes == null
            ? LinearGradient(
                colors: [
                  background ?? AppTheme.primary,
                  (background ?? AppTheme.accent).withValues(alpha: 0.75),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : null,
        color: bytes != null ? AppTheme.locked : null,
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: bytes != null
          ? Image.memory(
              bytes,
              width: avatarSize,
              height: avatarSize,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => _fallback(avatarSize),
            )
          : _fallback(avatarSize),
    );
    if (!ring) return inner;
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(2.5),
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: _ringColors,
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
        ),
      ),
      child: Container(
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: AppTheme.bg,
        ),
        padding: const EdgeInsets.all(1.5),
        alignment: Alignment.center,
        child: inner,
      ),
    );
  }

  Widget _fallback(double avatarSize) {
    if (icon != null) {
      return Icon(icon, color: Colors.white, size: avatarSize * 0.5);
    }
    return Text(
      _initial,
      style: TextStyle(
        color: Colors.white,
        fontSize: avatarSize * 0.42,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}
