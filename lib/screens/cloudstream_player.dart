// Full-screen media player: a Flutter rebuild of the phone player layout and
// gestures (top title/back, center play/rew/ffwd, bottom seek bar and control
// row, right-side episode drawer, speed/source/tracks/sync-subs dialogs,
// double-tap seek, swipe seek/volume/brightness, tap/hold-free controls that
// auto-hide, aspect-ratio resize, orientation lock/rotate and lock button).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';

import 'package:buckme_savings/services/cast_service.dart';
import 'package:buckme_savings/services/media_settings.dart';
import 'package:buckme_savings/services/media_downloads.dart';
import 'package:buckme_savings/services/pip_service.dart';

const Color _primary = Color(0xFFE53935);
const Color _text = Color(0xFFE9EAEE);
const Color _grayText = Color(0xFF9BA0A4);
const Color _black = Color(0xFF111111);
const Color _iconGray = Color(0xFF1C1C20);
const Color _videoButtonRipple = Color(0x32FFFFFF);
const Color _progressUnplayed = Color(0x66B5B5B5);
const Color _shadowOverlay = Color(0x66000000);

enum _CastAction { playCurrent, changeDevice, stop }

// ---- data passed from the media center ----

class PlayerSource {
  const PlayerSource({
    required this.url,
    this.label = '',
    this.quality = 0,
    this.headers = const {},
  });

  final String url;
  final String label;
  final int quality;
  final Map<String, String> headers;

  factory PlayerSource.fromMap(Map<String, dynamic> m) {
    final rawQuality = m['quality'];
    return PlayerSource(
      url: (m['url'] ?? '').toString(),
      label: (m['label'] ?? '').toString(),
      quality: rawQuality is num ? rawQuality.toInt() : 0,
      headers: _stringMap(m['headers']),
    );
  }

  String get displayLabel {
    final text = label.trim();
    final qualityText = quality > 0 ? '${quality}p' : '';
    if (text.isEmpty) return qualityText.isEmpty ? 'Default' : qualityText;
    if (qualityText.isEmpty || text.contains(qualityText)) return text;
    return '$text $qualityText';
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'url': url,
        'label': label,
        'quality': quality,
        'headers': headers,
      };
}

class PlayerSubtitle {
  const PlayerSubtitle({
    required this.url,
    this.label = '',
    this.headers = const {},
  });

  final String url;
  final String label;
  final Map<String, String> headers;

  factory PlayerSubtitle.fromMap(Map<String, dynamic> m) => PlayerSubtitle(
        url: (m['url'] ?? '').toString(),
        label: (m['label'] ?? '').toString(),
        headers: _stringMap(m['headers']),
      );

  String get displayLabel {
    final value = label.trim();
    return value.isEmpty ? 'Default' : value;
  }
}

class PlayerLink {
  const PlayerLink({
    required this.videoUrl,
    this.subtitleUrl = '',
    this.headers = const {},
    this.sources = const [],
    this.subtitles = const [],
  });

  final String videoUrl;
  final String subtitleUrl;
  final Map<String, String> headers;
  final List<PlayerSource> sources;
  final List<PlayerSubtitle> subtitles;

  factory PlayerLink.fromMap(Map<String, dynamic> m) {
    final headers = _stringMap(m['headers']);
    final videoUrl = (m['videoUrl'] ?? '').toString();
    final subtitleUrl = (m['subtitleUrl'] ?? '').toString();
    final sources = <PlayerSource>[];
    final rawSources = m['sources'];
    if (rawSources is List) {
      for (final item in rawSources) {
        if (item is! Map) continue;
        final source = PlayerSource.fromMap(Map<String, dynamic>.from(item));
        if (source.url.isNotEmpty) sources.add(source);
      }
    }
    if (sources.isEmpty && videoUrl.isNotEmpty) {
      sources.add(PlayerSource(
        url: videoUrl,
        headers: headers,
        label: 'Default',
      ));
    }
    final subtitles = <PlayerSubtitle>[];
    final rawSubs = m['subtitles'];
    if (rawSubs is List) {
      for (final item in rawSubs) {
        if (item is! Map) continue;
        final sub = PlayerSubtitle.fromMap(Map<String, dynamic>.from(item));
        if (sub.url.isNotEmpty) subtitles.add(sub);
      }
    }
    if (subtitles.isEmpty && subtitleUrl.isNotEmpty) {
      subtitles.add(PlayerSubtitle(
        url: subtitleUrl,
        headers: headers,
        label: 'Default',
      ));
    }
    return PlayerLink(
      videoUrl: videoUrl,
      subtitleUrl: subtitleUrl,
      headers: headers,
      sources: sources,
      subtitles: subtitles,
    );
  }
}

class PlayerEpisode {
  const PlayerEpisode({
    required this.name,
    this.subtitle = '',
    this.data = '',
    this.url = '',
  });

  final String name;
  final String subtitle;
  final String data;
  final String url;
}

Map<String, String> _stringMap(Object? raw) {
  final out = <String, String>{};
  if (raw is Map) {
    for (final entry in raw.entries) {
      out[entry.key.toString()] = entry.value.toString();
    }
  }
  return out;
}

// ---- subtitles ----

class _SubtitleCue {
  const _SubtitleCue({
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  final int startMs;
  final int endMs;
  final String text;
}

int? _parseTimestamp(String raw) {
  final value = raw.trim().replaceAll(',', '.');
  final match =
      RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})(?:\.(\d{1,3}))?$').firstMatch(value);
  if (match == null) return null;
  final hours = int.tryParse(match.group(1) ?? '0') ?? 0;
  final minutes = int.tryParse(match.group(2) ?? '0') ?? 0;
  final seconds = int.tryParse(match.group(3) ?? '0') ?? 0;
  final fracRaw = match.group(4) ?? '';
  final millis = int.tryParse(fracRaw.padRight(3, '0')) ?? 0;
  return ((hours * 60 + minutes) * 60 + seconds) * 1000 + millis;
}

String _cleanSubtitleText(String raw) {
  var text = raw.replaceAll(RegExp(r'<[^>]*>'), '');
  text = text.replaceAll(RegExp(r'\{[^}]*\}'), '');
  text = text
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ');
  return text.trim();
}

List<_SubtitleCue> _parseSubtitleCues(String content) {
  final cues = <_SubtitleCue>[];
  final normalized = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  var i = 0;
  while (i < lines.length) {
    var line = lines[i].trim();
    if (line.isEmpty) {
      i++;
      continue;
    }
    if (line.startsWith('WEBVTT') ||
        line.startsWith('NOTE') ||
        line.startsWith('STYLE') ||
        line.startsWith('REGION')) {
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        i++;
      }
      continue;
    }
    if (!line.contains('-->') && i + 1 < lines.length) {
      final next = lines[i + 1].trim();
      if (next.contains('-->')) {
        i++;
        line = next;
      }
    }
    if (!line.contains('-->')) {
      i++;
      continue;
    }
    final parts = line.split('-->');
    if (parts.length < 2) {
      i++;
      continue;
    }
    final start = _parseTimestamp(parts[0]);
    final endRaw = parts[1].trim().split(RegExp(r'\s+')).first;
    final end = _parseTimestamp(endRaw);
    i++;
    final textLines = <String>[];
    while (i < lines.length && lines[i].trim().isNotEmpty) {
      textLines.add(lines[i]);
      i++;
    }
    if (start == null || end == null || end <= start) continue;
    final text = _cleanSubtitleText(textLines.join('\n'));
    if (text.isNotEmpty) {
      cues.add(_SubtitleCue(startMs: start, endMs: end, text: text));
    }
  }
  cues.sort((a, b) => a.startMs.compareTo(b.startMs));
  return cues;
}

String _clock(int totalSeconds) {
  final s = totalSeconds < 0 ? 0 : totalSeconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}

String _presetLabel(double preset) {
  if (preset == 0.25) return '0.25x';
  if (preset == 1.0) return '1.0x';
  if (preset == 1.25) return '1.25x';
  if (preset == 1.5) return '1.5x';
  return '2.0x';
}

String _formatSpeed(double speed) {
  final text = speed.toStringAsFixed(2);
  final trimmed = text.replaceFirst(RegExp(r'0$'), '');
  final noTrailingDot = trimmed.endsWith('.') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  return '${noTrailingDot}x';
}

// ---- skipped ring / play pause / seek bar painters ----

class _SkipRingPainter extends CustomPainter {
  const _SkipRingPainter({required this.color, required this.mirror});

  final Color color;
  final bool mirror;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width * 0.36;
    final stroke = size.width * 0.075;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    final rect = Rect.fromCircle(center: center, radius: radius);
    if (mirror) {
      canvas.save();
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
      _paintArrow(canvas, center, radius, stroke, color);
      canvas.drawArc(rect, -math.pi * 0.38, math.pi * 1.62, false, paint);
      canvas.restore();
    } else {
      canvas.drawArc(rect, -math.pi * 0.38, math.pi * 1.62, false, paint);
      _paintArrow(canvas, center, radius, stroke, color);
    }
  }

  void _paintArrow(
      Canvas canvas, Offset center, double radius, double stroke, Color color) {
    final tip = Offset(center.dx + radius * 0.55, center.dy - radius * 0.95);
    final arrow = Path()
      ..moveTo(tip.dx - stroke * 1.15, tip.dy - stroke * 0.1)
      ..lineTo(tip.dx + stroke * 1.15, tip.dy - stroke * 0.1)
      ..lineTo(tip.dx, tip.dy + stroke * 1.15)
      ..close();
    canvas.drawPath(arrow, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SkipRingPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.mirror != mirror;
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({
    required this.label,
    required this.mirror,
    required this.onTap,
  });

  final String label;
  final bool mirror;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 35,
      child: SizedBox(
        width: 70,
        height: 70,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: const Size(50, 50),
              painter: _SkipRingPainter(color: Colors.white, mirror: mirror),
            ),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.bold,
                height: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayPausePainter extends CustomPainter {
  const _PlayPausePainter({required this.paused});

  final bool paused;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white;
    if (paused) {
      final left = Path()
        ..moveTo(size.width * 0.26, size.height * 0.22)
        ..lineTo(size.width * 0.79, size.height * 0.50)
        ..lineTo(size.width * 0.26, size.height * 0.78)
        ..close();
      canvas.drawPath(left, paint);
    } else {
      canvas.drawRect(
        Rect.fromLTWH(size.width * 0.31, size.height * 0.22,
            size.width * 0.12, size.height * 0.56),
        paint,
      );
      canvas.drawRect(
        Rect.fromLTWH(size.width * 0.54, size.height * 0.22,
            size.width * 0.12, size.height * 0.56),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PlayPausePainter oldDelegate) =>
      oldDelegate.paused != paused;
}

class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton({required this.paused, required this.onTap});

  final bool paused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 45,
      child: SizedBox(
        width: 70,
        height: 70,
        child: CustomPaint(painter: _PlayPausePainter(paused: paused)),
      ),
    );
  }
}

class _SeekBar extends StatelessWidget {
  const _SeekBar({
    required this.positionMs,
    required this.durationMs,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
  });

  final int positionMs;
  final int durationMs;
  final VoidCallback onSeekStart;
  final void Function(double fraction) onSeekUpdate;
  final void Function(double fraction) onSeekEnd;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      double fractionFor(double dx) {
        final usable = width - 24;
        if (usable <= 0) return 0;
        return ((dx - 12) / usable).clamp(0.0, 1.0).toDouble();
      }

      void update(Offset local) => onSeekUpdate(fractionFor(local.dx));

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) {
          onSeekStart();
          update(details.localPosition);
        },
        onTapUp: (details) {
          update(details.localPosition);
          onSeekEnd(fractionFor(details.localPosition.dx));
        },
        onHorizontalDragStart: (details) {
          onSeekStart();
          update(details.localPosition);
        },
        onHorizontalDragUpdate: (details) => update(details.localPosition),
        onHorizontalDragEnd: (_) {
          final fraction = durationMs <= 0
              ? 0.0
              : (positionMs / durationMs).clamp(0.0, 1.0).toDouble();
          onSeekEnd(fraction);
        },
        child: SizedBox(
          height: 30,
          child: CustomPaint(
            painter: _SeekBarPainter(
              fraction: durationMs <= 0
                  ? 0.0
                  : (positionMs / durationMs).clamp(0.0, 1.0).toDouble(),
            ),
          ),
        ),
      );
    });
  }
}

class _SeekBarPainter extends CustomPainter {
  const _SeekBarPainter({required this.fraction});

  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    final barLeft = 12.0;
    final barRight = size.width - 12.0;
    if (barRight <= barLeft) return;
    final barWidth = barRight - barLeft;
    final track = Paint()
      ..color = _progressUnplayed
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(barLeft, centerY), Offset(barRight, centerY), track);
    final played = Paint()
      ..color = _primary
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final thumbX = barLeft + barWidth * fraction;
    canvas.drawLine(Offset(barLeft, centerY), Offset(thumbX, centerY), played);
    canvas.drawCircle(Offset(thumbX, centerY), 12, Paint()..color = _primary);
  }

  @override
  bool shouldRepaint(covariant _SeekBarPainter oldDelegate) =>
      oldDelegate.fraction != fraction;
}

class _VerticalBar extends StatelessWidget {
  const _VerticalBar({required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final fraction = value.clamp(0.0, 1.0).toDouble();
    return SizedBox(
      width: 5,
      height: 150,
      child: Column(
        children: [
          Expanded(
            flex: ((1 - fraction) * 1000).round().clamp(1, 999).toInt(),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Expanded(
            flex: (fraction * 1000).round().clamp(1, 999).toInt(),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---- player control button ----

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.iconSize = 24,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final color = active ? _primary : Colors.white;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(3),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(3),
          splashColor: _videoButtonRipple,
          highlightColor: const Color(0x1FFFFFFF),
          child: SizedBox(
            height: 45,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: iconSize),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({
    required this.label,
    required this.primary,
    required this.onTap,
    this.expand = false,
  });

  final String label;
  final bool primary;
  final VoidCallback onTap;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      height: 40,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: primary ? _text : _iconGray,
          foregroundColor: primary ? _iconGray : _text,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
            side: BorderSide(
              color: primary ? _iconGray : _text,
              width: 0.6,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: primary ? _iconGray : _text,
            fontSize: 14,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
    if (!expand) return button;
    return SizedBox(width: double.infinity, child: button);
  }
}

// ---- download source picker ----

/// Lets the user pick which resolved source (server and resolution) to save
/// for offline viewing. Entries that cannot be downloaded with audio (DASH,
/// video-only or audio-only renditions) are left out.
Future<PlayerSource?> showDownloadSourcePicker(
  BuildContext context,
  List<PlayerSource> sources, {
  String title = 'Download',
}) {
  final seen = <String>{};
  final list = <PlayerSource>[
    for (final source in sources)
      if (source.url.isNotEmpty &&
          MediaDownloads.canDownload(source.url, source.displayLabel) &&
          seen.add(source.url))
        source,
  ];
  return showModalBottomSheet<PlayerSource>(
    context: context,
    backgroundColor: _black,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Download', style: _pickerTitle),
                  const SizedBox(height: 2),
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: _grayText, fontSize: 13)),
                ],
              ),
            ),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                    'No downloadable source with audio was found',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _text, fontSize: 14)),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: list.length,
                  itemBuilder: (context, index) {
                    final source = list[index];
                    final host = Uri.tryParse(source.url)?.host ?? '';
                    final isHls = MediaDownloads.isHls(source.url);
                    return InkWell(
                      onTap: () => Navigator.pop(ctx, source),
                      child: Container(
                        height: 56,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(source.displayLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: _text, fontSize: 15)),
                                  if (host.isNotEmpty)
                                    Text(
                                        isHls ? '$host · HLS' : host,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: _grayText, fontSize: 11)),
                                ],
                              ),
                            ),
                            const Icon(Icons.download_outlined,
                                color: _grayText, size: 22),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    ),
  );
}

const TextStyle _pickerTitle = TextStyle(
    color: _text, fontSize: 18, fontWeight: FontWeight.bold);

// ---- main screen ----

enum _GestureAction { none, seek, brightness, volume }

enum _IndicatorKind { none, brightness, volume }

class CloudStreamPlayerScreen extends StatefulWidget {
  const CloudStreamPlayerScreen({
    super.key,
    required this.title,
    required this.link,
    this.episodes = const [],
    this.initialEpisode = 0,
    this.resolveEpisode,
    this.startAt = 0,
    this.onProgress,
    this.onEpisodeChanged,
    this.pendingLink,
    this.liveSources,
    this.loadSimilar,
    this.resolveSimilar,
  });

  final String title;
  final PlayerLink link;
  final List<PlayerEpisode> episodes;
  final int initialEpisode;
  final Future<PlayerLink?> Function(int index)? resolveEpisode;
  final int startAt;
  final void Function(int seconds, int durationSeconds)? onProgress;
  final void Function(int index)? onEpisodeChanged;

  /// The media call still running for [link]'s entry. Its sources are merged
  /// when it completes; until then [liveSources] may stream them in.
  final Future<PlayerLink?>? pendingLink;

  /// Source updates pushed by the extension while the media call runs
  /// (`hostMediaPush`), already filtered to this extension. Each event is
  /// `{type: sources, tag, sources, subtitles}`.
  final Stream<Map<String, dynamic>>? liveSources;

  /// Loads the "similar" drawer: related videos for this title (YouTube:
  /// matched from the title and uploader/artist). Null hides the drawer.
  final Future<List<PlayerEpisode>> Function()? loadSimilar;

  /// Resolves one similar entry into a playable link, replacing playback.
  final Future<PlayerLink?> Function(PlayerEpisode episode)? resolveSimilar;

  @override
  State<CloudStreamPlayerScreen> createState() =>
      _CloudStreamPlayerScreenState();
}

class _CloudStreamPlayerScreenState extends State<CloudStreamPlayerScreen>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  bool _loading = true;
  String? _error;
  bool _switching = false;

  late List<PlayerSource> _sources;
  int _sourceIndex = 0;
  late List<PlayerSubtitle> _subtitles;
  int _subtitleIndex = 0;
  List<_SubtitleCue> _cues = [];
  int _subtitleDelayMs = MediaSettings.subtitleDelayMs;
  String _currentSubtitle = '';
  int _subtitleRequest = 0;

  late int _episodeIndex;

  bool _isShowing = false;
  bool _locked = false;
  bool _lockedUiVisible = false;
  bool _episodesOpen = false;
  bool _wasPlayingBeforeEpisodes = false;

  // The similar video that replaced playback (its title replaces the header,
  // and its url marks that the sheet's pick was used).
  String? _similarActiveUrl;
  String? _similarTitle;
  List<PlayerEpisode>? _similarCache;

  // True while the app is in picture-in-picture, so the lifecycle callback
  // doesn't try to enter it again.
  bool _inPip = false;

  int _resizeMode = MediaSettings.resizeMode;
  double _speed = 1.0;
  double _volume = 1.0;
  double _brightness = 1.0;
  int get _seekSeconds => MediaSettings.seekSeconds;

  Timer? _hideTimer;
  Timer? _tickTimer;
  Timer? _indicatorTimer;
  Timer? _flashTimer;
  _IndicatorKind _indicator = _IndicatorKind.none;
  double _indicatorValue = 0;
  int _flashSide = 0;
  String? _seekPreview;

  bool _seeking = false;
  double _seekingFraction = 0;

  _GestureAction _gestureAction = _GestureAction.none;
  Offset _gestureStart = Offset.zero;
  Offset _gestureLast = Offset.zero;
  int _gestureStartPositionMs = 0;
  double _gestureSeekMs = 0;
  bool _gestureUiWasShowing = false;

  int _endTicks = 0;
  bool _completedHandled = false;
  int _lastSavedSecond = -1;

  // YouTube-style "up next" countdown when playback ends: shows the next
  // episode (or similar video) and starts it after a few seconds unless the
  // user cancels.
  static const int _nextCountdownSeconds = 3;
  Timer? _nextTimer;
  int _nextCountdown = 0;
  String? _nextLabel;
  String? _nextTitle;
  Future<void> Function()? _nextAction;

  // Progressive source loading: the media call runs while the player already
  // plays the first source, and each push appends more.
  StreamSubscription<Map<String, dynamic>>? _liveSub;
  final Set<String> _seenSourceUrls = {};
  bool _bootStarted = false;
  bool _liveLoading = false;
  int _liveDone = 0;
  int _liveTotal = 0;
  int _lastDurationMs = 0;
  bool _isLive = false;
  bool _holdSpeed = false;
  double _pinchScale = 1.0;
  double _pinchStart = 1.0;

  Offset _doubleTapPos = Offset.zero;
  bool _manualOrientation = false;

  StreamSubscription<GoogleCastSession?>? _castSessionSub;
  bool _castConnected = false;
  String _castDeviceName = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _castConnected = CastService.instance.isCasting;
    _castDeviceName = CastService.instance.deviceName;
    _castSessionSub = CastService.instance.sessionStream.listen(
      _handleCastSession,
    );
    _sources = widget.link.sources.isNotEmpty
        ? List<PlayerSource>.from(widget.link.sources)
        : widget.link.videoUrl.isEmpty
            ? <PlayerSource>[]
            : [
                PlayerSource(
                  url: widget.link.videoUrl,
                  headers: widget.link.headers,
                  label: 'Default',
                ),
              ];
    _seenSourceUrls.addAll(_sources.map((source) => source.url));
    _subtitles = List<PlayerSubtitle>.from(widget.link.subtitles);
    _subtitleIndex = _subtitles.isEmpty ? 0 : 1;
    _episodeIndex = widget.initialEpisode
        .clamp(0, widget.episodes.isEmpty ? 0 : widget.episodes.length - 1)
        .toInt();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    _liveLoading = widget.pendingLink != null || widget.liveSources != null;
    _attachLiveSources();
    _watchPendingLink();
    if (_sources.isNotEmpty) {
      _bootStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadVideo(startAt: widget.startAt));
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _inPip = false;
      return;
    }
    // Keep playing in the background (music from YouTube and other audio
    // providers) and mirror the video into picture-in-picture when the app
    // leaves the foreground, like CloudStream. Playback is never paused here:
    // PiP continues it, and background audio is a feature.
    final c = _controller;
    if (state == AppLifecycleState.inactive &&
        c != null &&
        c.value.isPlaying &&
        !_inPip &&
        !_castConnected) {
      unawaited(_enterPip());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _castSessionSub?.cancel();
    _liveSub?.cancel();
    _liveSub = null;
    _pushFlushTimer?.cancel();
    _pushFlushTimer = null;
    _hideTimer?.cancel();
    _tickTimer?.cancel();
    _indicatorTimer?.cancel();
    _flashTimer?.cancel();
    _nextTimer?.cancel();
    _nextTimer = null;
    _nextAction = null;
    final c = _controller;
    _controller = null;
    if (c != null) {
      _saveProgress(c);
      c.removeListener(_onControllerChanged);
      unawaited(c.dispose());
    }
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    unawaited(SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]));
    super.dispose();
  }

  bool get _hasEpisodes => widget.episodes.length > 1;

  String get _displayTitle {
    final similar = _similarTitle;
    if (similar != null && similar.isNotEmpty) return similar;
    if (widget.episodes.isNotEmpty &&
        _episodeIndex >= 0 &&
        _episodeIndex < widget.episodes.length) {
      final name = widget.episodes[_episodeIndex].name;
      if (name.isNotEmpty) return name;
    }
    return widget.title;
  }

  void _saveProgress(VideoPlayerController c) {
    // Progress belongs to the title the player was opened for; a similar
    // video played here would otherwise overwrite it with its own position.
    if (_similarActiveUrl != null) return;
    final seconds = c.value.position.inSeconds;
    if (seconds > 0 && seconds != _lastSavedSecond) {
      _lastSavedSecond = seconds;
      widget.onProgress?.call(seconds, c.value.duration.inSeconds);
    }
  }

  Future<void> _loadVideo({int startAt = 0}) async {
    final source = _sources[_sourceIndex];
    final old = _controller;
    _controller = null;
    if (old != null) {
      old.removeListener(_onControllerChanged);
      await old.dispose();
    }
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
      _switching = false;
      _cues = [];
      _currentSubtitle = '';
      _subtitleRequest++;
      _completedHandled = false;
      _endTicks = 0;
      _lastSavedSecond = -1;
      _lastDurationMs = 0;
      _isLive = false;
    });
    VideoPlayerController? controller;
    try {
      final lowerUrl = source.url.toLowerCase();
      // A downloaded file plays from disk; everything else over the network.
      final isLocal = lowerUrl.startsWith('file://') ||
          lowerUrl.startsWith('/') ||
          RegExp(r'^[a-z]:\\').hasMatch(source.url);
      // Tell ExoPlayer what the URL is: a DASH manifest (YouTube), an HLS
      // playlist, or let it infer.
      final isDash = lowerUrl.contains('/dash') ||
          lowerUrl.contains('manifest/dash') ||
          lowerUrl.split('?').first.endsWith('.mpd');
      final isHls =
          lowerUrl.contains('.m3u8') || lowerUrl.contains('master.txt');
      if (isLocal) {
        final path = lowerUrl.startsWith('file://')
            ? Uri.parse(source.url).toFilePath()
            : source.url;
        controller = VideoPlayerController.file(File(path));
      } else {
        controller = VideoPlayerController.networkUrl(
          Uri.parse(source.url),
          httpHeaders: source.headers,
          formatHint:
              isDash ? VideoFormat.dash : isHls ? VideoFormat.hls : null,
          // Keep playing when the app goes to the background (CloudStream's
          // background playback).
          videoPlayerOptions:
              VideoPlayerOptions(allowBackgroundPlayback: true),
        );
      }
      _controller = controller;
      await controller.initialize();
      if (!mounted) {
        if (identical(_controller, controller)) _controller = null;
        await controller.dispose();
        return;
      }
      await controller.setPlaybackSpeed(_speed);
      await controller.setVolume(_volume);
      if (startAt > 0) {
        await controller.seekTo(Duration(seconds: startAt));
      }
      controller.addListener(_onControllerChanged);
      await controller.play();
      if (!mounted) return;
      setState(() => _loading = false);
      _applyAutoOrientation(controller.value.size);
      _scheduleTick();
      _scheduleHide();
      if (_subtitleIndex > 0) {
        unawaited(_loadSubtitle(_subtitleIndex));
      }
    } catch (e) {
      if (!mounted) return;
      if (_sourceIndex + 1 < _sources.length) {
        // This source cannot play: try the next one that has arrived.
        _sourceIndex++;
        await _loadVideo(startAt: startAt);
        return;
      }
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _scheduleTick() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      final c = _controller;
      if (c == null || !c.value.isInitialized) return;
      final value = c.value;
      final posMs = value.position.inMilliseconds;
      final durMs = value.duration.inMilliseconds;
      final subtitle = _subtitleAt(posMs);
      if (subtitle != _currentSubtitle) {
        setState(() => _currentSubtitle = subtitle);
      }
      _saveProgress(c);
      // A growing duration means a live stream (its window slides); remember
      // it so the controls can offer a jump to the live edge and the end
      // detection does not mistake the window end for the video end.
      if (durMs > 0) {
        if (_lastDurationMs > 0 && durMs > _lastDurationMs + 2000) {
          if (!_isLive) setState(() => _isLive = true);
        }
        _lastDurationMs = durMs;
      }
      if (value.isPlaying &&
          !_isLive &&
          durMs > 0 &&
          posMs >= durMs - 300 &&
          !_seeking &&
          !_episodesOpen) {
        _endTicks++;
        if (_endTicks == 2 && !_completedHandled) {
          _completedHandled = true;
          _onVideoEnded();
        }
      } else {
        _endTicks = 0;
      }
      // The controls read the position and playback state from the
      // controller: without a rebuild the timer, seek bar and play icon stay
      // frozen until the overlay is toggled. Rebuild only while it is shown.
      if (_isShowing || _lockedUiVisible) setState(() {});
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final c = _controller;
    if (c == null) return;
    final value = c.value;
    if (value.isInitialized) {
      final subtitle = _subtitleAt(value.position.inMilliseconds);
      if (subtitle != _currentSubtitle) {
        setState(() => _currentSubtitle = subtitle);
      }
    }
  }

  void _onVideoEnded() {
    if (_switching || _episodesOpen) return;
    if (MediaSettings.autoplayNext) {
      // A similar video isn't part of the episode list: never auto-advance
      // into the original title's next episode from it.
      if (_similarActiveUrl == null &&
          _hasEpisodes &&
          _episodeIndex + 1 < widget.episodes.length &&
          widget.resolveEpisode != null) {
        final nextIndex = _episodeIndex + 1;
        _startNextCountdown(
          label: 'Next episode',
          title: widget.episodes[nextIndex].name,
          action: () => _playEpisode(nextIndex),
        );
        return;
      }
      // YouTube keeps playing a related video when one ends.
      if (widget.loadSimilar != null && widget.resolveSimilar != null) {
        unawaited(_startSimilarCountdown());
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _isShowing = true;
    });
  }

  /// Shows the next episode/video with a countdown, then runs [action].
  void _startNextCountdown({
    required String label,
    required String title,
    required Future<void> Function() action,
  }) {
    _nextTimer?.cancel();
    _nextAction = action;
    if (!mounted) return;
    setState(() {
      _nextCountdown = _nextCountdownSeconds;
      _nextLabel = label;
      _nextTitle = title;
      _isShowing = false;
    });
    _nextTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_nextCountdown <= 1) {
        timer.cancel();
        _nextTimer = null;
        _playNextNow();
      } else {
        setState(() => _nextCountdown--);
      }
    });
  }

  /// Stops the "up next" countdown (keeps controls visible if requested).
  void _cancelNextCountdown({bool showControls = false}) {
    _nextTimer?.cancel();
    _nextTimer = null;
    _nextAction = null;
    if (!mounted) return;
    if (_nextCountdown == 0 && !showControls) return;
    setState(() {
      _nextCountdown = 0;
      _nextLabel = null;
      _nextTitle = null;
      if (showControls) _isShowing = true;
    });
  }

  /// Skips the rest of the countdown and plays the queued episode/video now.
  void _playNextNow() {
    _nextTimer?.cancel();
    _nextTimer = null;
    final run = _nextAction;
    _nextAction = null;
    if (mounted) {
      setState(() {
        _nextCountdown = 0;
        _nextLabel = null;
        _nextTitle = null;
      });
    }
    if (run != null) unawaited(run());
  }

  /// Queues the next related video (wrapping around), like YouTube's autoplay.
  Future<void> _startSimilarCountdown() async {
    final items = await _similarVideos();
    if (!mounted) return;
    if (items.isEmpty) {
      setState(() => _isShowing = true);
      return;
    }
    var index = items.indexWhere((item) =>
        (item.url.isNotEmpty ? item.url : item.name) == _similarActiveUrl);
    index = index < 0 ? 0 : (index + 1) % items.length;
    final next = items[index];
    _startNextCountdown(
      label: 'Next video',
      title: next.name,
      action: () => _playSimilar(next),
    );
  }

  void _applyAutoOrientation(Size size) {
    if (_manualOrientation) return;
    if (size.width <= 0 || size.height <= 0) return;
    final landscape = size.width > size.height;
    if (landscape) {
      unawaited(SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]));
    } else {
      unawaited(SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]));
    }
  }

  String _subtitleAt(int positionMs) {
    if (_cues.isEmpty) return '';
    final adjusted = positionMs + _subtitleDelayMs;
    var low = 0;
    var high = _cues.length - 1;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      final cue = _cues[mid];
      if (adjusted < cue.startMs) {
        high = mid - 1;
      } else if (adjusted >= cue.endMs) {
        low = mid + 1;
      } else {
        return cue.text;
      }
    }
    return '';
  }

  Future<void> _loadSubtitle(int index) async {
    if (index <= 0 || index > _subtitles.length) return;
    final request = ++_subtitleRequest;
    final sub = _subtitles[index - 1];
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      String text;
      if (sub.url.startsWith('file://') || sub.url.startsWith('/')) {
        final path = sub.url.startsWith('file://')
            ? Uri.parse(sub.url).toFilePath()
            : sub.url;
        text = utf8.decode(await File(path).readAsBytes(), allowMalformed: true);
      } else {
        // Subtitle CDNs often sit behind the same checks as the video: send
        // the current source's headers (Referer, User-Agent, cookies) as a
        // fallback, with the subtitle's own headers winning.
        final sourceHeaders = _sourceIndex >= 0 && _sourceIndex < _sources.length
            ? _sources[_sourceIndex].headers
            : const <String, String>{};
        final headers = <String, String>{...sourceHeaders, ...sub.headers};
        final res = await http.get(Uri.parse(sub.url), headers: headers);
        if (!mounted || request != _subtitleRequest) return;
        if (res.statusCode != 200 || res.bodyBytes.length > 4 * 1024 * 1024) {
          messenger?.showSnackBar(SnackBar(
              content: Text(
                  'Subtitle failed to load (HTTP ${res.statusCode})')));
          return;
        }
        text = utf8.decode(res.bodyBytes, allowMalformed: true);
      }
      final cues = _parseSubtitleCues(text);
      if (!mounted || request != _subtitleRequest) return;
      final pos = _controller?.value.position.inMilliseconds ?? 0;
      setState(() {
        _cues = cues;
        _currentSubtitle = _subtitleAt(pos);
      });
      if (cues.isEmpty) {
        messenger?.showSnackBar(
            const SnackBar(content: Text('Subtitle has no readable cues')));
      }
    } catch (e) {
      if (!mounted || request != _subtitleRequest) return;
      messenger?.showSnackBar(SnackBar(
          content: Text('Subtitle failed to load: $e')));
    }
  }

  Future<void> _playEpisode(int index) async {
    if (index < 0 || index >= widget.episodes.length) return;
    final resolver = widget.resolveEpisode;
    if (resolver == null) return;
    _cancelNextCountdown();
    if (_episodesOpen) {
      if (mounted) setState(() => _episodesOpen = false);
      _wasPlayingBeforeEpisodes = false;
    }
    _hideTimer?.cancel();
    final c = _controller;
    if (c != null && c.value.isPlaying) {
      await c.pause();
    }
    if (!mounted) return;
    setState(() {
      _switching = true;
      _loading = true;
      _error = null;
      _isShowing = false;
    });
    PlayerLink? link;
    String? error;
    try {
      link = await resolver(index);
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    final resolved = link;
    if (resolved == null || resolved.videoUrl.isEmpty) {
      setState(() {
        _loading = false;
        _switching = false;
        _error = error ?? 'No playable stream found';
      });
      return;
    }
    widget.onEpisodeChanged?.call(index);
    setState(() {
      _episodeIndex = index;
      _similarTitle = null;
      _similarActiveUrl = null;
      _sources = resolved.sources.isNotEmpty
          ? List<PlayerSource>.from(resolved.sources)
          : [
              PlayerSource(
                url: resolved.videoUrl,
                headers: resolved.headers,
                label: 'Default',
              ),
            ];
      _sourceIndex = 0;
      _subtitles = List<PlayerSubtitle>.from(resolved.subtitles);
      _subtitleIndex = _subtitles.isEmpty ? 0 : 1;
      _subtitleDelayMs = 0;
      _subtitleRequest++;
    });
    await _loadVideo();
  }

  /// The similar list, loaded once per player (the drawer and autoplay share
  /// it).
  Future<List<PlayerEpisode>> _similarVideos() async {
    final cached = _similarCache;
    if (cached != null) return cached;
    final loader = widget.loadSimilar;
    if (loader == null) return const <PlayerEpisode>[];
    final items = await loader();
    _similarCache = items;
    return items;
  }

  /// The "similar" drawer: related videos from [CloudStreamPlayerScreen.loadSimilar]
  /// (YouTube: matched from the title and uploader/artist). Picking one
  /// resolves it and replaces playback in this player.
  Future<void> _showSimilarSheet() async {
    final loader = widget.loadSimilar;
    final resolver = widget.resolveSimilar;
    if (loader == null || resolver == null) return;
    final c = _controller;
    final wasPlaying = c?.value.isPlaying ?? false;
    if (wasPlaying) unawaited(c!.pause());
    final itemsFuture = _similarVideos();
    if (!mounted) return;
    PlayerEpisode? picked;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _black,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.6,
          child: FutureBuilder<List<PlayerEpisode>>(
            future: itemsFuture,
            builder: (ctx, snapshot) {
              final items = snapshot.data ?? const <PlayerEpisode>[];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 6, 8),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text('Similar',
                              style: TextStyle(
                                  color: _text,
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold)),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close,
                              color: _grayText, size: 22),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: snapshot.connectionState != ConnectionState.done
                        ? const Center(
                            child: CircularProgressIndicator(color: _text))
                        : items.isEmpty
                            ? const Center(
                                child: Text(
                                  'No similar videos found',
                                  style: TextStyle(color: _grayText),
                                ),
                              )
                            : ListView.builder(
                                padding: EdgeInsets.zero,
                                itemCount: items.length,
                                itemBuilder: (context, index) {
                                  final item = items[index];
                                  final active = _similarActiveUrl != null &&
                                      _similarActiveUrl ==
                                          (item.url.isNotEmpty
                                              ? item.url
                                              : item.name);
                                  return InkWell(
                                    onTap: () {
                                      picked = item;
                                      Navigator.pop(ctx);
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 10),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 36,
                                            height: 36,
                                            decoration: BoxDecoration(
                                              color: active
                                                  ? _primary
                                                  : _iconGray,
                                              shape: BoxShape.circle,
                                            ),
                                            child: Icon(
                                              active
                                                  ? Icons.play_arrow
                                                  : Icons.video_library_outlined,
                                              color: _text,
                                              size: 18,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(item.name,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      color: active
                                                          ? _primary
                                                          : _text,
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    )),
                                                if (item.subtitle.isNotEmpty)
                                                  Text(item.subtitle,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                          color: _grayText,
                                                          fontSize: 11)),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    if (!mounted) return;
    final choice = picked;
    if (choice != null) {
      await _playSimilar(choice);
    } else if (wasPlaying) {
      await _controller?.play();
    }
  }

  /// Resolves a similar entry and plays it here, keeping the player open.
  Future<void> _playSimilar(PlayerEpisode episode) async {
    final resolver = widget.resolveSimilar;
    if (resolver == null) return;
    _cancelNextCountdown();
    setState(() {
      _switching = true;
      _loading = true;
      _error = null;
      _isShowing = false;
    });
    PlayerLink? link;
    String? error;
    try {
      link = await resolver(episode);
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    if (link == null || (link.videoUrl.isEmpty && link.sources.isEmpty)) {
      setState(() {
        _loading = false;
        _switching = false;
        _error = error ?? 'No playable stream found';
      });
      return;
    }
    final resolved = link;
    // The previous video's live pushes no longer belong to what is playing.
    _liveSub?.cancel();
    _liveSub = null;
    setState(() {
      _similarTitle = episode.name;
      _similarActiveUrl =
          episode.url.isNotEmpty ? episode.url : episode.name;
      _sources = resolved.sources.isNotEmpty
          ? List<PlayerSource>.from(resolved.sources)
          : [
              PlayerSource(
                url: resolved.videoUrl,
                headers: resolved.headers,
                label: 'Default',
              ),
            ];
      _sourceIndex = 0;
      _seenSourceUrls
        ..clear()
        ..addAll(_sources.map((source) => source.url));
      _subtitles = List<PlayerSubtitle>.from(resolved.subtitles);
      _subtitleIndex = _subtitles.isEmpty ? 0 : 1;
      _subtitleDelayMs = 0;
      _subtitleRequest++;
    });
    await _loadVideo();
  }

  Future<void> _switchSource(int index) async {
    if (index < 0 || index >= _sources.length || index == _sourceIndex) return;
    _cancelNextCountdown();
    final pos = _controller?.value.position.inMilliseconds ?? 0;
    final wasPlaying = _controller?.value.isPlaying ?? true;
    final c = _controller;
    if (c != null && c.value.isPlaying) {
      await c.pause();
    }
    if (!mounted) return;
    setState(() {
      _sourceIndex = index;
      _switching = true;
    });
    await _loadVideo(startAt: (pos / 1000).round());
    if (!mounted) return;
    final newController = _controller;
    if (!wasPlaying && newController != null) {
      await newController.pause();
    }
  }

  // ---- progressive source loading ----

  /// The entry whose sources are on screen, used to match pushed updates.
  String get _currentEntryTag =>
      widget.episodes.isNotEmpty && _episodeIndex < widget.episodes.length
          ? widget.episodes[_episodeIndex].data
          : '';

  void _attachLiveSources() {
    final live = widget.liveSources;
    if (live == null) return;
    _liveSub = live.listen(_onLiveSources);
  }

  /// Appends sources pushed while the media call runs, and starts playback on
  /// the first one that arrives. Pushes are coalesced into one rebuild every
  /// [_pushFlushDelay] so a provider streaming dozens of sources does not
  /// rebuild the player dozens of times and make it stutter.
  static const Duration _pushFlushDelay = Duration(milliseconds: 200);
  final List<PlayerSource> _pendingSources = <PlayerSource>[];
  final List<PlayerSubtitle> _pendingSubtitles = <PlayerSubtitle>[];
  Timer? _pushFlushTimer;

  /// Rebuilds the Sources dialog while it is open (null when it is closed).
  VoidCallback? _dialogRefresh;

  void _onLiveSources(Map<String, dynamic> event) {
    if (!mounted) return;
    if ((event['type'] ?? '').toString() != 'sources') return;
    final tag = (event['tag'] ?? '').toString();
    if (tag.isNotEmpty && tag != _currentEntryTag) return;

    final rawSources = event['sources'];
    if (rawSources is List) {
      for (final item in rawSources) {
        if (item is! Map) continue;
        final source = PlayerSource.fromMap(Map<String, dynamic>.from(item));
        if (source.url.isEmpty || !_seenSourceUrls.add(source.url)) continue;
        _pendingSources.add(source);
      }
    }
    final rawSubs = event['subtitles'];
    if (rawSubs is List) {
      for (final item in rawSubs) {
        if (item is! Map) continue;
        final sub = PlayerSubtitle.fromMap(Map<String, dynamic>.from(item));
        if (sub.url.isEmpty ||
            _subtitles.any((s) => s.url == sub.url) ||
            _pendingSubtitles.any((s) => s.url == sub.url)) {
          continue;
        }
        _pendingSubtitles.add(sub);
      }
    }
    final done = event['done'];
    final total = event['total'];
    if (done is num) _liveDone = done.toInt();
    if (total is num) _liveTotal = total.toInt();
    if (_pendingSources.isEmpty && _pendingSubtitles.isEmpty) {
      _dialogRefresh?.call();
      return;
    }
    if (_sources.isEmpty) {
      // Nothing is playing yet: show the first source right away.
      _flushPendingSources();
      return;
    }
    _pushFlushTimer ??= Timer(_pushFlushDelay, _flushPendingSources);
  }

  /// Applies the coalesced pushes in one rebuild.
  void _flushPendingSources() {
    _pushFlushTimer?.cancel();
    _pushFlushTimer = null;
    if (_pendingSources.isEmpty && _pendingSubtitles.isEmpty) return;
    final sources = List<PlayerSource>.of(_pendingSources);
    final subtitles = List<PlayerSubtitle>.of(_pendingSubtitles);
    _pendingSources.clear();
    _pendingSubtitles.clear();
    if (!mounted) return;
    setState(() {
      _sources.addAll(sources);
      _subtitles.addAll(subtitles);
    });
    _dialogRefresh?.call();
    _startIfNeeded();
  }

  /// Starts the player on the first available source, once.
  void _startIfNeeded() {
    if (_bootStarted || _sources.isEmpty) return;
    _bootStarted = true;
    unawaited(_loadVideo(startAt: widget.startAt));
  }

  void _watchPendingLink() {
    final pending = widget.pendingLink;
    if (pending == null) {
      if (widget.liveSources == null) _liveLoading = false;
      return;
    }
    unawaited(pending.then((link) {
      if (!mounted) return;
      _flushPendingSources();
      if (link != null) _mergeLink(link);
      setState(() => _liveLoading = false);
      _startIfNeeded();
      if (!_bootStarted && _sources.isEmpty && _error == null) {
        setState(() {
          _loading = false;
          _error = 'No playable stream found';
        });
      }
    }).catchError((Object error) {
      if (!mounted) return;
      setState(() {
        _liveLoading = false;
        if (!_bootStarted) {
          _loading = false;
          _error = error.toString().replaceFirst('Exception: ', '');
        }
      });
    }));
  }

  /// Merges a completed media result into the live source list.
  void _mergeLink(PlayerLink link) {
    final fresh = <PlayerSource>[];
    for (final source in link.sources) {
      if (source.url.isEmpty || !_seenSourceUrls.add(source.url)) continue;
      fresh.add(source);
    }
    if (link.sources.isEmpty &&
        link.videoUrl.isNotEmpty &&
        _seenSourceUrls.add(link.videoUrl)) {
      fresh.add(PlayerSource(
          url: link.videoUrl, headers: link.headers, label: 'Default'));
    }
    final freshSubs = <PlayerSubtitle>[
      for (final sub in link.subtitles)
        if (sub.url.isNotEmpty && !_subtitles.any((s) => s.url == sub.url)) sub
    ];
    if (fresh.isEmpty && freshSubs.isEmpty) return;
    setState(() {
      _sources.addAll(fresh);
      _subtitles.addAll(freshSubs);
    });
  }

  /// Stops waiting for more sources. Loaded sources stay, playback is not
  /// interrupted, and later pushes are ignored.
  void _skipLiveLoading() {
    _liveSub?.cancel();
    _liveSub = null;
    if (_liveLoading) setState(() => _liveLoading = false);
    _startIfNeeded();
  }

  void _selectSubtitle(int index) {
    if (index == _subtitleIndex) return;
    _subtitleRequest++;
    if (mounted) {
      setState(() {
        _subtitleIndex = index;
        _cues = [];
        _currentSubtitle = '';
      });
    }
    if (index > 0) {
      unawaited(_loadSubtitle(index));
    }
  }

  // ---- controls / auto hide ----

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      if (_isShowing &&
          !_locked &&
          !_seeking &&
          !_episodesOpen &&
          _indicator == _IndicatorKind.none) {
        setState(() => _isShowing = false);
      }
    });
  }

  void _cancelHide() {
    _hideTimer?.cancel();
  }

  void _poke() {
    if (!mounted) return;
    if (!_isShowing && !_locked) {
      setState(() => _isShowing = true);
    }
    if (!_locked) _scheduleHide();
  }

  void _handleTap() {
    if (_locked) {
      if (!mounted) return;
      setState(() => _lockedUiVisible = !_lockedUiVisible);
      return;
    }
    if (!mounted) return;
    if (_episodesOpen) {
      _toggleEpisodesOverlay(false);
      return;
    }
    if (_isShowing) {
      _cancelHide();
      setState(() => _isShowing = false);
    } else {
      setState(() => _isShowing = true);
      _scheduleHide();
    }
  }

  void _handleDoubleTap() {
    if (_locked || _loading || _error != null || _episodesOpen) return;
    final width = MediaQuery.sizeOf(context).width;
    if (_doubleTapPos.dx < width / 2) {
      _flashSeek(-1);
    } else {
      _flashSeek(1);
    }
  }

  void _flashSeek(int side) {
    if (_loading || _error != null) return;
    if (side < 0) {
      unawaited(_seekBy(-_seekSeconds));
    } else {
      unawaited(_seekBy(_seekSeconds));
    }
    _flashSide = side;
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      setState(() => _flashSide = 0);
    });
    setState(() {});
  }

  Future<void> _seekBy(int seconds) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final durationMs = c.value.duration.inMilliseconds;
    if (durationMs <= 0) return;
    var targetMs = c.value.position.inMilliseconds + seconds * 1000;
    if (targetMs < 0) targetMs = 0;
    if (targetMs > durationMs) targetMs = durationMs;
    _completedHandled = false;
    _cancelNextCountdown();
    await c.seekTo(Duration(milliseconds: targetMs));
    if (_isShowing) _scheduleHide();
  }

  Future<void> _togglePlay() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (!c.value.isPlaying &&
          c.value.position >= c.value.duration &&
          c.value.duration > Duration.zero) {
        _completedHandled = false;
        _cancelNextCountdown();
        await c.seekTo(Duration.zero);
      }
      await c.play();
    }
    _poke();
  }

  void _handleCastSession(GoogleCastSession? session) {
    final connected =
        session?.connectionState == GoogleCastConnectState.connected;
    final name = session?.device?.friendlyName ?? '';
    if (!mounted ||
        (connected == _castConnected && name == _castDeviceName)) {
      return;
    }
    setState(() {
      _castConnected = connected;
      _castDeviceName = name;
    });
  }

  void _castMessage(String message, {bool error = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor:
              error ? const Color(0xFF7A1B1B) : _iconGray,
          duration: Duration(seconds: error ? 5 : 3),
        ),
      );
  }

  bool _isCastableUrl(String url) {
    final uri = Uri.tryParse(url);
    return uri != null && uri.hasScheme && uri.scheme != 'file';
  }

  Future<void> _showCastSheet() async {
    if (!CastService.instance.isSupported) return;
    if (!CastService.instance.isInitialized) {
      try {
        await CastService.instance.initialize();
      } catch (_) {
        _castMessage('Chromecast is not available on this device.',
            error: true);
        return;
      }
      if (!CastService.instance.isInitialized) {
        _castMessage('Chromecast is not available on this device.',
            error: true);
        return;
      }
    }
    if (_castConnected) {
      await _showCastOptions();
      return;
    }
    final source = _sources[_sourceIndex];
    if (!_isCastableUrl(source.url)) {
      _castMessage(
        'This source is stored on the phone. Pick a streaming source to cast.',
        error: true,
      );
      return;
    }
    await _pickCastDevice();
  }

  Future<void> _showCastOptions() async {
    final device = _castDeviceName.isEmpty ? 'your TV' : _castDeviceName;
    final action = await showModalBottomSheet<_CastAction>(
      context: context,
      backgroundColor: _black,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 12, 4),
                child: Row(
                  children: [
                    const Icon(Icons.cast_connected, color: _primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Casting to $device',
                        style: const TextStyle(
                          color: _text,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.play_circle_outline, color: _text),
                title: const Text('Play this video on TV',
                    style: TextStyle(color: _text)),
                onTap: () => Navigator.pop(ctx, _CastAction.playCurrent),
              ),
              ListTile(
                leading: const Icon(Icons.tv, color: _text),
                title: const Text('Choose another TV',
                    style: TextStyle(color: _text)),
                onTap: () => Navigator.pop(ctx, _CastAction.changeDevice),
              ),
              ListTile(
                leading: const Icon(Icons.stop_circle_outlined, color: _text),
                title: const Text('Stop casting',
                    style: TextStyle(color: _text)),
                onTap: () => Navigator.pop(ctx, _CastAction.stop),
              ),
              if (_sources[_sourceIndex].headers.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 6, 20, 10),
                  child: Text(
                    'This source uses special HTTP headers; the default TV '
                    'receiver might not be able to play it.',
                    style: TextStyle(color: _grayText, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == _CastAction.playCurrent) {
      await _castCurrentToReceiver();
    } else if (action == _CastAction.changeDevice) {
      await _pickCastDevice();
    } else if (action == _CastAction.stop) {
      await CastService.instance.endSession();
      _castMessage('Stopped casting.');
    }
  }

  Future<void> _pickCastDevice() async {
    try {
      await CastService.instance.startDiscovery();
    } catch (_) {
      _castMessage(
        'Could not search for TVs. Make sure Google Play Services is up to date.',
        error: true,
      );
      return;
    }
    if (!mounted) return;
    GoogleCastDevice? device;
    try {
      device = await showModalBottomSheet<GoogleCastDevice>(
        context: context,
        backgroundColor: _black,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (ctx) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 8, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.cast, color: _text),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Cast to TV',
                          style: TextStyle(
                            color: _text,
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close, color: _grayText),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: StreamBuilder<List<GoogleCastDevice>>(
                    stream: CastService.instance.devicesStream,
                    initialData: CastService.instance.devices,
                    builder: (ctx, snapshot) {
                      if (snapshot.hasError) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'Could not search for Cast devices.',
                            style: TextStyle(color: _grayText),
                          ),
                        );
                      }
                      final devices =
                          snapshot.data ?? const <GoogleCastDevice>[];
                      if (devices.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.fromLTRB(24, 28, 24, 36),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(color: _primary),
                              SizedBox(height: 16),
                              Text(
                                'Looking for TVs and speakers on your Wi-Fi…',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: _grayText),
                              ),
                            ],
                          ),
                        );
                      }
                      return ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: 8),
                        itemCount: devices.length,
                        itemBuilder: (ctx, index) {
                          final device = devices[index];
                          return ListTile(
                            leading: const CircleAvatar(
                              backgroundColor: _iconGray,
                              child: Icon(Icons.tv, color: _text),
                            ),
                            title: Text(
                              device.friendlyName,
                              style: const TextStyle(color: _text),
                            ),
                            subtitle: Text(
                              device.modelName?.isNotEmpty == true
                                  ? device.modelName!
                                  : 'Cast device',
                              style: const TextStyle(color: _grayText),
                            ),
                            onTap: () => Navigator.pop(ctx, device),
                          );
                        },
                      );
                    },
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 4, 20, 14),
                  child: Text(
                    'Phone and TV need to be on the same Wi-Fi. Streams that '
                    'require private HTTP headers may not play on the TV.',
                    style: TextStyle(color: _grayText, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } finally {
      await CastService.instance.stopDiscovery();
    }
    if (!mounted || device == null) return;
    await _castToDevice(device);
  }

  Future<void> _castToDevice(GoogleCastDevice device) async {
    final source = _sources[_sourceIndex];
    if (!_isCastableUrl(source.url)) {
      _castMessage(
        'This source is stored on the phone. Pick a streaming source to cast.',
        error: true,
      );
      return;
    }
    _castMessage('Connecting to ${device.friendlyName}…');
    try {
      if (!CastService.instance.isConnectedTo(device)) {
        if (CastService.instance.isCasting) {
          await CastService.instance.endSession();
        }
        final connected = await CastService.instance.connect(device);
        if (!connected) {
          throw StateError('The TV did not accept the connection.');
        }
      }
      await _castCurrentToReceiver(deviceName: device.friendlyName);
    } catch (_) {
      _castMessage(
        'Could not cast to ${device.friendlyName}. Make sure the TV is on and '
        'on the same Wi-Fi network.',
        error: true,
      );
    }
  }

  Future<void> _castCurrentToReceiver({String? deviceName}) async {
    final source = _sources[_sourceIndex];
    if (!_isCastableUrl(source.url)) {
      _castMessage(
        'This source is stored on the phone. Pick a streaming source to cast.',
        error: true,
      );
      return;
    }
    try {
      await CastService.instance.load(
        url: source.url,
        title: widget.title,
        live: _isLive,
      );
      final c = _controller;
      if (c != null) await c.pause();
      if (!mounted) return;
      final name = deviceName ??
          (_castDeviceName.isEmpty ? 'your TV' : _castDeviceName);
      _castMessage(
        source.headers.isEmpty
            ? 'Casting to $name. Use your TV remote to control playback.'
            : 'Casting to $name. This source uses special headers, so it '
                'might not play on the TV.',
      );
    } catch (_) {
      _castMessage(
        'Could not start casting this source. Try another source.',
        error: true,
      );
    }
  }

  void _setSpeed(double value) {
    final clamped = value.clamp(0.1, 2.0).toDouble();
    setState(() => _speed = clamped);
    final c = _controller;
    if (c != null) {
      final future = c.setPlaybackSpeed(clamped);
      unawaited(future);
    }
  }

  void _cycleResize() {
    final next = (_resizeMode + 1) % 4;
    setState(() => _resizeMode = next);
    final label = const ['Fit to screen', 'Stretch', 'Zoom', 'Fill width'][next];
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(label),
        duration: const Duration(milliseconds: 900),
        behavior: SnackBarBehavior.floating,
        backgroundColor: _iconGray,
        width: 180,
      ),
    );
    _poke();
  }

  void _toggleOrientation() {
    _manualOrientation = true;
    final view = View.of(context);
    final landscape = view.physicalSize.width > view.physicalSize.height;
    if (landscape) {
      unawaited(SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]));
    } else {
      unawaited(SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]));
    }
    _poke();
  }

  void _toggleLock() {
    if (!_isShowing && !_locked) {
      setState(() => _isShowing = true);
    }
    setState(() {
      _locked = !_locked;
      _lockedUiVisible = false;
      if (_locked) _cancelHide();
      if (!_locked) {
        _isShowing = true;
        _scheduleHide();
      }
    });
  }

  void _toggleEpisodesOverlay(bool show) {
    if (_episodesOpen == show) return;
    if (show) {
      _cancelHide();
      _cancelNextCountdown();
      final c = _controller;
      _wasPlayingBeforeEpisodes = c?.value.isPlaying ?? false;
      if (_wasPlayingBeforeEpisodes) {
        final future = _controller?.pause();
        if (future != null) unawaited(future);
      }
      setState(() {
        _episodesOpen = true;
        _isShowing = false;
      });
    } else {
      final resume = _wasPlayingBeforeEpisodes;
      _wasPlayingBeforeEpisodes = false;
      setState(() => _episodesOpen = false);
      if (resume && _controller != null) {
        final future = _controller?.play();
        if (future != null) unawaited(future);
      }
    }
  }

  // ---- gestures ----

  void _startHoldSpeed() {
    if (_locked || _loading || _error != null || _episodesOpen) return;
    if (_holdSpeed) return;
    setState(() => _holdSpeed = true);
    unawaited(_controller?.setPlaybackSpeed(2.0));
  }

  void _endHoldSpeed() {
    if (!_holdSpeed) return;
    setState(() => _holdSpeed = false);
    unawaited(_controller?.setPlaybackSpeed(_speed));
  }

  Future<void> _seekToLive() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final end = c.value.duration;
    if (end <= Duration.zero) return;
    final target =
        end > const Duration(seconds: 2) ? end - const Duration(seconds: 2) : end;
    await c.seekTo(target);
    await c.play();
    _poke();
  }

  // Scale gestures carry both the one-finger drag (seek / brightness /
  // volume) and the two-finger pinch (zoom), like CloudStream's player.

  void _handleScaleStart(ScaleStartDetails details) {
    _pinchStart = _pinchScale;
    _handlePanStart(DragStartDetails(
        globalPosition: details.localFocalPoint,
        localPosition: details.localFocalPoint));
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2) {
      final next = (_pinchStart * details.scale).clamp(1.0, 3.0).toDouble();
      if (mounted) setState(() => _pinchScale = next);
      return;
    }
    _handlePanUpdate(DragUpdateDetails(
        globalPosition: details.localFocalPoint,
        localPosition: details.localFocalPoint,
        delta: details.focalPointDelta));
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    if (_pinchScale < 1.05) _pinchScale = 1.0;
    _handlePanEnd(DragEndDetails(
        primaryVelocity: details.velocity.pixelsPerSecond.dx));
  }

  Future<void> _restart() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    _completedHandled = false;
    await c.seekTo(Duration.zero);
    await c.play();
    _poke();
  }

  Future<void> _enterPip() async {
    if (_inPip || _castConnected) return;
    // Claim it before the await: entering PiP fires the lifecycle callback
    // that would otherwise ask to enter again.
    _inPip = true;
    final size = _controller?.value.size ?? Size.zero;
    final width = size.width > 0 ? size.width.round() : 16;
    final height = size.height > 0 ? size.height.round() : 9;
    final entered = await PipService.enter(width: width, height: height);
    if (!entered) _inPip = false;
    // When the system refuses PiP the video keeps playing in the background
    // (audio for music providers), which is what the user asked for.
  }

  void _handlePanStart(DragStartDetails details) {
    if (_locked || _loading || _error != null || _episodesOpen) return;
    _gestureAction = _GestureAction.none;
    _gestureStart = details.localPosition;
    _gestureLast = details.localPosition;
    _gestureStartPositionMs = _controller?.value.position.inMilliseconds ?? 0;
    _gestureSeekMs = _gestureStartPositionMs.toDouble();
    _gestureUiWasShowing = _isShowing;
    _cancelHide();
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (_locked || _loading || _error != null || _episodesOpen) return;
    final current = details.localPosition;
    final size = MediaQuery.sizeOf(context);
    final start = _gestureStart;
    if (_gestureAction == _GestureAction.none) {
      final dx = (current.dx - start.dx).abs() * 100 / size.height;
      final dy = (current.dy - start.dy).abs() * 100 / size.height;
      if (dy > 2.0) {
        if (_isShowing) setState(() => _isShowing = false);
        _gestureAction = start.dx >= size.width / 2
            ? _GestureAction.volume
            : _GestureAction.brightness;
      } else if (dx > 2.0) {
        _gestureAction = _GestureAction.seek;
      }
    }
    if (_gestureAction == _GestureAction.none) {
      _gestureLast = current;
      return;
    }
    if (_gestureAction == _GestureAction.seek) {
      final c = _controller;
      final durationMs = c?.value.duration.inMilliseconds ?? 0;
      if (durationMs > 0) {
        final diffX = (current.dx - start.dx) * 2 / size.width;
        final delta = durationMs * diffX * diffX;
        var next = _gestureStartPositionMs + (diffX < 0 ? -delta : delta);
        if (next < 0) next = 0;
        if (next > durationMs) next = durationMs.toDouble();
        _gestureSeekMs = next;
        final skip = next - _gestureStartPositionMs;
        final sign = skip.abs() < 1000 ? '' : (skip > 0 ? '+' : '-');
        final skipText = skip.abs() < 1000
            ? ''
            : ' [${sign}${_clock((skip.abs() / 1000).ceil())}]';
        setState(() {
          _seekPreview =
              '${_clock((next / 1000).ceil())}$skipText';
        });
      }
      _gestureLast = current;
      return;
    }
    final verticalAddition = (_gestureLast.dy - current.dy) * 2 / size.height;
    if (_gestureAction == _GestureAction.brightness) {
      final next = (_brightness + verticalAddition).clamp(0.1, 1.0).toDouble();
      _showIndicator(_IndicatorKind.brightness, next);
      if (mounted) setState(() => _brightness = next);
    } else if (_gestureAction == _GestureAction.volume) {
      final next = (_volume + verticalAddition).clamp(0.0, 1.0).toDouble();
      _showIndicator(_IndicatorKind.volume, next);
      if (mounted) setState(() => _volume = next);
      final c = _controller;
      if (c != null) {
        final future = c.setVolume(next);
        unawaited(future);
      }
    }
    _gestureLast = current;
  }

  void _handlePanEnd(DragEndDetails details) {
    final action = _gestureAction;
    _gestureAction = _GestureAction.none;
    if (action == _GestureAction.seek) {
      final c = _controller;
      if (c != null) {
        final target = _gestureSeekMs.round();
        final start = _gestureStartPositionMs;
        if ((target - start).abs() > 7000) {
          _completedHandled = false;
          final future = c.seekTo(Duration(milliseconds: target));
          unawaited(future);
        }
      }
    }
    if (mounted) {
      setState(() => _seekPreview = null);
    }
    if (_gestureUiWasShowing && !_locked && !_episodesOpen) {
      _scheduleHide();
    }
  }

  void _showIndicator(_IndicatorKind kind, double value) {
    _indicatorTimer?.cancel();
    if (mounted) {
      setState(() {
        _indicator = kind;
        _indicatorValue = value;
      });
    }
    _indicatorTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted) return;
      setState(() => _indicator = _IndicatorKind.none);
    });
  }

  // ---- dialogs ----

  Future<void> _showSpeedDialog() async {
    final c = _controller;
    final wasPlaying = c?.value.isPlaying ?? false;
    if (wasPlaying && c != null) {
      await c.pause();
    }
    if (!mounted) return;
    double draft = _speed;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          void apply(double value) {
            final clamped = value.clamp(0.1, 2.0).toDouble();
            setDialogState(() => draft = clamped);
            _setSpeed(clamped);
          }

          return Dialog(
            backgroundColor: _iconGray,
            insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _formatSpeed(draft),
                        style: const TextStyle(
                          color: _text,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: () => apply(draft - 0.1),
                          icon: const Icon(Icons.remove_circle_outline,
                              color: _text, size: 32),
                        ),
                        Expanded(
                          child: Slider(
                            value: draft.clamp(0.1, 2.0).toDouble(),
                            min: 0.1,
                            max: 2.0,
                            divisions: 38,
                            activeColor: _text,
                            inactiveColor: const Color(0xFF2B2C30),
                            thumbColor: _text,
                            onChanged: apply,
                          ),
                        ),
                        IconButton(
                          onPressed: () => apply(draft + 0.1),
                          icon: const Icon(Icons.add_circle_outline,
                              color: _text, size: 32),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                      child: Row(
                        children: [
                          for (final preset in const [0.25, 1.0, 1.25, 1.5, 2.0])
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2),
                                child: SizedBox(
                                  height: 40,
                                  child: ElevatedButton(
                                    onPressed: () => apply(preset),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _iconGray,
                                      foregroundColor: _text,
                                      elevation: 0,
                                      padding: EdgeInsets.zero,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(4),
                                        side: const BorderSide(
                                            color: _text, width: 0.6),
                                      ),
                                    ),
                                    child: Text(
                                      _presetLabel(preset),
                                      style: const TextStyle(
                                        color: _text,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    final controller = _controller;
    if (wasPlaying && controller != null) {
      await controller.play();
    }
    _scheduleHide();
  }

  Future<void> _showSourcesDialog() async {
    _cancelHide();
    int draftSource = _sourceIndex;
    int draftSubtitle = _subtitleIndex;
    final picked = await showDialog<(int, int)>(
      context: context,
      barrierColor: Colors.black54,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          // Pushes keep arriving while the dialog is open: refresh it so the
          // source count is live.
          _dialogRefresh = () {
            if (ctx.mounted) setDialogState(() {});
          };
          return Dialog(
          backgroundColor: _iconGray,
          insetPadding: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 620,
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.8,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _dialogListHeader(_sourcesHeader()),
                  Flexible(
                    child: Container(
                      constraints: const BoxConstraints(maxHeight: 230),
                      color: _black,
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (var i = 0; i < _sources.length; i++)
                            _dialogChoiceRow(
                              label: _sources[i].displayLabel,
                              selected: i == draftSource,
                              onTap: () => setDialogState(
                                  () => draftSource = i),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _dialogListHeader('Subtitles'),
                  Flexible(
                    child: Container(
                      constraints: const BoxConstraints(maxHeight: 210),
                      color: _black,
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          _dialogChoiceRow(
                            label: 'Off',
                            selected: draftSubtitle == 0,
                            onTap: () =>
                                setDialogState(() => draftSubtitle = 0),
                          ),
                          for (var i = 0; i < _subtitles.length; i++)
                            _dialogChoiceRow(
                              label: _subtitles[i].displayLabel,
                              selected: draftSubtitle == i + 1,
                              onTap: () => setDialogState(
                                  () => draftSubtitle = i + 1),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _DialogButton(
                          label: 'Apply',
                          primary: true,
                          onTap: () =>
                              Navigator.pop(ctx, (draftSource, draftSubtitle)),
                        ),
                        const SizedBox(width: 10),
                        _DialogButton(
                          label: 'Cancel',
                          primary: false,
                          onTap: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          );
        },
      ),
    );
    _dialogRefresh = null;
    if (!mounted) return;
    if (picked != null) {
      final (source, subtitle) = picked;
      _selectSubtitle(subtitle);
      if (source != _sourceIndex) {
        await _switchSource(source);
      } else {
        _poke();
      }
    } else {
      _scheduleHide();
    }
  }

  Future<void> _showTracksDialog() async {
    _cancelHide();
    int draftSource = _sourceIndex;
    final controller = _controller;
    var audioTracks = const <VideoAudioTrack>[];
    var selectedAudio = '';
    if (controller != null &&
        controller.value.isInitialized &&
        controller.isAudioTrackSupportAvailable()) {
      try {
        audioTracks = await controller.getAudioTracks();
        for (final track in audioTracks) {
          if (track.isSelected) {
            selectedAudio = track.id;
            break;
          }
        }
      } catch (_) {}
    }
    if (!mounted) return;
    final picked = await showDialog<int>(
      context: context,
      barrierColor: Colors.black54,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Dialog(
          backgroundColor: _iconGray,
          insetPadding: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 620,
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 300,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _dialogListHeader('Sources'),
                              Expanded(
                                child: Container(
                                  color: _black,
                                  child: ListView(
                                    children: [
                                      for (var i = 0; i < _sources.length; i++)
                                        _dialogChoiceRow(
                                          label: _sources[i].displayLabel,
                                          selected: i == draftSource,
                                          onTap: () => setDialogState(
                                              () => draftSource = i),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _dialogListHeader('Audio tracks'),
                              Expanded(
                                child: Container(
                                  color: _black,
                                  child: ListView(
                                    children: [
                                      for (var i = 0; i < audioTracks.length; i++)
                                        _dialogChoiceRow(
                                          label: _audioLabel(audioTracks[i], i),
                                          selected: audioTracks[i].id ==
                                              selectedAudio,
                                          onTap: () {
                                            setDialogState(() =>
                                                selectedAudio =
                                                    audioTracks[i].id);
                                            unawaited(controller
                                                ?.selectAudioTrack(
                                                    audioTracks[i].id));
                                          },
                                        ),
                                      if (audioTracks.isEmpty)
                                        _dialogChoiceRow(
                                          label: 'Default',
                                          selected: true,
                                          onTap: () {},
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _DialogButton(
                          label: 'Apply',
                          primary: true,
                          onTap: () => Navigator.pop(ctx, draftSource),
                        ),
                        const SizedBox(width: 10),
                        _DialogButton(
                          label: 'Cancel',
                          primary: false,
                          onTap: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (picked != null && picked != _sourceIndex) {
      await _switchSource(picked);
    } else {
      _scheduleHide();
    }
  }

  Widget _dialogListHeader(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child: Text(
          text,
          style: const TextStyle(
            color: _text,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
      );

  Widget _dialogChoiceRow({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.check,
                color: selected ? _text : Colors.transparent, size: 20),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _text,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A short label for an ExoPlayer audio track.
  String _audioLabel(VideoAudioTrack track, int index) {
    final parts = <String>[
      track.label ?? track.language ?? 'Audio ${index + 1}',
      if ((track.codec ?? '').isNotEmpty) track.codec!,
      if (track.channelCount != null) '${track.channelCount}ch',
    ];
    return parts.join(' · ');
  }

  Future<void> _showSubtitleOffsetDialog() async {
    _cancelHide();
    final c = _controller;
    final wasPlaying = c?.value.isPlaying ?? false;
    if (wasPlaying && c != null) {
      await c.pause();
    }
    if (!mounted) return;
    final initial = _subtitleDelayMs;
    final controller = TextEditingController(text: initial.toString());
    int draft = initial;
    final result = await showDialog<int>(
      context: context,
      barrierColor: Colors.black54,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final hint = draft > 0
              ? 'Use this if subtitles are shown $draft ms too late'
              : draft < 0
                  ? 'Use this if subtitles are shown ${-draft} ms too early'
                  : 'No subtitle delay';
          final pos = _controller?.value.position.inMilliseconds ?? 0;
          final activeIndex = _cues.indexWhere(
              (cue) => pos + draft >= cue.startMs && pos + draft < cue.endMs);
          void changeBy(int delta) {
            final next = draft + delta;
            controller.text = next.toString();
            controller.selection =
                TextSelection.collapsed(offset: controller.text.length);
            setDialogState(() => draft = next);
          }

          return Dialog(
            backgroundColor: _iconGray,
            insetPadding: const EdgeInsets.all(8),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16)),
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.82,
              child: Column(
                children: [
                  Expanded(
                    child: _cues.isEmpty
                        ? const Center(
                            child: Text(
                              'No subtitles loaded yet',
                              style: TextStyle(
                                color: _text,
                                fontSize: 18,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            itemCount: _cues.length,
                            itemBuilder: (context, i) {
                              final cue = _cues[i];
                              final active = i == activeIndex;
                              return Container(
                                color: active
                                    ? _primary.withValues(alpha: 0.25)
                                    : Colors.transparent,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                margin: const EdgeInsets.only(bottom: 2),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      cue.text,
                                      style: const TextStyle(
                                        color: _text,
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        height: 1.15,
                                      ),
                                    ),
                                    if (active)
                                      const Padding(
                                        padding: EdgeInsets.only(top: 5),
                                        child: LinearProgressIndicator(
                                          minHeight: 3,
                                          color: _text,
                                          backgroundColor: _progressUnplayed,
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Subtitle delay',
                          style: TextStyle(
                            color: _text,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          hint,
                          style: const TextStyle(
                              color: _grayText, fontSize: 12),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              onPressed: () => changeBy(-1000),
                              icon: const Icon(Icons.keyboard_double_arrow_left,
                                  color: Colors.white),
                            ),
                            IconButton(
                              onPressed: () => changeBy(-100),
                              icon: const Icon(Icons.remove, color: Colors.white),
                            ),
                            Expanded(
                              child: TextField(
                                controller: controller,
                                textAlign: TextAlign.center,
                                keyboardType: const TextInputType.numberWithOptions(
                                    signed: true),
                                style: const TextStyle(
                                    color: _text, fontSize: 17),
                                decoration: const InputDecoration(
                                  isDense: true,
                                  hintText: '1000 ms',
                                  hintStyle:
                                      TextStyle(color: _grayText, fontSize: 15),
                                ),
                                onChanged: (value) {
                                  final parsed = int.tryParse(value.trim());
                                  if (parsed != null) {
                                    setDialogState(() => draft = parsed);
                                  }
                                },
                              ),
                            ),
                            IconButton(
                              onPressed: () => changeBy(100),
                              icon: const Icon(Icons.add, color: Colors.white),
                            ),
                            IconButton(
                              onPressed: () => changeBy(1000),
                              icon: const Icon(Icons.keyboard_double_arrow_right,
                                  color: Colors.white),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: _DialogButton(
                            label: 'Apply',
                            primary: true,
                            expand: true,
                            onTap: () => Navigator.pop(ctx, draft),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _DialogButton(
                            label: 'Reset',
                            primary: false,
                            expand: true,
                            onTap: () => Navigator.pop(ctx, 0),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _DialogButton(
                            label: 'Cancel',
                            primary: false,
                            expand: true,
                            onTap: () => Navigator.pop(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    controller.dispose();
    if (!mounted) return;
    if (result != null) {
      setState(() {
        _subtitleDelayMs = result;
        final pos = _controller?.value.position.inMilliseconds ?? 0;
        _currentSubtitle = _subtitleAt(pos);
      });
    }
    final player = _controller;
    if (wasPlaying && player != null) {
      await player.play();
    }
    _scheduleHide();
  }

  // ---- build ----

  void _retry() {
    unawaited(_loadVideo(startAt: _gestureStartPositionMs ~/ 1000));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final value = controller?.value;
    final initialized = value?.isInitialized ?? false;
    final durationMs = value?.duration.inMilliseconds ?? 0;
    final positionMs = _seeking
        ? (_seekingFraction * durationMs).round()
        : value?.position.inMilliseconds ?? 0;
    final buffering = initialized && value!.isBuffering;
    final showing = _isShowing && !_locked;
    final size = value?.size ?? Size.zero;
    final resolution = size.width > 0 && size.height > 0
        ? '${size.width.round()}x${size.height.round()}'
        : '';

    return PopScope(
      canPop: !_episodesOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _episodesOpen) {
          _toggleEpisodesOverlay(false);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (initialized && controller != null)
              _buildVideo(controller, size)
            else
              const ColoredBox(color: Colors.black),
            if (_brightness < 0.99 && initialized)
              IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(
                      alpha: ((1 - _brightness) * 0.9)
                          .clamp(0.0, 0.9)
                          .toDouble()),
                ),
              ),
            if (!_loading && _error == null)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _handleTap,
                  onDoubleTapDown: (details) =>
                      _doubleTapPos = details.localPosition,
                  onDoubleTap: _handleDoubleTap,
                  onScaleStart: _handleScaleStart,
                  onScaleUpdate: _handleScaleUpdate,
                  onScaleEnd: _handleScaleEnd,
                  onLongPressStart: (_) => _startHoldSpeed(),
                  onLongPressEnd: (_) => _endHoldSpeed(),
                ),
              ),
            if (initialized &&
                !_loading &&
                _error == null &&
                !_episodesOpen)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 100),
                    opacity: showing ? 1 : 0,
                    child: const ColoredBox(color: _shadowOverlay),
                  ),
                ),
              ),
            if (_currentSubtitle.isNotEmpty &&
                _subtitleIndex > 0 &&
                !_loading &&
                _error == null)
              _buildSubtitles(showing, _locked),
            if (_seekPreview != null)
              Center(
                child: Text(
                  _seekPreview!,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.w500,
                    shadows: [
                      Shadow(color: Colors.black, blurRadius: 10),
                    ],
                  ),
                ),
              ),
            if (_flashSide != 0)
              Center(
                child: Container(
                  width: 92,
                  height: 92,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: _SkipButton(
                    label: '$_seekSeconds',
                    mirror: _flashSide < 0,
                    onTap: () {},
                  ),
                ),
              ),
            if (_holdSpeed)
              Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const Text('2x ▶▶',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold)),
                ),
              ),
            if (_indicator != _IndicatorKind.none && !_locked)
              _buildIndicator(),
            if (buffering && !_loading && _error == null)
              const Center(
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: CircularProgressIndicator(
                    color: _text,
                    strokeWidth: 3,
                  ),
                ),
              ),
            if (initialized &&
                !_loading &&
                _error == null &&
                !_episodesOpen)
              ..._buildControls(value!, resolution, positionMs, durationMs,
                  showing),
            if (_locked &&
                _lockedUiVisible &&
                !_loading &&
                _error == null &&
                !_episodesOpen)
              Positioned(
                left: 0,
                right: 0,
                bottom: 40,
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: _ControlButton(
                      icon: _locked ? Icons.lock : Icons.lock_open,
                      iconSize: 30,
                      label: 'Lock',
                      active: _locked,
                      onTap: _toggleLock,
                    ),
                  ),
                ),
              ),
            if (_hasEpisodes &&
                !_loading &&
                _error == null &&
                !_locked &&
                !_episodesOpen)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                child: Center(
                  child: AnimatedSlide(
                    duration: const Duration(milliseconds: 180),
                    offset: showing ? Offset.zero : const Offset(0.9, 0),
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 100),
                      opacity: showing ? 1 : 0,
                      child: IgnorePointer(
                        ignoring: !showing,
                        child: Material(
                          color: Colors.transparent,
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _toggleEpisodesOverlay(true),
                            child: const Padding(
                              padding: EdgeInsets.all(15),
                              child: Icon(
                                Icons.arrow_back_ios,
                                color: Colors.white,
                                size: 24,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_episodesOpen) _buildEpisodesOverlay(),
            if (_nextCountdown > 0 &&
                !_loading &&
                _error == null &&
                !_episodesOpen)
              _buildNextCountdown(),
            if (_loading || _error != null)
              _buildLoadingOrError(),
            if (_liveLoading && _error == null) _buildLiveLoadingChip(),
            if (!_liveLoading && _isLive && _error == null && !_locked)
              _buildLiveChip(),
          ],
        ),
      ),
    );
  }

  Widget _buildVideo(VideoPlayerController controller, Size size) {
    final BoxFit fit = switch (_resizeMode) {
      1 => BoxFit.fill,
      2 => BoxFit.cover,
      3 => BoxFit.fitWidth,
      _ => BoxFit.contain,
    };
    final width = size.width > 0 ? size.width : 16.0;
    final height = size.height > 0 ? size.height : 9.0;
    final content = SizedBox.expand(
      child: FittedBox(
        fit: fit,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: width,
          height: height,
          child: VideoPlayer(controller),
        ),
      ),
    );
    if (_pinchScale <= 1.0) return content;
    return ClipRect(
      child: Transform.scale(scale: _pinchScale, child: content),
    );
  }

  /// The YouTube-style "up next" card: a countdown ring, the title of what
  /// plays next, and Cancel / Play now. Auto-starts when the countdown ends.
  Widget _buildNextCountdown() {
    final total = _nextCountdownSeconds;
    final progress =
        (_nextCountdown / total).clamp(0.0, 1.0).toDouble();
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxWidth = (screenWidth - 32).clamp(220.0, 520.0).toDouble();
    final label = _nextLabel ?? 'Next';
    return Positioned(
      right: 16,
      bottom: 118 + MediaQuery.paddingOf(context).bottom,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Material(
          color: const Color(0xE6101010),
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          elevation: 6,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 38,
                  height: 38,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 2.5,
                          color: _primary,
                          backgroundColor: Colors.white24,
                        ),
                      ),
                      Text(
                        '$_nextCountdown',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$label in ${_nextCountdown}s',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _grayText,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _nextTitle ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _cancelNextCountdown(showControls: true),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white70,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 4),
                FilledButton(
                  onPressed: _playNextNow,
                  style: FilledButton.styleFrom(
                    backgroundColor: _primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Play now'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSubtitles(bool showing, bool locked) {
    final bottom = locked || !showing ? 32.0 : 118.0;
    return Positioned(
      left: 24,
      right: 24,
      bottom: bottom,
      child: IgnorePointer(
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 200),
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom,
          ),
          child: Text(
            _currentSubtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w600,
              height: 1.2,
              shadows: [
                Shadow(color: Colors.black, blurRadius: 4),
                Shadow(
                    color: Colors.black,
                    blurRadius: 4,
                    offset: Offset(-2, -2)),
                Shadow(
                    color: Colors.black,
                    blurRadius: 4,
                    offset: Offset(2, 2)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIndicator() {
    final isVolume = _indicator == _IndicatorKind.volume;
    final value = _indicatorValue;
    final Widget icon;
    if (isVolume) {
      final IconData data;
      if (value <= 0.001) {
        data = Icons.volume_off;
      } else if (value < 0.5) {
        data = Icons.volume_down;
      } else {
        data = Icons.volume_up;
      }
      icon = Icon(data, color: Colors.white, size: 30);
    } else {
      icon = Icon(
        value < 0.35
            ? Icons.brightness_low
            : value < 0.7
                ? Icons.brightness_medium
                : Icons.brightness_high,
        color: Colors.white,
        size: 30,
      );
    }
    final panel = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(height: 10),
        _VerticalBar(value: value),
      ],
    );
    return Positioned.fill(
      child: IgnorePointer(
        child: Align(
          alignment:
              isVolume ? Alignment.centerRight : Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.only(
              left: isVolume ? 0 : 40,
              right: isVolume ? 40 : 0,
            ),
            child: panel,
          ),
        ),
      ),
    );
  }

  List<Widget> _buildControls(
    VideoPlayerValue value,
    String resolution,
    int positionMs,
    int durationMs,
    bool showing,
  ) {
    final controller = _controller;
    final playing = value.isPlaying;
    final buffering = value.isBuffering;
    final children = <Widget>[];
    // Top bar: back, resolution, title.
    children.add(Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !showing,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 100),
          opacity: showing ? 1 : 0,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            transform: Matrix4.translationValues(0, showing ? 0 : -50, 0),
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 84,
                child: Stack(
                  children: [
                    Positioned(
                      left: 5,
                      top: 5,
                      child: Material(
                        color: Colors.transparent,
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Navigator.maybePop(context),
                          child: const SizedBox(
                            width: 70,
                            height: 70,
                            child: Icon(Icons.arrow_back,
                                color: Colors.white, size: 27),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(80, 20, 80, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (resolution.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 2.5),
                                child: Text(
                                  resolution,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            Text(
                              _displayTitle,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                height: 1.15,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ));

    // Center rewind/play/forward.
    if (!buffering) {
      children.add(Positioned.fill(
        child: IgnorePointer(
          ignoring: !showing,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 100),
            opacity: showing ? 1 : 0,
            child: Center(
              child: SizedBox(
                height: 100,
                child: Row(
                  children: [
                    Expanded(
                      child: Center(
                        child: _SkipButton(
                          label: '$_seekSeconds',
                          mirror: true,
                          onTap: () => _flashSeek(-1),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 100,
                      child: Center(
                        child: _PlayPauseButton(
                          paused: !playing,
                          onTap: () => unawaited(_togglePlay()),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: _SkipButton(
                          label: '$_seekSeconds',
                          mirror: false,
                          onTap: () => _flashSeek(1),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ));
    }

    // Bottom bar: seek bar + controls row.
    final showSubOffset = _subtitles.isNotEmpty || _cues.isNotEmpty;
    children.add(Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !showing,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 100),
          opacity: showing ? 1 : 0,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            transform: Matrix4.translationValues(0, showing ? 0 : 50, 0),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: 30,
                      child: Row(
                        children: [
                          const SizedBox(width: 20),
                          SizedBox(
                            width: 54,
                            child: Text(
                              _clock((positionMs / 1000).ceil()),
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: _SeekBar(
                                positionMs: positionMs,
                                durationMs: durationMs,
                                onSeekStart: () {
                                  _cancelHide();
                                  if (mounted) setState(() => _seeking = true);
                                },
                                onSeekUpdate: (fraction) {
                                  if (mounted) {
                                    setState(() =>
                                        _seekingFraction = fraction);
                                  }
                                },
                                onSeekEnd: (fraction) {
                                  if (mounted) {
                                    setState(() => _seeking = false);
                                  }
                                  _cancelNextCountdown();
                                  final c = controller;
                                  if (c != null && durationMs > 0) {
                                    _completedHandled = false;
                                    final future = c.seekTo(Duration(
                                      milliseconds:
                                          (fraction * durationMs).round(),
                                    ));
                                    unawaited(future);
                                  }
                                  _scheduleHide();
                                },
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 54,
                            child: Text(
                              _clock((durationMs / 1000).ceil()),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 20),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 60,
                      child: LayoutBuilder(
                        builder: (context, constraints) => SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                                minWidth: constraints.maxWidth),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 10),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (CastService.instance.isSupported)
                                        _ControlButton(
                                          icon: _castConnected
                                              ? Icons.cast_connected
                                              : Icons.cast,
                                          label: _castConnected
                                              ? 'Casting'
                                              : 'Cast',
                                          active: _castConnected,
                                          onTap: () =>
                                              unawaited(_showCastSheet()),
                                        ),
                                      _ControlButton(
                                        icon: _locked
                                            ? Icons.lock
                                            : Icons.lock_open,
                                        iconSize: 30,
                                        label: 'Lock',
                                        active: _locked,
                                        onTap: _toggleLock,
                                      ),
                                      _ControlButton(
                                        icon: Icons.screen_rotation,
                                        label: 'Rotate',
                                        onTap: _toggleOrientation,
                                      ),
                                      _ControlButton(
                                        icon: Icons.aspect_ratio,
                                        label: 'Resize',
                                        onTap: _cycleResize,
                                      ),
                                      _ControlButton(
                                        icon: Icons.picture_in_picture_alt,
                                        label: 'PiP',
                                        onTap: () => unawaited(_enterPip()),
                                      ),
                                      if (widget.loadSimilar != null)
                                        _ControlButton(
                                          icon: Icons.auto_awesome,
                                          label: 'Similar',
                                          onTap: () =>
                                              unawaited(_showSimilarSheet()),
                                        ),
                                      _ControlButton(
                                        icon: Icons.speed,
                                        label: _formatSpeed(_speed),
                                        onTap: () =>
                                            unawaited(_showSpeedDialog()),
                                      ),
                                      if (showSubOffset)
                                        _ControlButton(
                                          icon: Icons.subtitles_outlined,
                                          label: 'Sync subs',
                                          active: _subtitleDelayMs != 0,
                                          onTap: () => unawaited(
                                              _showSubtitleOffsetDialog()),
                                        ),
                                      _ControlButton(
                                        icon: Icons.playlist_play,
                                        label: 'Source',
                                        onTap: () =>
                                            unawaited(_showSourcesDialog()),
                                      ),
                                      _ControlButton(
                                        icon: Icons.equalizer,
                                        label: 'Tracks',
                                        onTap: () =>
                                            unawaited(_showTracksDialog()),
                                      ),
                                      if (_hasEpisodes)
                                        _ControlButton(
                                          icon: Icons.skip_next,
                                          label: 'Next episode',
                                          onTap: () => unawaited(_playEpisode(
                                              _episodeIndex + 1)),
                                        ),
                                      _ControlButton(
                                        icon: Icons.replay,
                                        label: 'Restart',
                                        onTap: () => unawaited(_restart()),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    return children;
  }

  Widget _buildEpisodesOverlay() {
    final width = math.min(350.0, MediaQuery.sizeOf(context).width * 0.85);
    return Positioned(
      right: 0,
      top: 0,
      bottom: 0,
      width: width,
      child: Material(
        color: _black,
        elevation: 12,
        child: SafeArea(
          left: false,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  child: Text(
                    'Episodes',
                    style: TextStyle(
                      color: _text,
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: EdgeInsets.zero,
                    itemCount: widget.episodes.length,
                    itemBuilder: (context, index) {
                      final episode = widget.episodes[index];
                      final active = index == _episodeIndex;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Material(
                          color: active ? _iconGray : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: active
                                ? () => _toggleEpisodesOverlay(false)
                                : () => unawaited(_playEpisode(index)),
                            child: SizedBox(
                              height: 50,
                              child: Row(
                                children: [
                                  const SizedBox(width: 5),
                                  Container(
                                    width: 25,
                                    height: 25,
                                    decoration: BoxDecoration(
                                      color: active
                                          ? _primary
                                          : const Color(0xB3000000),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      active
                                          ? Icons.play_arrow
                                          : Icons.play_arrow_outlined,
                                      color: _text,
                                      size: 16,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      episode.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: active ? _primary : _text,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (episode.subtitle.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                          left: 6, right: 8),
                                      child: Text(
                                        episode.subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: _grayText,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The "Skip loading (N)" chip CloudStream shows while more sources are
  /// still coming in: playback is already running, tapping stops the wait.
  Widget _buildLiveLoadingChip() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Material(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                onTap: _skipLiveLoading,
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _chipLabel(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The Sources dialog header: the ready count and the fetch progress.
  String _sourcesHeader() {
    final progress = _liveLoading && _liveTotal > 0
        ? ' · ${_liveDone.clamp(0, _liveTotal)}/$_liveTotal loading'
        : '';
    return 'Sources (${_sources.length}$progress)';
  }

  /// A "LIVE" badge during live streams; tapping jumps to the live edge.
  Widget _buildLiveChip() {
    return Positioned(
      top: 0,
      right: 0,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(top: 10, right: 14),
          child: Material(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              onTap: _seekToLive,
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                          color: Colors.red, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                    const Text('LIVE',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The loading chip text: sources ready, fetch progress, and the skip hint.
  String _chipLabel() {
    final ready =
        _sources.isEmpty ? 'Loading sources' : '${_sources.length} ready';
    final progress = _liveTotal > 0
        ? '${_liveDone.clamp(0, _liveTotal)}/$_liveTotal'
        : '';
    return <String>[
      ready,
      if (progress.isNotEmpty) progress,
      'skip',
    ].join(' · ');
  }

  Widget _buildLoadingOrError() {
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black,
        child: SafeArea(
          child: Stack(
            children: [
              Positioned(
                left: 5,
                top: 5,
                child: Material(
                  color: Colors.transparent,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => Navigator.maybePop(context),
                    child: const SizedBox(
                      width: 70,
                      height: 70,
                      child: Icon(Icons.arrow_back,
                          color: Colors.white, size: 27),
                    ),
                  ),
                ),
              ),
              if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: _text, fontSize: 14),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _DialogButton(
                              label: 'Retry',
                              primary: true,
                              onTap: _retry,
                            ),
                            const SizedBox(width: 10),
                            _DialogButton(
                              label: 'Cancel',
                              primary: false,
                              onTap: () => Navigator.maybePop(context),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              else
                const Center(
                  child: SizedBox(
                    width: 50,
                    height: 50,
                    child: CircularProgressIndicator(
                      color: _primary,
                      strokeWidth: 4,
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
