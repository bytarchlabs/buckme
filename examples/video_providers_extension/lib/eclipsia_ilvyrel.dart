// ToonWorld4All, ported from the Eclipsia CloudStream source `ilvyrel.js`.
//
// Scores the site's search results against the TMDB (or AniList/Kitsu) title,
// opens the best post, then follows its archive.toonworld4all redirect links:
// each redirect is decrypted (AES-CTR token) or read from embedded __PROPS__,
// and the hubcloud/pixeldrain pages behind it yield the final file links.

import 'dart:convert';

import 'eclipsia_framework.dart';

class IlvyrelSource extends ESiteSource {
  @override
  String get id => 'ilvyrel';

  @override
  String get name => 'Ilvyrel.';

  @override
  String get siteUrl => 'https://toonworld4all.me';

  static const String _provider = 'ToonWorld4All';
  static const String _base = 'https://toonworld4all.me';
  static const String _arcvBase = 'https://archive.toonworld4all.me';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  static const Map<String, String> _streamHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Referer': '$_base/',
  };

  /// Runtime of the title in minutes, used for the bitrate label. It belongs
  /// to one getStreams call in the JS; here it lives for the current request.
  int? _runtimeMinutes;

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final tmdbId = query.tmdbId;
        var mediaType = query.mediaType.toLowerCase().trim();
        if (mediaType == 'series' ||
            mediaType == 'show' ||
            mediaType == 'other') {
          mediaType = 'tv';
        }

        var season = query.season;
        var episode = query.episode;
        final animeRef = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
                caseSensitive: false)
            .firstMatch(tmdbId.trim());
        if (animeRef != null) {
          mediaType = 'tv';
          season = 1;
          final extra = animeRef.group(3);
          episode = (extra != null && extra.isNotEmpty)
              ? eInt(extra)
              : (episode != 0 ? episode : 1);
          if (episode < 1) return const <EStream>[];
        }

        if (mediaType != 'movie' && mediaType != 'tv') {
          return const <EStream>[];
        }
        if (animeRef == null && !RegExp(r'^\d+$').hasMatch(tmdbId)) {
          return const <EStream>[];
        }
        var isSeries = mediaType == 'tv';
        if (isSeries && (season < 1 || episode < 1)) {
          return const <EStream>[];
        }

        _runtimeMinutes = null;
        String title;
        int? year;
        if (animeRef != null) {
          final info = await _fetchAnimeInfo(animeRef);
          if (info == null) return const <EStream>[];
          if (eTruthy(info['isMovie'])) isSeries = false;
          title = es(info['name']);
          year = info['year'] is num
              ? (info['year'] as num).toInt()
              : int.tryParse(es(info['year']));
        } else {
          final data =
              await eTmdb(isSeries ? '/tv/$tmdbId' : '/movie/$tmdbId');
          if (data.isEmpty) return const <EStream>[];
          final rawTitle = isSeries
              ? (es(data['name']).isNotEmpty
                  ? data['name']
                  : data['original_name'])
              : (es(data['title']).isNotEmpty
                  ? data['title']
                  : data['original_title']);
          final releaseDate =
              es(isSeries ? data['first_air_date'] : data['release_date']);
          if (!eTruthy(rawTitle)) return const <EStream>[];
          title = es(rawTitle);
          if (isSeries) {
            final runTimes = eList(data['episode_run_time']);
            final first = runTimes.isNotEmpty ? runTimes[0] : null;
            final lastRuntime = eMap(data['last_episode_to_air'])['runtime'];
            _runtimeMinutes = eTruthy(first)
                ? eInt(first)
                : (eTruthy(lastRuntime) ? eInt(lastRuntime) : null);
          } else {
            _runtimeMinutes = eTruthy(data['runtime'])
                ? eInt(data['runtime'])
                : null;
          }
          year = releaseDate.isNotEmpty
              ? eInt(releaseDate.split('-')[0])
              : null;
        }

        final post = await _findBestMatchingPost(title, year, isSeries, season);
        if (post == null) return const <EStream>[];

        final html = await _fetchText(es(post['url']));
        if (html == null) return const <EStream>[];

        final links = _archiveLinks(html, isSeries, season, episode);
        final replies = await eRunAll<List<_StreamRow>>(links,
            (url) => _streamsFromArchive(es(url), es(post['title'])));

        final seenUrls = <String>{};
        final unique = <_StreamRow>[];
        for (final reply in replies) {
          if (reply == null) continue;
          for (final row in reply) {
            if (row.stream.url.isEmpty) continue;
            if (row.resolution != '4K' && row.resolution != '1080p') continue;
            if (!seenUrls.add(row.stream.url)) continue;
            unique.add(row);
          }
        }

        // The JS prefixes each label with zero-width sort characters; BuckMe
        // sorts by itself, so only the size ordering is kept.
        final indexed = <MapEntry<int, _StreamRow>>[
          for (var i = 0; i < unique.length; i++) MapEntry(i, unique[i])
        ];
        indexed.sort((a, b) {
          final byBytes = b.value.bytes.compareTo(a.value.bytes);
          return byBytes != 0 ? byBytes : a.key.compareTo(b.key);
        });
        return <EStream>[for (final entry in indexed) entry.value.stream];
      });

  // ---- anime metadata ----

  static Future<Map<String, dynamic>?> _fetchAnimeInfo(
      RegExpMatch animeRef) async {
    final source = animeRef.group(1)!.toLowerCase();
    final id = animeRef.group(2)!;

    if (source == 'anilist') {
      final data = await ePostJson(
        'https://graphql.anilist.co',
        <String, dynamic>{
          'query':
              r'query($id:Int){Media(id:$id,type:ANIME){id format startDate{year} synonyms title{romaji english native}}}',
          'variables': <String, dynamic>{'id': eInt(id)},
        },
        headers: const <String, String>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      );
      final media = eMap(eMap(eMap(data)['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = <String>[];
      for (final raw in <Object?>[
        names['english'],
        names['romaji'],
        ...eList(media['synonyms']),
        names['native'],
      ]) {
        final title = es(raw);
        if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
      }
      final kept = titles.take(8).toList();
      if (kept.isEmpty) return null;
      final startYear = eMap(media['startDate'])['year'];
      final animeYear = eTruthy(startYear) ? eInt(startYear) : 0;
      return <String, dynamic>{
        'name': kept[0],
        'titles': kept,
        'year': animeYear != 0 ? animeYear : null,
        'anilistId': es(media['id']),
        'isMovie': es(media['format']).toUpperCase() == 'MOVIE',
      };
    }

    final data = await eFetchJson(
      'https://kitsu.io/api/edge/anime/$id?include=mappings',
      headers: const <String, String>{'Accept': 'application/vnd.api+json'},
    );
    final attributes = eMap(eMap(eMap(data)['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final titlesMap = eMap(attributes['titles']);
    final titles = <String>[];
    for (final raw in <Object?>[
      titlesMap['en'],
      titlesMap['en_us'],
      attributes['canonicalTitle'],
      titlesMap['en_jp'],
      titlesMap['ja_jp'],
      ...eList(attributes['abbreviatedTitles']),
    ]) {
      final title = es(raw);
      if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
    }
    final kept = titles.take(8).toList();
    if (kept.isEmpty) return null;
    final mappings = <Map<String, dynamic>>[];
    for (final raw in eList(eMap(data)['included'])) {
      final item = eMap(raw);
      if (eMap(item['attributes'])['externalSite'] == 'anilist/anime') {
        mappings.add(item);
      }
    }
    final startDate = es(attributes['startDate']);
    final startYear = eInt(eSlice(startDate, 0, 4));
    return <String, dynamic>{
      'name': kept[0],
      'titles': kept,
      'year': startYear != 0 ? startYear : null,
      'anilistId': mappings.isNotEmpty
          ? es(eMap(mappings[0]['attributes'])['externalId'])
          : null,
      'isMovie': es(attributes['subtype']).toLowerCase() == 'movie',
    };
  }

  // ---- matching a post ----

  static String _pad2(int value) {
    final text = '$value';
    return text.length < 2 ? '0$text' : text;
  }

  static String _normalizeTitle(String? value) {
    if (!eTruthy(value)) return '';
    return value!
        .toLowerCase()
        .replaceFirst(RegExp(r'^download\s+', caseSensitive: false), '')
        .replaceAll(RegExp(r'\b(the|a|an)\b'), '')
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static double _scoreSearchResult(String resultTitle, String targetTitle,
      int? targetYear, bool isSeries, int seasonNumber) {
    final normalizedTarget = _normalizeTitle(targetTitle);
    final normalizedResult = _normalizeTitle(resultTitle);
    final targetWords = normalizedTarget
        .split(' ')
        .where((word) => word.isNotEmpty)
        .toList();
    final matchedWords =
        targetWords.where(normalizedResult.contains).toList();

    if (targetWords.isNotEmpty && matchedWords.isEmpty) return -1;

    var score = targetWords.isNotEmpty
        ? matchedWords.length / targetWords.length
        : 0.0;

    if (normalizedResult.startsWith(normalizedTarget)) {
      score += 0.35;
    } else if (normalizedResult.contains(normalizedTarget)) {
      score += 0.15;
    }

    if (targetYear != null && targetYear != 0 &&
        resultTitle.contains('$targetYear')) {
      score += 0.25;
    }

    if (isSeries) {
      final seasonPattern = RegExp(
        r'\b(?:Season\s*0*' + '$seasonNumber' +
            r'|S' + _pad2(seasonNumber) +
            r'|S0*' + '$seasonNumber' + r')\b',
        caseSensitive: false,
      );
      if (seasonPattern.hasMatch(resultTitle)) {
        score += 0.4;
      } else if (RegExp(r'\b(?:Season\s*\d+|S\d{1,2})\b',
              caseSensitive: false)
          .hasMatch(resultTitle)) {
        score -= 0.45;
      }
    } else if (RegExp(r'\b(?:Season\s*\d+|S\d{1,2}|Episodes)\b',
            caseSensitive: false)
        .hasMatch(resultTitle)) {
      score -= 0.4;
    }
    return score;
  }

  static Future<Map<String, dynamic>?> _findBestMatchingPost(
      String title, int? year, bool isSeries, int season) async {
    final normalizedQuery = title
        .toLowerCase()
        .replaceAll(RegExp(r'''[()[\]!?&'",:._-]'''), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final shortQuery = normalizedQuery.split(' ').take(3).join(' ');

    final queries = <String>[normalizedQuery];
    if (shortQuery.isNotEmpty && shortQuery != normalizedQuery) {
      queries.add(shortQuery);
    }

    final replies = await eRunAll<List<Map<String, dynamic>>>(queries,
        (searchQuery) => _searchPosts(
            es(searchQuery), title, year, isSeries, season));

    final seenUrls = <String>{};
    Map<String, dynamic>? best;
    for (final reply in replies) {
      if (reply == null) continue;
      for (final candidate in reply) {
        final url = es(candidate['url']);
        if (!seenUrls.add(url)) continue;
        if (best == null ||
            eDouble(candidate['score']) > eDouble(best['score'])) {
          best = candidate;
        }
      }
    }
    return best;
  }

  static Future<List<Map<String, dynamic>>> _searchPosts(
      String searchQuery,
      String metadataTitle,
      int? metadataYear,
      bool isSeries,
      int seasonNumber) async {
    try {
      final html =
          await _fetchText('$_base/?s=${Uri.encodeComponent(searchQuery)}');
      if (html == null) return <Map<String, dynamic>>[];

      final candidates = <Map<String, dynamic>>[];
      final articles = _elements(html, (name, attrs) => name == 'article');
      for (final article in articles) {
        final inner = article.inner;
        final anchors = _elements(inner,
            (name, attrs) => name == 'a' && _attributeOf(attrs, 'href') != null);
        final headings = _elements(inner,
            (name, attrs) => name == 'h2' || _hasClass(attrs, 'entry-title'));
        final url = anchors.isNotEmpty ? _hrefOf(anchors[0]) : '';
        final headingText =
            headings.isNotEmpty ? _textOf(headings[0].inner) : '';
        final anchorText = anchors.isNotEmpty ? _textOf(anchors[0].inner) : '';
        final title =
            (headingText.isNotEmpty ? headingText : anchorText).trim();

        if (url.isEmpty ||
            title.isEmpty ||
            RegExp(r'shows-list|movies-list', caseSensitive: false)
                .hasMatch(url)) {
          continue;
        }

        final score = _scoreSearchResult(
            title, metadataTitle, metadataYear, isSeries, seasonNumber);
        if (score >= 0.35) {
          candidates.add(<String, dynamic>{
            'url': url,
            'score': score,
            'title': title,
          });
        }
      }
      return candidates;
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  // ---- archive links ----

  static RegExp _buildEpisodePattern(int seasonNumber, int episodeNumber) {
    var pattern = '(?:-${seasonNumber}x0*$episodeNumber'
        '|-${_pad2(seasonNumber)}x0*$episodeNumber'
        '|-(?:ep|episode)-?0*$episodeNumber';
    if (seasonNumber == 1) pattern += '|-[xX]0*$episodeNumber';
    return RegExp('$pattern\x29(?:/|\\?|\$)', caseSensitive: false);
  }

  static List<String> _archiveLinks(
      String html, bool isSeries, int seasonNumber, int episodeNumber) {
    final episodePattern = isSeries
        ? _buildEpisodePattern(seasonNumber, episodeNumber)
        : null;
    final seen = <String>{};
    final urls = <String>[];
    final anchors = _elements(html, (name, attrs) {
      final href = _attributeOf(attrs, 'href');
      return name == 'a' &&
          href != null &&
          href.contains('archive.toonworld4all');
    });
    for (final anchor in anchors) {
      final href = _hrefOf(anchor);
      if (href.isEmpty || seen.contains(href)) continue;
      final wanted = isSeries
          ? href.contains('/episode/') && episodePattern!.hasMatch(href)
          : href.contains('/movie/');
      if (!wanted) continue;
      seen.add(href);
      urls.add(href);
    }
    return urls;
  }

  // ---- redirects and host extraction ----

  static dynamic _extractEmbeddedProps(String html) {
    final markerIndex = html.indexOf('__PROPS__');
    if (markerIndex == -1) return null;
    final jsonStart = html.indexOf('{', markerIndex);
    if (jsonStart == -1) return null;
    final jsonEnd = html.indexOf('</script>', jsonStart);
    if (jsonEnd == -1) return null;
    try {
      var text = html.substring(jsonStart, jsonEnd).trim();
      text = text.replaceFirst(RegExp(r';\s*$'), '');
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _resolveRedirectTarget(String redirectPath) async {
    final rawPath = redirectPath;
    final tokenMatch =
        RegExp(r'/redirect/([0-9a-fA-F]{32,})').firstMatch(rawPath);
    if (tokenMatch != null) {
      final decryptedUrl = _decryptRedirectToken(tokenMatch.group(1)!);
      if (decryptedUrl != null && decryptedUrl.startsWith('http')) {
        return decryptedUrl;
      }
    }

    final absoluteUrl = rawPath.startsWith('http')
        ? rawPath
        : '$_arcvBase${rawPath.startsWith('/') ? '' : '/'}$rawPath';
    final html = await _fetchText(absoluteUrl);
    if (html == null) return null;

    final props = _extractEmbeddedProps(html);
    if (props != null) {
      final link = eMap(eMap(props)['link']);
      if (eTruthy(link['domain']) && eTruthy(link['hidden'])) {
        return '${es(link['domain'])}${es(link['hidden'])}';
      }
      final destination = es(eMap(props)['destination']);
      if (eTruthy(eMap(props)['destination']) &&
          destination.startsWith('http')) {
        return destination;
      }
    }

    final obfuscatedMatch = RegExp(
            r'<code>(https?://[^<]+)<span[^>]*>([^<]+)</span></code>',
            caseSensitive: false)
        .firstMatch(html);
    if (obfuscatedMatch != null) {
      return '${obfuscatedMatch.group(1)}${obfuscatedMatch.group(2)}';
    }

    final hostMatch = RegExp(
            r'''https?://(?:[a-zA-Z0-9-]+\.)*(?:hubcloud\.[a-z]+|pixeldrain\.[a-z]+)/[^\s"<>']+''',
            caseSensitive: false)
        .firstMatch(html);
    if (hostMatch != null) return hostMatch.group(0);
    return null;
  }

  Future<List<_StreamRow>> _streamsFromRedirect(
      String redirectLink, String label, String size) async {
    try {
      final destinationUrl = await _resolveRedirectTarget(redirectLink);
      if (destinationUrl == null || destinationUrl.isEmpty) {
        return <_StreamRow>[];
      }
      if (destinationUrl.contains('hubcloud.')) {
        return await _extractHubCloudStreams(destinationUrl, label, size);
      }
      if (destinationUrl.contains('pixeldrain.')) {
        final pixel = _toPixeldrainStream(destinationUrl, '', label, size);
        return pixel == null ? <_StreamRow>[] : <_StreamRow>[pixel];
      }
      return <_StreamRow>[];
    } catch (_) {
      return <_StreamRow>[];
    }
  }

  Future<List<_StreamRow>> _streamsFromArchive(
      String archiveUrl, String postTitle) async {
    try {
      final html = await _fetchText(archiveUrl);
      if (html == null) return <_StreamRow>[];

      final pending = <Map<String, String>>[];
      final props = _extractEmbeddedProps(html);
      final encodes =
          eList(eMap(eMap(eMap(props)['data'])['data'])['encodes']);
      for (final rawEncode in encodes) {
        final encode = eMap(rawEncode);
        final readable = eMap(encode['readable']);
        final codec = eTruthy(readable['codec'])
            ? es(readable['codec'])
            : es(encode['resolution']);
        final size = eTruthy(readable['size']) ? es(readable['size']) : '';
        final label = <String>[codec, postTitle]
            .where((part) => part.isNotEmpty)
            .join(' ');
        for (final rawFile in eList(encode['files'])) {
          final file = eMap(rawFile);
          if (eTruthy(file['link'])) {
            pending.add(<String, String>{
              'link': es(file['link']),
              'label': label,
              'size': size,
            });
          }
        }
      }

      if (pending.isEmpty) {
        final seen = <String>{};
        final anchors = _elements(html, (name, attrs) {
          final href = _attributeOf(attrs, 'href');
          return name == 'a' && href != null && href.contains('/redirect/');
        });
        for (final anchor in anchors) {
          final href = _hrefOf(anchor);
          if (href.isEmpty || !seen.add(href)) continue;
          pending.add(<String, String>{
            'link': href,
            'label': postTitle,
            'size': '',
          });
        }
      }

      final replies = await eRunAll<List<_StreamRow>>(pending, (job) {
        final row = eMap(job);
        return _streamsFromRedirect(
            es(row['link']), es(row['label']), es(row['size']));
      });
      final out = <_StreamRow>[];
      for (final reply in replies) {
        if (reply != null) out.addAll(reply);
      }
      return out;
    } catch (_) {
      return <_StreamRow>[];
    }
  }

  Future<List<_StreamRow>> _extractHubCloudStreams(
      String pageUrl, String label, String fallbackSize) async {
    try {
      final html = await _fetchText(pageUrl);
      if (html == null) return <_StreamRow>[];

      final fileName = _textOfFirst(html, _isCardHeader);
      final sizeText = _textOfFirst(
          html, (name, attrs) => name == 'i' && _attributeOf(attrs, 'id') == 'size');
      final sizeMatch = RegExp(r'(\d+(?:\.\d+)?\s*(?:GB|MB))',
              caseSensitive: false)
          .firstMatch(sizeText);
      final fileSize = (sizeMatch != null ? sizeMatch.group(1)! : '').isNotEmpty
          ? sizeMatch!.group(1)!
          : (fallbackSize.isNotEmpty ? fallbackSize : '');

      final downloads = _elements(
          html,
          (name, attrs) =>
              name == 'a' &&
              _attributeOf(attrs, 'id') == 'download' &&
              _attributeOf(attrs, 'href') != null);
      final primaries = _elements(html, (name, attrs) {
        final href = _attributeOf(attrs, 'href');
        return name == 'a' &&
            _hasClass(attrs, 'btn-primary') &&
            href != null &&
            href.contains('hubcloud.php');
      });

      var generatorUrl = downloads.isNotEmpty
          ? (_attributeOf(downloads[0].attrs, 'href') ?? '')
          : '';
      if (generatorUrl.isEmpty) {
        generatorUrl = primaries.isNotEmpty
            ? (_attributeOf(primaries[0].attrs, 'href') ?? '')
            : '';
      }
      if (generatorUrl.isEmpty) {
        final fallbackMatch = RegExp(
                r'''https?://[^"'\s>]+hubcloud\.php\?[^"'\s>]+''',
                caseSensitive: false)
            .firstMatch(html);
        if (fallbackMatch != null) generatorUrl = fallbackMatch.group(0)!;
      }
      if (generatorUrl.isEmpty) return <_StreamRow>[];

      final generatorHtml =
          await _fetchText(generatorUrl, <String, String>{'Referer': pageUrl});
      if (generatorHtml == null) return <_StreamRow>[];

      final out = <_StreamRow>[];
      final name =
          fileName.isNotEmpty ? fileName : _textOfFirst(generatorHtml, _isCardHeader);
      final anchors = _elements(generatorHtml,
          (tag, attrs) => tag == 'a' && _attributeOf(attrs, 'href') != null);
      for (final anchor in anchors) {
        final text = _textOf(anchor.inner).trim();
        final link = _hrefOf(anchor);
        if (!link.startsWith('http')) continue;
        if (RegExp('FSLv2', caseSensitive: false).hasMatch(text)) {
          out.add(_toStream('FSL-v2', link, name, label, fileSize));
        } else if (RegExp(r'FSL\s*Server', caseSensitive: false)
            .hasMatch(text)) {
          out.add(_toStream('FSL', link, name, label, fileSize));
        } else if (RegExp('pixeldrain|pixelserver',
                    caseSensitive: false)
                .hasMatch(text) ||
            link.contains('pixeldrain.')) {
          final pixel = _toPixeldrainStream(link, name, label, fileSize);
          if (pixel != null) out.add(pixel);
        }
      }
      return out;
    } catch (_) {
      return <_StreamRow>[];
    }
  }

  _StreamRow? _toPixeldrainStream(
      String link, String fileName, String label, String fileSize) {
    final match = RegExp(r'/u/([A-Za-z0-9_-]+)').firstMatch(link);
    if (match == null) return null;
    return _toStream('PixelDrain',
        'https://pixeldrain.com/api/file/${match.group(1)}?download',
        fileName, label, fileSize);
  }

  // ---- stream rows ----

  _StreamRow _toStream(String serverLabel, String url, String fileName,
      String fallbackLabel, String fileSize) {
    final resolution = _qualityOf(fileName, fallbackLabel);
    final sizeStr = _cleanSize(fileSize);
    final sizeBytes = (_sizeInMegabytes(sizeStr) * 1024 * 1024).round();
    final meta = _enrichMetadata(
      '$fileName $fallbackLabel'.toLowerCase(),
      resolution == '4K' ? '2160p' : resolution,
      serverLabel,
      sizeStr,
      sizeBytes,
      _runtimeMinutesOf(),
    );
    return _StreamRow(
      EStream(
        url: url,
        label: meta['title'] ?? '',
        quality: meta['quality'] ?? '',
        headers: _streamHeaders,
      ),
      sizeBytes,
      resolution,
    );
  }

  int? _runtimeMinutesOf() => _runtimeMinutes;

  static String _qualityOf(String fileName, String fallbackLabel) {
    final qualityPattern = RegExp(
        r'\b(2160p|4K|UHD|1440p|2K|1080p|720p|540p|480p|360p)\b',
        caseSensitive: false);
    final match =
        qualityPattern.firstMatch(fileName) ?? qualityPattern.firstMatch(fallbackLabel);
    if (match == null) return '1080p';
    final quality = match.group(1)!.toUpperCase();
    if (quality == '2160P' || quality == '4K' || quality == 'UHD') {
      return '4K';
    }
    if (quality == '1080P') return '1080p';
    return 'other';
  }

  static String _cleanSize(String rawSize) {
    final match =
        RegExp(r'(\d+(?:\.\d+)?\s*(?:TB|GB|MB|KB))', caseSensitive: false)
            .firstMatch(rawSize);
    if (match != null) {
      return match.group(1)!.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    return rawSize.split('|')[0].trim();
  }

  static String _formatBitrate(int bytes, int? minutes) {
    if (bytes == 0 || minutes == null || minutes == 0) return '';
    return '${((bytes * 8) / (minutes * 60) / 1000000).toStringAsFixed(1)} Mbps';
  }

  static double _sizeInMegabytes(String sizeText) {
    final match = RegExp(r'(\d+(?:\.\d+)?)\s*(TB|GB|MB|KB)',
            caseSensitive: false)
        .firstMatch(sizeText);
    if (match == null) return 0;
    const multipliers = <String, double>{
      'TB': 1024.0 * 1024.0,
      'GB': 1024.0,
      'MB': 1.0,
      'KB': 1.0 / 1024.0,
    };
    return (double.tryParse(match.group(1)!) ?? 0) *
        (multipliers[match.group(2)!.toUpperCase()] ?? 0.0);
  }

  static Map<String, String> _enrichMetadata(
      String src,
      String qualityStr,
      String serverLabel,
      String sizeStr,
      int sizeBytes,
      int? runtimeMinutes) {
    const bullet = ' \u2022 ';
    const r51 = r'5[.\s]?1';
    const r71 = r'7[.\s]?1';

    final audioTable = <List<Object>>[
      <Object>[
        RegExp('ddp.?$r51.*truehd.*$r71|truehd.*$r71.*ddp.?$r51',
            caseSensitive: false),
        'DDP 5.1 + TrueHD 7.1',
      ],
      <Object>[
        RegExp('ddp.?$r51.*ddp.?$r71|ddp.?$r71.*ddp.?$r51',
            caseSensitive: false),
        'DDP 5.1 + DDP 7.1',
      ],
      <Object>[
        RegExp('ddp.?$r51.*aac.?$r71|aac.?$r71.*ddp.?$r51',
            caseSensitive: false),
        'DDP 5.1 + AAC 7.1',
      ],
      <Object>[RegExp('ddp.?$r51', caseSensitive: false), 'DDP 5.1'],
      <Object>[RegExp('truehd', caseSensitive: false), 'TrueHD 7.1'],
      <Object>[
        RegExp('aac.*$r71|$r71.*aac', caseSensitive: false),
        'AAC 7.1',
      ],
      <Object>[RegExp('aac', caseSensitive: false), 'AAC 5.1'],
    ];

    final languagePatterns = <List<Object>>[
      <Object>[RegExp(r'\b(?:english|eng)\b', caseSensitive: false), 'English'],
      <Object>[RegExp(r'\bhindi\b', caseSensitive: false), 'Hindi'],
      <Object>[RegExp(r'\btamil\b', caseSensitive: false), 'Tamil'],
      <Object>[RegExp(r'\btelugu\b', caseSensitive: false), 'Telugu'],
      <Object>[RegExp(r'\bmalayalam\b', caseSensitive: false), 'Malayalam'],
      <Object>[RegExp(r'\bkannada\b', caseSensitive: false), 'Kannada'],
      <Object>[
        RegExp(r'\b(?:bengali|bangla)\b', caseSensitive: false),
        'Bengali',
      ],
      <Object>[RegExp(r'\bpunjabi\b', caseSensitive: false), 'Punjabi'],
      <Object>[RegExp(r'\bmarathi\b', caseSensitive: false), 'Marathi'],
    ];

    final langParts = <String>[];
    for (final entry in languagePatterns) {
      if ((entry[0] as RegExp).hasMatch(src)) langParts.add(entry[1] as String);
    }

    var audioChannels = '';
    if (RegExp(r'\bmulti[\s-]?audio\b', caseSensitive: false).hasMatch(src) ||
        langParts.length > 2) {
      audioChannels = 'Multi Audio';
    } else if (RegExp(r'\bdual[\s-]?audio\b', caseSensitive: false)
            .hasMatch(src) ||
        langParts.length == 2) {
      audioChannels = 'Dual Audio';
    }

    var source = 'WEB-DL';
    var isRemux = false;
    if (RegExp(r'\bremux\b', caseSensitive: false).hasMatch(src)) {
      source = 'Blu-ray';
      isRemux = true;
    } else if (RegExp(r'\bblu[-\s]?ray\b|\bbdrip\b|\bbrrip\b',
            caseSensitive: false)
        .hasMatch(src)) {
      source = 'Blu-ray';
    } else if (RegExp(r'\b(?:webrip|hdrip)\b', caseSensitive: false)
        .hasMatch(src)) {
      source = 'WEB-Rip';
    }

    final isImax = RegExp(r'\bimax\b', caseSensitive: false).hasMatch(src);
    final bit10Tag = RegExp(r'\b10[\s-]?bit\b', caseSensitive: false)
            .hasMatch(src)
        ? '10Bit'
        : '';
    final dvTag =
        RegExp(r'\b(?:dv|dolby[\s-]?vision)\b', caseSensitive: false)
                .hasMatch(src)
            ? 'DV'
            : '';

    var hdrTag = '';
    if (RegExp(r'\b(?:hdr10\+|hdr10p)\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'HDR10+';
    } else if (RegExp(r'\bhdr10\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'HDR10';
    } else if (RegExp(r'\bhdr\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'HDR';
    } else if (RegExp(r'\bsdr\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'SDR';
    }

    final codec =
        RegExp(r'\b(?:hevc|x265|h\.?265)\b', caseSensitive: false)
                .hasMatch(src)
            ? 'H.265'
            : 'H.264';

    var audio = '';
    for (final entry in audioTable) {
      if ((entry[0] as RegExp).hasMatch(src)) {
        audio = entry[1] as String;
        break;
      }
    }
    if (RegExp(r'\batmos\b', caseSensitive: false).hasMatch(src)) {
      audio = audio.isNotEmpty ? '$audio Atmos' : 'Atmos';
    }

    final title = <String>[_provider, qualityStr, sizeStr]
        .where((part) => part.isNotEmpty)
        .join(bullet);
    final langLine = langParts.isNotEmpty
        ? <String>[qualityStr.toUpperCase(), ...langParts]
            .where((part) => part.isNotEmpty)
            .join(bullet)
        : '';
    final sourceLine = <String>[
      source,
      if (isRemux) 'REMUX',
      if (isImax) 'IMAX',
      serverLabel,
      _formatBitrate(sizeBytes, runtimeMinutes),
    ].where((part) => part.isNotEmpty).join(bullet);
    final techLine = <String>[
      bit10Tag,
      dvTag,
      hdrTag,
      codec,
      audio,
      audioChannels,
    ].where((part) => part.isNotEmpty).join(bullet);

    return <String, String>{
      'title': title,
      'quality': <String>[langLine, sourceLine, techLine]
          .where((part) => part.isNotEmpty)
          .join('\n'),
    };
  }

  // ---- redirect token: AES-256-CTR ----

  static String? _decryptRedirectToken(String tokenHex) {
    try {
      if (tokenHex.isEmpty || tokenHex.length < 34) return null;
      final rawBytes = eUnhex(tokenHex);
      if (rawBytes.length < 17) return null;
      final counter = rawBytes.sublist(0, 16);
      final cipherBytes = rawBytes.sublist(16);
      final blockCount = (cipherBytes.length + 15) ~/ 16;
      final sbox = _aesTables();
      final roundKeys = _expandKey(
          eUnhex(
              '556151c9cefdee6ea51aec956e6b8682312bb609c0167d4adc71f365a928920f'),
          sbox);

      final keystream = <int>[];
      for (var block = 0; block < blockCount; block++) {
        keystream.addAll(_encryptBlock(counter, roundKeys, sbox));
        for (var i = 15; i >= 0; i--) {
          counter[i] = (counter[i] + 1) & 255;
          if (counter[i] != 0) break;
        }
      }

      final plainBytes = List<int>.filled(cipherBytes.length, 0);
      for (var k = 0; k < cipherBytes.length; k++) {
        plainBytes[k] = cipherBytes[k] ^ keystream[k];
      }

      final payload = jsonDecode(_bytesToUtf8(plainBytes));
      if (payload is Map && eTruthy(payload['url'])) return es(payload['url']);
      return null;
    } catch (_) {
      return null;
    }
  }

  static String _bytesToUtf8(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return String.fromCharCodes(bytes);
    }
  }

  static List<int> _aesTables() {
    final sbox = List<int>.filled(256, 0);
    var p = 1;
    var q = 1;
    do {
      p = (p ^ (p << 1) ^ ((p & 128) != 0 ? 27 : 0)) & 255;
      q = (q ^ (q << 1)) & 255;
      q = (q ^ (q << 2)) & 255;
      q = (q ^ (q << 4)) & 255;
      if ((q & 128) != 0) q ^= 9;
      var value = q;
      for (var shift = 1; shift <= 4; shift++) {
        value ^= ((q << shift) | (q >> (8 - shift))) & 255;
      }
      sbox[p] = (value ^ 99) & 255;
    } while (p != 1);
    sbox[0] = 99;
    return sbox;
  }

  static int _xtime(int value) =>
      ((value << 1) ^ ((value & 128) != 0 ? 27 : 0)) & 255;

  static List<int> _expandKey(List<int> key, List<int> sbox) {
    final words = List<int>.filled(240, 0);
    for (var i = 0; i < key.length && i < 240; i++) {
      words[i] = key[i] & 255;
    }
    var rcon = 1;
    for (var i = 32; i < 240; i += 4) {
      var temp = words.sublist(i - 4, i);
      if (i % 32 == 0) {
        temp = <int>[
          sbox[temp[1]] ^ rcon,
          sbox[temp[2]],
          sbox[temp[3]],
          sbox[temp[0]],
        ];
        rcon = _xtime(rcon);
      } else if (i % 32 == 16) {
        temp = <int>[
          sbox[temp[0]],
          sbox[temp[1]],
          sbox[temp[2]],
          sbox[temp[3]],
        ];
      }
      for (var j = 0; j < 4; j++) {
        words[i + j] = words[i - 32 + j] ^ temp[j];
      }
    }
    return words;
  }

  static List<int> _encryptBlock(
      List<int> block, List<int> roundKeys, List<int> sbox) {
    var state = List<int>.from(block);
    for (var i = 0; i < 16; i++) {
      state[i] ^= roundKeys[i];
    }
    for (var round = 1; round <= 14; round++) {
      for (var i = 0; i < 16; i++) {
        state[i] = sbox[state[i]];
      }
      final shifted = List<int>.filled(16, 0);
      for (var c = 0; c < 4; c++) {
        for (var r = 0; r < 4; r++) {
          shifted[r + 4 * c] = state[r + 4 * ((c + r) % 4)];
        }
      }
      state = shifted;
      if (round < 14) {
        for (var c = 0; c < 4; c++) {
          final a0 = state[4 * c];
          final a1 = state[4 * c + 1];
          final a2 = state[4 * c + 2];
          final a3 = state[4 * c + 3];
          state[4 * c] =
              _xtime(a0) ^ _xtime(a1) ^ a1 ^ a2 ^ a3;
          state[4 * c + 1] =
              a0 ^ _xtime(a1) ^ _xtime(a2) ^ a2 ^ a3;
          state[4 * c + 2] =
              a0 ^ a1 ^ _xtime(a2) ^ _xtime(a3) ^ a3;
          state[4 * c + 3] =
              _xtime(a0) ^ a0 ^ a1 ^ a2 ^ _xtime(a3);
        }
      }
      for (var i = 0; i < 16; i++) {
        state[i] ^= roundKeys[round * 16 + i];
      }
    }
    return state;
  }

  // ---- tiny html parser ----

  static Future<String?> _fetchText(String url,
      [Map<String, String>? extra]) async {
    final headers = <String, String>{
      'User-Agent': _userAgent,
      ...?extra,
    };
    final text = await eFetch(url, headers: headers);
    return text.isEmpty ? null : text;
  }

  static bool _isCardHeader(String name, String attrs) =>
      name == 'div' && _hasClass(attrs, 'card-header');

  static String _hrefOf(_Element element) =>
      (_attributeOf(element.attrs, 'href') ?? '').trim();

  static String _textOfFirst(
      String html, bool Function(String name, String attrs) test) {
    final found = _elements(html, test);
    return found.isEmpty ? '' : _textOf(found[0].inner).trim();
  }

  static String _textOf(String html) =>
      _decodeEntities(html.replaceAll(RegExp(r'<[^>]*>'), ''));

  static bool _hasClass(String attrs, String name) {
    final value = _attributeOf(attrs, 'class');
    if (value == null) return false;
    final normalized = ' ${value.replaceAll(RegExp(r'\s+'), ' ')} ';
    return normalized.contains(' $name ');
  }

  static String? _attributeOf(String attrs, String name) {
    final match = RegExp(
      '(?:^|\\s)${RegExp.escape(name)}\\s*=\\s*'
      '(?:"([^"]*)"|\'([^\']*)\'|([^\\s"\'>]+))',
      caseSensitive: false,
    ).firstMatch(attrs);
    if (match == null) return null;
    if (match.group(1) != null) return _decodeEntities(match.group(1)!);
    if (match.group(2) != null) return _decodeEntities(match.group(2)!);
    return _decodeEntities(match.group(3) ?? '');
  }

  static String _decodeEntities(String value) {
    return value.replaceAllMapped(
      RegExp(r'&(?:#(\d+)|#x([0-9a-fA-F]+)|(amp|lt|gt|quot|apos|nbsp));'),
      (match) {
        final decimal = match.group(1);
        final hex = match.group(2);
        final named = match.group(3);
        if (decimal == null && hex == null && named == null) {
          return match.group(0)!;
        }
        if (decimal != null) return String.fromCharCode(eInt(decimal));
        if (hex != null) {
          return String.fromCharCode(int.tryParse(hex, radix: 16) ?? 0);
        }
        const names = <String, String>{
          'amp': '&',
          'lt': '<',
          'gt': '>',
          'quot': '"',
          'apos': "'",
          'nbsp': '\u00a0',
        };
        return named == null ? '' : (names[named] ?? '');      },
    );
  }

  /// The html of [name] starting at [offset], up to its matching close tag.
  static String _innerOf(String source, String name, int offset) {
    final scan = RegExp('<(/?)${RegExp.escape(name)}\\b[^>]*>',
        caseSensitive: false);
    var depth = 1;
    for (final match in scan.allMatches(source, offset)) {
      if (match.group(1)!.isNotEmpty) {
        depth--;
      } else if (!match.group(0)!.endsWith('/>')) {
        depth++;
      }
      if (depth == 0) return source.substring(offset, match.start);
    }
    return source.substring(offset);
  }

  static List<_Element> _elements(
      String html, bool Function(String name, String attrs) test) {
    final source = html
        .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
        .replaceAll(RegExp(r'<script\b.*?</script>',
            caseSensitive: false, dotAll: true), '')
        .replaceAll(RegExp(r'<style\b.*?</style>',
            caseSensitive: false, dotAll: true), '');
    final pattern = RegExp(
        r'''<([a-zA-Z][a-zA-Z0-9]*)((?:[^>"']|"[^"]*"|'[^']*')*)>''');
    final found = <_Element>[];
    for (final match in pattern.allMatches(source)) {
      final name = match.group(1)!.toLowerCase();
      final attrs = match.group(2) ?? '';
      if (!test(name, attrs)) continue;
      found.add(_Element(attrs, _innerOf(source, name, match.end)));
    }
    return found;
  }
}

class _Element {
  const _Element(this.attrs, this.inner);

  final String attrs;
  final String inner;
}

class _StreamRow {
  const _StreamRow(this.stream, this.bytes, this.resolution);

  final EStream stream;
  final int bytes;
  final String resolution;
}
