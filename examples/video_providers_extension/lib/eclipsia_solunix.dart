// VegaMovies (hicine), ported from the Eclipsia CloudStream source
// `solunix.js`.
//
// Resolves a TMDB title to the matching hicine.biz catalogue entry, collects
// the per-host download slots and turns every option into a direct https url.

import 'dart:convert';

import 'eclipsia_framework.dart';

/// Stable sort: ties keep their original order (JS Array.sort is stable in
/// the engines the providers run on).
List<T> _sorted<T>(List<T> list, int Function(T a, T b) compare) {
  final indexed = <MapEntry<int, T>>[
    for (var i = 0; i < list.length; i++) MapEntry(i, list[i])
  ];
  indexed.sort((a, b) {
    final diff = compare(a.value, b.value);
    return diff != 0 ? diff : a.key - b.key;
  });
  return [for (final entry in indexed) entry.value];
}

/// Mutable counter shared by the stream builders (the JS closure's
/// `count1080p`).
class _Counter {
  int value = 0;
}

class SolunixSource extends ESiteSource {
  @override
  String get id => 'solunix';

  @override
  String get name => 'Solunix.';

  @override
  String get siteUrl => 'https://hicine.biz';

  static const String _apiBase = 'https://hicine.biz';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  static const List<String> _languageWords = <String>[
    'hindi', 'punjabi', 'urdu', 'tamil', 'telugu', 'marathi', 'kannada',
    'malayalam', 'bengali', 'gujarati', 'english', 'korean', 'japanese',
    'chinese', 'spanish', 'arabic',
  ];

  @override
  Future<List<EStream>> streams(EQuery q) => guard(() async {
        if (!RegExp(r'^\d+$').hasMatch(q.tmdbId)) return const <EStream>[];
        if (q.mediaType != 'movie' && q.mediaType != 'tv') {
          return const <EStream>[];
        }
        if (q.isTv && (q.season < 1 || q.episode < 1)) {
          return const <EStream>[];
        }
        final info = await _tmdbInfo(q.tmdbId, q.mediaType);
        if (info == null || es(info['title']).isEmpty) {
          return const <EStream>[];
        }
        return _hicineStreams(info, q);
      });

  // ---- http ----

  /// The providers' `fetchJson`: only object payloads (`{...`) are parsed.
  static Future<dynamic> _fetchJson(String url,
      {Map<String, String>? headers}) async {
    final text = await eFetch(url, headers: headers);
    if (text.isEmpty) return null;
    final trimmed = text.replaceFirst(RegExp(r'^\s+'), '');
    if (!trimmed.startsWith('{')) return null;
    try {
      return jsonDecode(trimmed);
    } catch (_) {
      return null;
    }
  }

  static Future<dynamic> _hiFetchJson(String path) => _fetchJson(
        _apiBase + path,
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Accept': 'application/json, text/plain, */*',
          'Referer': '$_apiBase/',
        },
      );

  static Future<Map<String, dynamic>?> _tmdbInfo(String id, String type) async {
    final kind = type == 'tv' ? 'tv' : 'movie';
    final data = await _fetchJson(
        '$_tmdbApi/$kind/$id?api_key=$kTmdbKey&append_to_response=external_ids');
    if (data == null) return null;
    final d = eMap(data);
    final external = eMap(d['external_ids']);
    final imdb =
        es(d['imdb_id']).isNotEmpty ? d['imdb_id'] : external['imdb_id'];
    final date = es(d['first_air_date']).isNotEmpty
        ? es(d['first_air_date'])
        : es(d['release_date']);
    return <String, dynamic>{
      'title': kind == 'tv' ? es(d['name']) : es(d['title']),
      'originalTitle':
          kind == 'tv' ? es(d['original_name']) : es(d['original_title']),
      'year': date.split('-').first,
      'imdb': imdb,
    };
  }

  // ---- labels ----

  static String _languageOf(String t) {
    if (RegExp(r'dual|hindi\-eng|eng\-hin', caseSensitive: false)
        .hasMatch(t)) {
      return 'English \u2022 Hindi';
    }
    final parts = <String>[];
    if (RegExp(r'english|eng', caseSensitive: false).hasMatch(t)) {
      parts.add('English');
    }
    if (RegExp(r'hindi|hin', caseSensitive: false).hasMatch(t)) {
      parts.add('Hindi');
    }
    return parts.isEmpty ? 'English' : parts.join(' \u2022 ');
  }

  static String _audioOf(String t) {
    var audio = 'AAC';
    final am = RegExp(
            r'(TrueHD\s*7\.1|DDP\s*7\.1|DDP\s*5\.1|DD\s*5\.1|5\.1|AAC)',
            caseSensitive: false)
        .firstMatch(t);
    if (am != null) {
      audio = am.group(1)!.toUpperCase().replaceAll(RegExp(r'\s+'), '');
      if (audio == '5.1') audio = 'DDP5.1';
      if (audio.contains('TRUEHD')) audio = 'TrueHD 7.1';
    } else if (RegExp(r'dolby\s*digital|dd', caseSensitive: false)
        .hasMatch(t)) {
      audio = 'Dolby Digital';
    }
    if (RegExp(r'atmos', caseSensitive: false).hasMatch(t)) {
      audio += ' \u2022 Atmos';
    }
    return audio;
  }

  /// The zero-width prefix that sorts high-quality entries first in the host
  /// UI (the JS `getSortTag`).
  static String _sortTag(int rank) {
    final clamped = rank < 0 ? 0 : (rank > 4 ? 4 : rank);
    final inv = 4 - clamped;
    var bin = inv.toRadixString(2);
    while (bin.length < 20) {
      bin = '0$bin';
    }
    return bin.split('').map((b) => b == '1' ? '\uFEFF' : '\u200B').join();
  }

  /// One entry: the display fields plus the stream itself.
  static Map<String, dynamic>? _makeStream(
    String title,
    String url,
    String nq,
    Map<String, String>? headers,
    String serverLabel,
    _Counter counter,
  ) {
    if (url.isEmpty || !url.startsWith('https://')) return null;
    if (nq == '1080p' && counter.value >= 4) return null;

    final t = title
        .replaceAll(RegExp(r'[\n\t]+'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    final sizeMatch = RegExp(r'\[\s*(\d+(?:\.\d+)?\s*[MG]B)\s*\]',
            caseSensitive: false)
        .firstMatch(t);
    final sizeStr = sizeMatch == null ? null : sizeMatch.group(1)!.trim();
    var src = 'WEB-DL';
    if (RegExp(r'bluray|blu\-ray|bdrip', caseSensitive: false).hasMatch(t)) {
      src = 'Blu-ray';
    } else if (RegExp(r'hdrip|webrip', caseSensitive: false).hasMatch(t)) {
      src = 'WEBRip';
    }
    final imax = RegExp(r'imax', caseSensitive: false).hasMatch(t)
        ? ' \u2022 IMAX'
        : '';
    String range;
    if (RegExp(r'dolby\s*vision|dovi', caseSensitive: false).hasMatch(t)) {
      range = 'Dolby Vision';
    } else if (RegExp(r'hdr10\+', caseSensitive: false).hasMatch(t)) {
      range = 'HDR10+';
    } else if (RegExp(r'hdr10', caseSensitive: false).hasMatch(t)) {
      range = 'HDR10';
    } else if (RegExp(r'hdr', caseSensitive: false).hasMatch(t)) {
      range = 'HDR';
    } else if (RegExp(r'10\s*\-?bit', caseSensitive: false).hasMatch(t)) {
      range = '10-Bit';
    } else if (RegExp(r'sdr', caseSensitive: false).hasMatch(t)) {
      range = 'SDR';
    } else {
      range = '';
    }
    var codec = 'H.264';
    if (RegExp(r'hevc|x265|h\.?265', caseSensitive: false).hasMatch(t)) {
      codec = 'H.265';
    } else if (RegExp(r'av1', caseSensitive: false).hasMatch(t)) {
      codec = 'AV1';
    }
    final audio = _audioOf(t);
    final langs = _languageOf(t);
    final label = serverLabel;

    if (nq == '1080p') counter.value++;

    final sortTag = _sortTag(nq == '2160p' ? 4 : 2);
    final shortLabel = 'VegaMovies \u2022 ${nq.toUpperCase()}$imax'
        '${label.isNotEmpty ? ' \u2022 $label' : ''}';
    final detailLine1 = '$langs${sizeStr != null ? ' \u2022 $sizeStr' : ''}';
    final detailLine2 = '$src \u2022 $audio'
        '${range.isNotEmpty ? ' \u2022 $range' : ''} \u2022 $codec';

    return <String, dynamic>{
      'host': label.isNotEmpty ? label : shortLabel,
      'size': sizeStr == null
          ? ''
          : sizeStr.replaceAll(RegExp(r'\s+'), '').toUpperCase(),
      'lang': langs,
      'stream': EStream(
        url: url,
        label: '$sortTag$shortLabel',
        quality: '$nq \u2022 $detailLine1\n$detailLine2',
        headers: headers ?? const <String, String>{},
      ),
    };
  }

  // ---- hicine api ----

  static String _hiQuality(String text) {
    var m = RegExp(r'\b(2160p|1440p|1080p|720p|480p|360p)\b',
            caseSensitive: false)
        .firstMatch(text);
    m ??= RegExp(r'\b4k\b', caseSensitive: false).firstMatch(text);
    if (m == null) return '';
    final q = m.group(1) != null ? m.group(1)!.toLowerCase() : '4k';
    return q == '4k' ? '2160p' : q;
  }

  static bool _hiAllowedQ(String q) => q == '2160p' || q == '1080p';

  static String _hiSize(String text) {
    final m = RegExp(r'(\d+(?:\.\d+)?)\s*(GB|MB)', caseSensitive: false)
        .firstMatch(text);
    if (m == null) return '';
    return m.group(1)! + m.group(2)!.toUpperCase();
  }

  static String _hiLang(String text) {
    final s = text.toLowerCase();
    return _languageWords.where((l) => s.contains(l)).join('-');
  }

  static int _hiLangTier(String lang) {
    if (lang.isEmpty) return 3;
    if (lang.contains('hindi')) return 0;
    if (lang.contains('punjabi') || lang.contains('urdu')) return 1;
    if (lang.contains('english')) return 4;
    return 2;
  }

  static int _hiOptionRank(String id) {
    final i = <String>['pixel', 'fsl2', 'fsl', 'server1', 'gdirect'].indexOf(id);
    return i < 0 ? 5 : i;
  }

  static int _hiHostRank(String id) {
    final i = <String>['vcloud', 'gdirect', 'vdrive'].indexOf(id);
    return i < 0 ? 3 : i;
  }

  static String _hiNorm(Object? value) => es(value)
      .toLowerCase()
      .replaceAll('&', 'and')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static String _hiGroupQuality(Map<String, dynamic> g) =>
      _hiQuality('${es(g['quality'])} ${es(g['head'])}');

  static Future<List<Map<String, dynamic>>> _hiSearch(String query) async {
    final d = await _hiFetchJson(
        '/hapi/search?q=${Uri.encodeComponent(query)}&page=1');
    if (d != null && eMap(d)['items'] is List) {
      return eMapList(eMap(d)['items']);
    }
    return const <Map<String, dynamic>>[];
  }

  static Future<Map<String, dynamic>?> _hiFindId(
      Map<String, dynamic> info, String type) async {
    final wantSeries = type == 'tv';
    final rawQueries = <String>[
      es(info['title']),
      es(info['originalTitle']),
      es(info['title']).replaceAll(RegExp(r'[:\-\u2013\u2014]+'), ' '),
    ];
    final queries = <String>[];
    for (final raw in rawQueries) {
      final q = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (q.isNotEmpty && !queries.contains(q)) queries.add(q);
    }
    if (queries.isEmpty) return null;

    final lists = await eRunAll<List<Map<String, dynamic>>>(
        queries, (raw) => _hiSearch(es(raw)));
    final names = <String>[
      _hiNorm(info['title']),
      _hiNorm(info['originalTitle']),
    ].where((n) => n.isNotEmpty).toList();
    final year = eInt(info['year']);
    final seen = <String>{};
    var candidates = <Map<String, dynamic>>[];

    for (final list in lists) {
      for (final rawCard in list ?? const <Map<String, dynamic>>[]) {
        final card = eMap(rawCard);
        if (!eTruthy(card['id']) || !eTruthy(card['title'])) continue;
        final cardId = es(card['id']);
        if (!seen.add(cardId)) continue;
        if ((es(card['kind']) == 'series') != wantSeries) continue;
        final t = _hiNorm(card['title']);
        if (t.isEmpty) continue;
        final exact = names.contains(t);
        var partial = false;
        if (!exact) {
          for (final n in names) {
            if (n.length >= 3 &&
                t.length >= 3 &&
                (t.contains(n) || n.contains(t))) {
              partial = true;
              break;
            }
          }
        }
        if (!exact && !partial) continue;
        final diff = (year > 0 && eTruthy(card['year']))
            ? (eInt(card['year']) - year).abs()
            : 0;
        if (diff > 1 && !(wantSeries && exact)) continue;
        candidates
            .add(<String, dynamic>{'id': card['id'], 'score': (exact ? 0 : 10) + diff});
      }
    }
    if (candidates.isEmpty) return null;
    candidates = _sorted(candidates, (x, y) => eInt(x['score']) - eInt(y['score']));

    final replies = await eRunAll<dynamic>(
        candidates.take(3).toList(),
        (c) => _hiFetchJson(
            '/hapi/t?c=${Uri.encodeComponent(es(eMap(c)['id']))}'));
    final details = <Map<String, dynamic>>[];
    for (final reply in replies) {
      final d = eMap(reply);
      if (d.isNotEmpty && es(d['title']).isNotEmpty) details.add(d);
    }
    if (details.isEmpty) return null;
    final imdb = es(info['imdb']);
    if (imdb.isNotEmpty) {
      for (final d in details) {
        if (es(d['imdb']).isNotEmpty && es(d['imdb']) == imdb) return d;
      }
    }
    return details[0];
  }

  static Future<List<Map<String, dynamic>>> _hiDlOptions(String key) async {
    final d = await _hiFetchJson('/hapi/dl?k=${Uri.encodeComponent(key)}');
    if (d != null && eMap(d)['options'] is List) {
      return eMapList(eMap(d)['options']);
    }
    return const <Map<String, dynamic>>[];
  }

  static Future<List<Map<String, dynamic>>> _hiCollectSlots(
      List<Map<String, dynamic>> groups, int? ep) async {
    final perGroup =
        await eRunAll<List<Map<String, dynamic>>>(groups, (rawGroup) async {
      final group = eMap(rawGroup);
      final d = await _hiFetchJson(
          '/hapi/g?k=${Uri.encodeComponent(es(group['k']))}');
      final items = (d != null && eMap(d)['items'] is List)
          ? eMap(d)['items'] as List
          : const <dynamic>[];
      List<dynamic> scoped;
      if (ep != null) {
        final exact = items
            .where((i) =>
                eMap(i)['ep'] != null && eInt(eMap(i)['ep']) == ep)
            .toList();
        scoped = exact.isNotEmpty
            ? exact
            : items.where((i) => eMap(i)['ep'] == null).toList();
      } else {
        final noEp = items.where((i) => eMap(i)['ep'] == null).toList();
        scoped = noEp.isNotEmpty ? noEp : items.take(1).toList();
      }
      if (scoped.isEmpty) return <Map<String, dynamic>>[];
      final item = eMap(scoped[0]);

      final seenHosts = <String>{};
      final uniqueHosts = <Map<String, dynamic>>[];
      for (final rawHost in eList(item['hosts'])) {
        final host = eMap(rawHost);
        if (host.isEmpty) continue;
        final hostId = es(host['id']);
        if (!seenHosts.add(hostId)) continue;
        uniqueHosts.add(host);
      }
      final hosts = _sorted(
              uniqueHosts,
              (a, b) =>
                  _hiHostRank(es(a['id'])) - _hiHostRank(es(b['id'])))
          .take(3)
          .where((h) => eTruthy(h['k']))
          .toList();

      final slots =
          await eRunAll<Map<String, dynamic>>(hosts, (rawHost) async {
        final host = eMap(rawHost);
        final list = await _hiDlOptions(es(host['k']));
        final options = list
            .where((o) =>
                !const <String>[
                  'transferit',
                  'buzzheavier',
                  'vikingfile',
                  'gofile',
                  'ten',
                ].contains(es(o['id'])) &&
                (eTruthy(o['k']) || eTruthy(o['ks'])))
            .toList();
        if (options.isEmpty) return null;
        return <String, dynamic>{
          'group': group,
          'hostKey': host['k'],
          'options': options,
        };
      });
      return slots.whereType<Map<String, dynamic>>().toList();
    });

    final out = <Map<String, dynamic>>[];
    for (final list in perGroup) {
      if (list != null) out.addAll(list);
    }
    return out;
  }

  static Future<String?> _hiGoUrl(String key) async {
    final d = await _hiFetchJson(
        '/hapi/go?k=${Uri.encodeComponent(key)}&m=u');
    final dm = eMap(d);
    final url = es(dm['url']);
    return dm['url'] is String && url.startsWith('http') ? url : null;
  }

  static Future<String?> _hiResolveOption(Map<String, dynamic> option) async {
    final short = eTruthy(option['ks']) ? es(option['ks']) : '';
    final long = eTruthy(option['k']) ? es(option['k']) : '';
    if (short.isNotEmpty) {
      final u = await _hiGoUrl(short);
      if (u != null) return u;
    }
    if (long.isNotEmpty && long != short) return _hiGoUrl(long);
    return null;
  }

  static String? _hiPixelDirect(String pageUrl) {
    var base = pageUrl.split('?').first.split('#').first;
    base = base.replaceFirst(RegExp(r'/+$'), '');
    final parts = base.split('/');
    final id = parts.isEmpty ? '' : parts.last;
    if (id.isEmpty || id.length < 5 || id.length > 15) return null;
    return 'https://pixeldrain.dev/api/file/$id';
  }

  static Map<String, dynamic>? _hiBuild(Map<String, dynamic> option,
      String url, Map<String, dynamic> group, _Counter counter) {
    var finalUrl = url;
    final optionId = es(option['id']);
    if (optionId == 'pixel' || url.contains('pixeldrain.dev/u/')) {
      final direct = _hiPixelDirect(url);
      if (direct == null) return null;
      finalUrl = direct;
    } else if (RegExp(r'transfer\.it|bzzhr\.co|buzzheavier|vikingfile|gofile\.io',
            caseSensitive: false)
        .hasMatch(url)) {
      return null;
    }
    final q = _hiGroupQuality(group);
    final size = _hiSize('${es(group['size'])} ${es(group['head'])}');
    final t = <String>[
      es(group['head']),
      q,
      size.isEmpty ? '' : '[$size]',
    ].where((part) => part.isNotEmpty).join(' ');
    const serverNames = <String, String>{
      'fsl': 'FSL',
      'fsl2': 'FSLv2',
      'pixel': 'PixelDrain',
      'gdirect': 'G-Direct',
      'server1': 'Server 1',
    };
    final label = serverNames[optionId] ??
        (es(option['name']).isNotEmpty
            ? es(option['name'])
            : (optionId.isNotEmpty ? optionId : ''));
    return _makeStream(
        t, finalUrl, q, <String, String>{'User-Agent': _userAgent}, label, counter);
  }

  static Future<List<Map<String, dynamic>>> _hiResolveAll(
      List<Map<String, dynamic>> slots, _Counter counter) async {
    final targets = <Map<String, dynamic>>[];
    for (final slot in slots) {
      final group = slot['group'] as Map<String, dynamic>;
      for (final option in eMapList(slot['options'])) {
        targets.add(<String, dynamic>{
          'slot': slot,
          'option': option,
          'q': _hiGroupQuality(group),
          'tier': _hiLangTier(_hiLang(es(group['head']))),
        });
      }
    }
    const qRank = <String, int>{'2160p': 5, '1080p': 3};
    final ordered = _sorted(targets, (a, b) {
      final optionA = a['option'] as Map<String, dynamic>;
      final optionB = b['option'] as Map<String, dynamic>;
      final byOption =
          _hiOptionRank(es(optionA['id'])) - _hiOptionRank(es(optionB['id']));
      if (byOption != 0) return byOption;
      final byTier = eInt(a['tier']) - eInt(b['tier']);
      if (byTier != 0) return byTier;
      return (qRank[es(b['q'])] ?? 0) - (qRank[es(a['q'])] ?? 0);
    });

    final entries = <Map<String, dynamic>>[];
    final failed = <Map<String, dynamic>>[];
    var deadStreak = 0;
    var misses = 0;

    Future<void> firstPass(int i) async {
      // The desktop/mobile engine stops after a run of dead options.
      if (i >= ordered.length || deadStreak >= 8) return;
      final t = ordered[i];
      final q = es(t['q']);
      if (q == '1080p' && counter.value >= 4) return firstPass(i + 1);
      final option = t['option'] as Map<String, dynamic>;
      final url = await _hiResolveOption(option);
      if (url == null) {
        failed.add(<String, dynamic>{'slot': t['slot'], 'option': option});
        deadStreak++;
        return firstPass(i + 1);
      }
      deadStreak = 0;
      final stream =
          _hiBuild(option, url, t['slot']['group'] as Map<String, dynamic>, counter);
      if (stream != null) entries.add(stream);
      return firstPass(i + 1);
    }

    Future<void> retryOptions(List<Map<String, dynamic>> fresh, int j,
        String q, Map<String, dynamic> group) async {
      if (j >= fresh.length) return;
      if (q == '1080p' && counter.value >= 4) return;
      final url = await _hiResolveOption(fresh[j]);
      if (url == null) {
        misses++;
      } else {
        misses = 0;
        final stream = _hiBuild(fresh[j], url, group, counter);
        if (stream != null) entries.add(stream);
      }
      return retryOptions(fresh, j + 1, q, group);
    }

    Future<void> retrySlots(List<Map<String, dynamic>> wantedSlots,
        List<List<String>> wantedIds, int si) async {
      if (si >= wantedSlots.length || misses >= 3) return;
      final slot = wantedSlots[si];
      final ids = wantedIds[si];
      final q = _hiGroupQuality(slot['group'] as Map<String, dynamic>);
      final list = await _hiDlOptions(es(slot['hostKey']));
      final fresh = list.where((o) => ids.contains(es(o['id']))).toList();
      await retryOptions(fresh, 0, q, slot['group'] as Map<String, dynamic>);
      return retrySlots(wantedSlots, wantedIds, si + 1);
    }

    await firstPass(0);
    if (failed.isEmpty) {
      return entries;
    }
    final wantedSlots = <Map<String, dynamic>>[];
    final wantedIds = <List<String>>[];
    for (final f in failed) {
      final slot = f['slot'] as Map<String, dynamic>;
      var idx = wantedSlots.indexOf(slot);
      if (idx < 0) {
        wantedSlots.add(slot);
        wantedIds.add(<String>[]);
        idx = wantedSlots.length - 1;
      }
      wantedIds[idx].add(es((f['option'] as Map<String, dynamic>)['id']));
    }
    await retrySlots(wantedSlots, wantedIds, 0);
    return entries;
  }

  static List<Map<String, dynamic>> _dedupe(
      List<Map<String, dynamic>> entries) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final e in entries) {
      final stream = e['stream'];
      final url = stream is EStream ? stream.url : '';
      if (url.isEmpty || !seen.add(url)) continue;
      out.add(e);
    }
    return out;
  }

  static List<Map<String, dynamic>> _dedupeBySize(
      List<Map<String, dynamic>> entries) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final e in entries) {
      if (eTruthy(e['size'])) {
        final key = '${es(e['host'])}|${es(e['size'])}';
        if (!seen.add(key)) continue;
      }
      out.add(e);
    }
    return out;
  }

  static Future<List<EStream>> _hicineStreams(
      Map<String, dynamic> info, EQuery query) async {
    final detail = await _hiFindId(info, query.mediaType);
    if (detail == null) return const <EStream>[];

    final all = eMapList(detail['groups'])
        .where((g) => eTruthy(g['k']))
        .toList();
    List<Map<String, dynamic>> groups;
    if (query.mediaType == 'tv') {
      groups = all
          .where((g) => g['season'] != null && eInt(g['season']) == query.season)
          .toList();
      if (groups.isEmpty && !all.any((g) => g['season'] != null)) {
        groups = all;
      }
    } else {
      groups = all.where((g) => g['season'] == null).toList();
      if (groups.isEmpty) groups = all;
    }
    groups = groups.where((g) => _hiAllowedQ(_hiGroupQuality(g))).toList();
    if (groups.isEmpty) return const <EStream>[];

    final slots =
        await _hiCollectSlots(groups, query.isTv ? query.episode : null);
    if (slots.isEmpty) return const <EStream>[];

    final counter = _Counter();
    final entries = await _hiResolveAll(slots, counter);
    final unique = _dedupeBySize(_dedupe(entries));
    final ordered = _sorted(
        unique,
        (a, b) =>
            _hiLangTier(_hiLang(es(a['lang']))) -
            _hiLangTier(_hiLang(es(b['lang']))));
    return [for (final entry in ordered) entry['stream'] as EStream];
  }
}
