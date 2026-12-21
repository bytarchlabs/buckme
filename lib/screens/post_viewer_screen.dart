import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:buckme_savings/models/feed.dart';
import 'package:buckme_savings/services/story_image.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/user_avatar.dart';

/// Expanded, read-only view of a public 24-hour post from the feed.
class PostViewerScreen extends StatelessWidget {
  const PostViewerScreen({super.key, required this.moment});

  final FeedMoment moment;

  static const List<Color> _gradient = [
    Color(0xFF0284C7),
    Color(0xFF3730A3),
  ];

  Uint8List? _photo() {
    final raw = moment.imageBase64;
    if (raw == null || raw.isEmpty) return null;
    try {
      return decodeStoryImage(raw);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = _photo();
    final name = moment.authorName.trim().isEmpty
        ? (moment.mine ? 'You' : 'BuckMe user')
        : moment.authorName.trim();
    final handle = moment.handleLabel;
    final text = moment.title.trim();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.public_rounded, color: AppTheme.primary, size: 18),
            SizedBox(width: 6),
            Text(
              'Public post',
              style: TextStyle(
                color: AppTheme.textDark,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Row(
              children: [
                UserAvatar(name: name, size: 46),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.textDark,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (handle.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                handle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.primary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Public · ${moment.ageLabel} · lasts 24 hours',
                        style: const TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (photo != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.memory(
                  photo,
                  width: double.infinity,
                  fit: BoxFit.fitWidth,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => _missingPhoto(),
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (text.isNotEmpty)
              SelectableText(
                text,
                style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 15.5,
                  height: 1.45,
                ),
              ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.card.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.schedule_rounded,
                      color: AppTheme.textMuted, size: 16),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Public posts disappear from feeds 24 hours after they '
                      'are shared.',
                      style: TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 11.5,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _missingPhoto() {
    return Container(
      height: 160,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: _gradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, color: Colors.white, size: 34),
          SizedBox(height: 6),
          Text(
            'Photo unavailable',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
