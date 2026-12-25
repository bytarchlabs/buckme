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
  const PlaylistLink(this.url, this.quality);

  final String url;
  final int? quality;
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

/// Resolves [url] against [base]: absolute stays, "//x" gets the scheme,
/// "/x" gets the host, "x" gets the base's folder.
String fixUrl(String url, String base) {
  final clean = url.replaceAll('\\/', '/').trim();
  if (clean.startsWith('http')) return clean;
  final scheme = base.startsWith('http://') ? 'http' : 'https';
  if (clean.startsWith('//')) return scheme + ':' + clean;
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

/// The height from a quality label ("1080p", "720P", "HD 480"), or null.
int? qualityFromName(String? label) {
  if (label == null) return null;
  final raw = group1(label, r'(\d{3,4})\s*[pPiI]');
  return raw == null ? null : int.tryParse(raw);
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

/// Parses an HLS playlist: a master playlist yields one entry per variant
/// (with its height), a media playlist yields itself.
List<PlaylistLink> parseM3u8(String text, String streamUrl) {
  if (!text.contains('#EXTM3U')) return const [];
  final lines = text.split('\n');
  final variants = <PlaylistLink>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
    final raw = group1(line, r'RESOLUTION=\d+x(\d+)');
    final height = raw == null ? null : int.tryParse(raw);
    for (var j = i + 1; j < lines.length; j++) {
      final next = lines[j].trim();
      if (next.isEmpty) continue;
      if (next.startsWith('#')) break;
      variants.add(PlaylistLink(fixUrl(next, streamUrl), height));
      i = j;
      break;
    }
  }
  if (variants.isNotEmpty) return variants;
  // A media playlist (segments): it plays as is.
  if (text.contains('#EXTINF')) return [PlaylistLink(streamUrl, null)];
  return const [];
}
