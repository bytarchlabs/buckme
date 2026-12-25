// Small helpers shared by the native extractors, in the spirit of
// CloudStream's utils: HTML by regular expression, URL fixing, quality from a
// label, and HLS playlist parsing.

/// One manifest entry ("1080p": "https://...").
class ManifestLink {
  const ManifestLink(this.url, this.quality);

  final String url;
  final String quality;
}

/// One HLS variant, or the media playlist itself when [quality] is null.
class PlaylistLink {
  const PlaylistLink(
    this.url,
    this.quality, {
    this.bandwidth = 0,
    this.codecs = '',
    this.audioGroup = '',
  });

  final String url;
  final int? quality;
  final int bandwidth;
  final String codecs;
  final String audioGroup;
}

/// One #EXT-X-MEDIA track (audio, subtitles, closed captions, ...).
class PlaylistMedia {
  const PlaylistMedia({
    required this.type,
    required this.groupId,
    this.name = '',
    this.language = '',
    this.defaultTrack = false,
    this.autoSelect = false,
    this.uri = '',
  });

  final String type;
  final String groupId;
  final String name;
  final String language;
  final bool defaultTrack;
  final bool autoSelect;
  final String uri;
}

/// The parsed shape of an HLS playlist.
class HlsPlaylist {
  const HlsPlaylist({
    this.variants = const [],
    this.media = const [],
    this.isMedia = false,
    this.iFramesOnly = false,
  });

  final List<PlaylistLink> variants;
  final List<PlaylistMedia> media;
  final bool isMedia;
  final bool iFramesOnly;
}

/// The first match of [pattern] in [text], or null.
RegExpMatch? firstMatch(String text, String pattern, {bool dotAll = true}) {
  final re = RegExp(pattern, dotAll: dotAll, caseSensitive: false);
  return re.firstMatch(text);
}

/// Every match of [pattern] in [text].
Iterable<RegExpMatch> allMatches(String text, String pattern,
    {bool dotAll = true}) {
  return RegExp(pattern, dotAll: dotAll, caseSensitive: false)
      .allMatches(text);
}

/// Group [group] of the first match, or null (never throws on no match).
String? group1(String text, String pattern, {int group = 1}) {
  final m = firstMatch(text, pattern);
  if (m == null) return null;
  return m.group(group);
}

/// Escapes the regex metacharacters in [value].
String _escapeRegex(String value) {
  const special = r'\^$.|?*+()[]{}';
  var out = '';
  for (var i = 0; i < value.length; i++) {
    final ch = value.substring(i, i + 1);
    if (special.contains(ch)) out = out + '\\';
    out = out + ch;
  }
  return out;
}

/// The attributes of the first [tag] tag of [html] (optionally the one whose
/// id is [id]), as raw text.
String? _tagAttrs(String html, String tag, {String? id}) {
  final tagPattern = id == null
      ? '<' + tag + r'\b([^>]*)>'
      : '<' +
          tag +
          '\\b[^>]*\\sid\\s*=\\s*["\']?' +
          _escapeRegex(id) +
          '["\']?[^>]*>';
  final m = firstMatch(html, tagPattern);
  if (m == null) return null;
  return id == null ? (m.group(1) ?? '') : m.group(0);
}

/// The value of attribute [attr] in the first [tag] tag of [html], e.g.
/// attrOf(html, 'a', 'href'). Handles double, single and no quotes.
String? attrOf(String html, String tag, String attr, {String? id}) {
  final attrs = _tagAttrs(html, tag, id: id);
  if (attrs == null) return null;
  final a = firstMatch(
      attrs,
      '\\s' +
          attr +
          '\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))');
  if (a == null) return null;
  return a.group(1) ?? a.group(2) ?? a.group(3);
}

/// The content of every <script> tag in [html].
List<String> scripts(String html) {
  return [
    for (final m in allMatches(html, r'<script\b[^>]*>(.*?)</script>'))
      if (m.group(1) != null) m.group(1)!
  ];
}

/// The text of the first <title>.
String titleOf(String html) =>
    group1(html, r'<title\b[^>]*>(.*?)</title>') ?? '';

/// The content of a <meta property="..."> (or name="...") tag.
String? metaContent(String html, String property) {
  final p = _escapeRegex(property);
  final byProperty = group1(
      html,
      '<meta\\b[^>]*\\sproperty\\s*=\\s*["\']' +
          p +
          '["\'][^>]*\\scontent\\s*=\\s*["\']([^"\']*)["\']');
  if (byProperty != null) return byProperty;
  return group1(
      html,
      '<meta\\b[^>]*\\scontent\\s*=\\s*["\']([^"\']*)["\']' +
          '[^>]*\\sproperty\\s*=\\s*["\']' +
          p +
          '["\']');
}

/// Adds an https scheme to a protocol-relative or bare url.
String httpsify(String url) {
  final clean = url.trim();
  if (clean.startsWith('http')) return clean;
  if (clean.startsWith('//')) return 'https:' + clean;
  return 'https://' + clean;
}

/// Resolves [url] against [base]: absolute stays, "//x" gets the scheme,
/// "/x" gets the host, and anything else resolves with Uri semantics.
String fixUrl(String url, String base) {
  final clean = url.replaceAll('\\/', '/').trim();
  if (clean.isEmpty) return '';
  if (clean.startsWith('http')) return clean;
  final scheme = base.startsWith('http://') ? 'http' : 'https';
  if (clean.startsWith('//')) return scheme + ':' + clean;
  final parsedBase = Uri.tryParse(base);
  if (parsedBase != null && parsedBase.hasScheme && parsedBase.host.isNotEmpty) {
    final resolved = parsedBase.resolve(clean);
    if (resolved.scheme.isNotEmpty) return resolved.toString();
  }
  final i = base.indexOf('://');
  final hostStart = i < 0 ? 0 : i + 3;
  final slash = base.indexOf('/', hostStart);
  final host = slash < 0
      ? base.substring(hostStart)
      : base.substring(hostStart, slash);
  if (clean.startsWith('/')) return scheme + '://' + host + clean;
  final cut = base.lastIndexOf('/');
  final dir = cut < hostStart ? base + '/' : base.substring(0, cut + 1);
  return dir + clean;
}

/// The height from a quality label ("1080p", "720P", "HD 480", "4K"), or
/// null.
int? qualityFromName(String? label) {
  if (label == null) return null;
  final text = label.toLowerCase().trim();
  if (text.isEmpty) return null;
  if (text.contains('4k') || text.contains('uhd')) return 2160;
  if (text.contains('2k')) return 1440;
  final raw = group1(text, r'(\d{3,4})\s*[pPiI]');
  if (raw != null) return int.tryParse(raw);
  final known = group1(
      text, r'\b(144|240|360|480|540|576|720|1080|1440|2160|4320)\b');
  if (known != null) return int.tryParse(known);
  if (text == 'fhd' || text == 'full hd' || text == 'fullhd') return 1080;
  if (text == 'hd') return 720;
  if (text == 'sd') return 480;
  return null;
}

/// A short label for [quality]: '4K', '2K', '<height>p' or ''.
String qualityLabel(int? quality) {
  if (quality == null || quality <= 0) return '';
  if (quality == 2160) return '4K';
  if (quality == 1440) return '2K';
  return '${quality}p';
}

int _qualityRank(String quality) =>
    int.tryParse(RegExp(r'\d+').firstMatch(quality)?.group(0) ?? '') ?? 0;

/// The URL entries of a JSON map of manifests, best quality first, in the
/// shape CloudStream's M3u8Manifest uses ("1080p": "https://...").
List<ManifestLink> manifestLinks(String json) {
  final entries = <ManifestLink>[];
  for (final m in allMatches(json, r'"([^"]+)"\s*:\s*"([^"]+)"')) {
    final key = m.group(1) ?? '';
    final url = m.group(2) ?? '';
    if (!url.startsWith('/') && !url.startsWith('http')) continue;
    var quality = key;
    if (quality == 'auto') {
      quality = 'Auto';
    } else if (int.tryParse(quality) != null) {
      quality = quality + 'p';
    }
    entries.add(ManifestLink(url, quality));
  }
  entries.sort(
      (a, b) => _qualityRank(b.quality).compareTo(_qualityRank(a.quality)));
  return entries;
}

/// Extracts the balanced JSON object that follows [marker] in [source], or
/// '' when there is none (e.g. YouTube's `ytInitialData` blob).
String extractJsonObject(String source, String marker) {
  final start = source.indexOf(marker);
  if (start < 0) return '';
  final open = source.indexOf('{', start);
  if (open < 0) return '';
  var depth = 0;
  var quote = '';
  var escaped = false;
  for (var i = open; i < source.length; i++) {
    final ch = source[i];
    if (quote.isNotEmpty) {
      if (escaped) {
        escaped = false;
      } else if (ch == '\\') {
        escaped = true;
      } else if (ch == quote) {
        quote = '';
      }
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      continue;
    }
    if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) return source.substring(open, i + 1);
    }
  }
  return '';
}

/// Parses HLS attribute lists (`KEY="value",KEY2=value2`).
Map<String, String> parseAttributes(String source) {
  final out = <String, String>{};
  var i = 0;
  while (i < source.length) {
    while (i < source.length &&
        (source[i] == ',' || source[i] == ' ' || source[i] == '\t')) {
      i++;
    }
    final start = i;
    while (i < source.length && source[i] != '=' && source[i] != ',') {
      i++;
    }
    if (i >= source.length || source[i] != '=') {
      while (i < source.length && source[i] != ',') {
        i++;
      }
      continue;
    }
    final key = source.substring(start, i).trim().toUpperCase();
    i++;
    final String value;
    if (i < source.length && source[i] == '"') {
      i++;
      final buf = StringBuffer();
      while (i < source.length && source[i] != '"') {
        buf.write(source[i]);
        i++;
      }
      if (i < source.length) i++;
      value = buf.toString();
    } else {
      final valueStart = i;
      while (i < source.length && source[i] != ',') {
        i++;
      }
      value = source.substring(valueStart, i).trim();
    }
    if (key.isNotEmpty) out[key] = value;
    while (i < source.length && source[i] != ',') {
      i++;
    }
  }
  return out;
}

/// Parses an HLS playlist: variants with their attributes and #EXT-X-MEDIA
/// tracks, and whether it is a media playlist or an I-frames-only trick
/// playlist.
HlsPlaylist parseHls(String text, String streamUrl) {
  if (!text.contains('#EXTM3U')) return const HlsPlaylist();
  final lines = text.split('\n');
  final variants = <PlaylistLink>[];
  final media = <PlaylistMedia>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.startsWith('#EXT-X-STREAM-INF:')) {
      final attrs =
          parseAttributes(line.substring('#EXT-X-STREAM-INF:'.length));
      int? height;
      final resolution = attrs['RESOLUTION'] ?? '';
      final resMatch = RegExp(r'\d+x(\d+)').firstMatch(resolution);
      if (resMatch != null) height = int.tryParse(resMatch.group(1) ?? '');
      final bandwidth = int.tryParse(attrs['BANDWIDTH'] ?? '') ?? 0;
      final codecs = attrs['CODECS'] ?? '';
      final audioGroup = attrs['AUDIO'] ?? '';
      for (var j = i + 1; j < lines.length; j++) {
        final next = lines[j].trim();
        if (next.isEmpty) continue;
        if (next.startsWith('#')) break;
        variants.add(PlaylistLink(
          fixUrl(next, streamUrl),
          height,
          bandwidth: bandwidth,
          codecs: codecs,
          audioGroup: audioGroup,
        ));
        i = j;
        break;
      }
      continue;
    }
    if (line.startsWith('#EXT-X-MEDIA:')) {
      final attrs = parseAttributes(line.substring('#EXT-X-MEDIA:'.length));
      final uri = attrs['URI'] ?? '';
      media.add(PlaylistMedia(
        type: (attrs['TYPE'] ?? '').toUpperCase(),
        groupId: attrs['GROUP-ID'] ?? '',
        name: attrs['NAME'] ?? '',
        language: attrs['LANGUAGE'] ?? '',
        defaultTrack: attrs['DEFAULT'] == 'YES',
        autoSelect: attrs['AUTOSELECT'] == 'YES',
        uri: uri.isEmpty ? '' : fixUrl(uri, streamUrl),
      ));
    }
  }
  final iFramesOnly = text.contains('#EXT-X-I-FRAMES-ONLY');
  final isMedia = variants.isEmpty && text.contains('#EXTINF');
  return HlsPlaylist(
    variants: variants,
    media: media,
    isMedia: isMedia,
    iFramesOnly: iFramesOnly,
  );
}

/// Parses an HLS playlist: a master playlist yields one entry per variant
/// (with its height), a media playlist yields itself, and an I-frames-only
/// trick playlist yields nothing.
List<PlaylistLink> parseM3u8(String text, String streamUrl) {
  final playlist = parseHls(text, streamUrl);
  if (playlist.iFramesOnly) return const [];
  if (playlist.variants.isNotEmpty) return playlist.variants;
  if (playlist.isMedia) return [PlaylistLink(streamUrl, null)];
  return const [];
}
