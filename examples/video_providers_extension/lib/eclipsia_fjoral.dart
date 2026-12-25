// GramCinema, ported from the Eclipsia CloudStream source `fjoral.js`.
//
// Searches the HashHackers media index for the TMDB title (with a season/
// episode suffix for TV), resolves each matching file into a direct link and
// keeps the allowed qualities, best first.
//
// The original needs a Cinema TV token from its settings. BuckMe has no
// settings store, so the token stays empty and the provider answers nothing
// until a deployment supplies one.

import 'dart:math' as math;

import 'eclipsia_framework.dart';

class FjoralSource extends ESiteSource {
  @override
  String get id => 'fjoral';

  @override
  String get name => 'GramCinema';

  @override
  String get siteUrl => 'https://bollywood.eu.org';

  static const String _base = 'https://bollywood.eu.org/';
  static const String _hhApi = 'https://tga-hd.api.hashhackers.com';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  /// The token the original reads from `SCRAPER_SETTINGS.cinemaTvToken`.
  static const String _cinemaTvToken = '';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }
        if (_cinemaTvToken.isEmpty ||
            !RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
          return const <EStream>[];
        }

        final details = await eTmdb(
            '/${query.isTv ? 'tv' : 'movie'}/${query.tmdbId}');
        final title =
            query.isTv ? es(details['name']) : es(details['title']);
        if (title.isEmpty) return const <EStream>[];
        final date = es(details['release_date']).isNotEmpty
            ? es(details['release_date'])
            : es(details['first_air_date']);
        var text = _trim('$title ${_slice(date, 0, 4)}');

        final headers = <String, String>{
          'User-Agent':
              'Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) '
                  'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0.1 '
                  'Mobile/15E148 Safari/604.1',
          'Accept': '*/*',
          'Authorization': 'Bearer $_cinemaTvToken',
          'Origin': 'https://bollywood.eu.org',
          'Referer': _base,
        };
        if (query.isTv) {
          text += ' S${_pad(query.season)}E${_pad(query.episode)}';
        }

        final found = await eFetchJson(
            '$_hhApi/mix_media_files/search?q=${Uri.encodeComponent(text)}&page=1',
            headers: headers);
        var files = eMapList(eMap(found)['files']);
        if (files.isEmpty) return const <EStream>[];
        files = files
            .where((file) => RegExp(r'\.(mkv|mp4)$', caseSensitive: false)
                .hasMatch(_trim(file['file_name'])))
            .toList();
        if (files.length > 6) files = files.sublist(0, 6);

        final lists =
            await eRunAll<List<EStream>>(files, (file) => _resolveFile(eMap(file), headers));
        final all = <EStream>[];
        for (final list in lists) {
          if (list != null) all.addAll(list);
        }
        return _select(all);
      });

  Future<List<EStream>?> _resolveFile(
      Map<String, dynamic> file, Map<String, String> headers) async {
    final data = await eFetchJson(
        '$_hhApi/genLink?type=mix_media&id=${file['id']}',
        headers: headers);
    final resolved = eMap(data);
    final url = resolved['url'];
    if (!eTruthy(resolved['success']) ||
        url is! String ||
        !RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      return const <EStream>[];
    }
    return <EStream>[
      _toStream(
          es(file['file_name']), url, _formatSize(eInt(file['file_size'])))
    ];
  }

  static EStream _toStream(
      String filename, String url, String sizeLabel) {
    final decoded = url.replaceAllMapped(
        RegExp(r'%([0-9a-f]{2})', caseSensitive: false),
        (match) => String.fromCharCode(
            int.tryParse(match.group(1) ?? '', radix: 16) ?? 0));
    final text = eLower('$filename $decoded');
    final quality = _qualityOf(text);
    final title = _joinParts(<String>['GramCinema', quality, sizeLabel], ' • ');
    return EStream(
      url: url.replaceAll(' ', '%20'),
      label: title,
      quality: quality.toLowerCase(),
      headers: <String, String>{
        'User-Agent': _userAgent,
        'Referer': _base,
      },
    );
  }

  /// Qualities allowed by the original's default toggles: 2160p and 1080p on,
  /// 720p off. Best quality first, duplicate urls dropped.
  static List<EStream> _select(List<EStream> streams) {
    const allow2160 = true;
    const allow1080 = true;
    const allow720 = false;

    final kept = <EStream>[];
    for (final stream in streams) {
      if (stream.quality == '2160p' && !allow2160) continue;
      if (stream.quality == '1080p' && !allow1080) continue;
      if (stream.quality == '720p' && !allow720) continue;
      kept.add(stream);
    }

    final indexed = <MapEntry<int, EStream>>[
      for (var i = 0; i < kept.length; i++) MapEntry(i, kept[i])
    ];
    indexed.sort((a, b) {
      final byWeight = _weightOf(b.value.quality)
          .compareTo(_weightOf(a.value.quality));
      if (byWeight != 0) return byWeight;
      return a.key.compareTo(b.key);
    });

    final seen = <String>{};
    final out = <EStream>[];
    for (final entry in indexed) {
      final stream = entry.value;
      if (stream.url.isEmpty || !seen.add(stream.url)) continue;
      out.add(stream);
    }
    return out;
  }

  static int _weightOf(String quality) {
    if (quality == '2160p' || quality == '4k') return 4;
    if (quality == '1080p') return 3;
    if (quality == '720p') return 2;
    return 1;
  }

  static String _qualityOf(String text) {
    if (RegExp(r'2160p|4k|uhd', caseSensitive: false).hasMatch(text)) {
      return '2160P';
    }
    if (RegExp(r'1080p', caseSensitive: false).hasMatch(text)) return '1080P';
    if (RegExp(r'720p', caseSensitive: false).hasMatch(text)) return '720P';
    if (RegExp(r'480p', caseSensitive: false).hasMatch(text)) return '480P';
    return '1080P';
  }

  static String _formatSize(int bytes) {
    const units = <String>['Bytes', 'KB', 'MB', 'GB', 'TB'];
    if (bytes == 0) return '';
    final exp = (math.log(bytes) / math.log(1024)).floor();
    final value = double.parse(
        (bytes / math.pow(1024, exp)).toStringAsFixed(2));
    final text = value == value.roundToDouble() && value.isFinite
        ? value.toInt().toString()
        : value.toString();
    final unitIndex = exp < 0
        ? 0
        : exp >= units.length
            ? units.length - 1
            : exp;
    return '$text ${units[unitIndex]}';
  }

  static String _joinParts(List<String> parts, String separator) {
    final kept = <String>[];
    for (final part in parts) {
      if (part.isNotEmpty) kept.add(part);
    }
    return kept.join(separator);
  }

  static String _trim(String text) => text.replaceAll(
      RegExp(r'^\s+|\s+$'), '');

  static String _pad(int value) {
    final text = value.toString();
    return text.length < 2 ? '0$text' : text;
  }

  static String _slice(String text, int start, int end) =>
      start >= text.length ? '' : text.substring(start, math.min(end, text.length));
}
