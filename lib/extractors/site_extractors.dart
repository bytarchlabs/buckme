// Site extractors ported from CloudStream's extractor library. Each one
// turns a host's watch/embed page into the direct stream links inside it,
// using only https GET/POST, regular expressions, JSON and the DOM.
//
// The JavaScript-only fallbacks (WebView interception) are not here: the app
// has no JavaScript engine. Everything the page serves as HTML, JSON or a
// packed script is handled.

import 'dart:math';

import 'crypto.dart';
import 'dom.dart';
import 'extractor_api.dart';
import 'html.dart';
import 'js.dart';

/// The origin of [url] ("https://host:port/path" -> "https://host:port").
String _originOf(String url) {
  final parsed = Uri.tryParse(url);
  if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) return '';
  final port = parsed.hasPort ? ':${parsed.port}' : '';
  return '${parsed.scheme}://${parsed.host}$port';
}

/// The first script of [doc] whose text contains [needle], or ''.
String _scriptContaining(dynamic doc, String needle) {
  for (final script in scriptTexts(doc)) {
    if (script.contains(needle)) return script;
  }
  return '';
}

/// The jwplayer links in [script], plus its caption tracks as subtitles.
List<ExtractorLink> _jwPlayerAll(
  ExtractorApi extractor,
  String script, {
  required String base,
  Map<String, String> headers = const {},
}) {
  for (final subtitle in extractor.jwPlayerSubtitles(script, base: base)) {
    extractor.addSubtitle(subtitle);
  }
  return extractor.jwPlayerLinks(script, base: base, headers: headers);
}

/// HubCloud: the file page's card lists one button per mirror (FSL, direct
/// download, BuzzServer, Pixeldrain, S3, Mega).
class HubCloudExtractor extends ExtractorApi {
  HubCloudExtractor({super.fetch, super.decode});

  @override
  String get name => 'Hub-Cloud';
  @override
  String get mainUrl => 'https://hubcloud.xyz';
  @override
  List<String> get aliases => const [
    'https://hubcloud.ist',
    'https://hubdrive.space',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final baseUrl = _originOf(url);
    String href;
    if (url.contains('hubcloud.php')) {
      href = url;
    } else {
      final page = await fetchText(url);
      final rawHref =
          attrOfNode(selectFirst(parseHtml(page), '#download'), 'href') ?? '';
      href = rawHref.toLowerCase().startsWith('http')
          ? rawHref
          : '${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/${rawHref.replaceFirst(RegExp(r'^/+'), '')}';
    }
    if (href.isEmpty) return const [];
    final doc = parseHtml(await fetchText(href));
    final size = textOf(selectFirst(doc, 'i#size'));
    final header = textOf(selectFirst(doc, 'div.card-header'));
    final details = _cleanTitle(header);
    final extras = StringBuffer();
    if (details.isNotEmpty) extras.write('[$details]');
    if (size.isNotEmpty) extras.write('[$size]');
    final quality = _indexQuality(header);
    final ref = referer ?? '';
    final links = <ExtractorLink>[];
    for (final element in selectAll(doc, 'div.card-body h2 a.btn')) {
      final link = attrOfNode(element, 'href') ?? '';
      final text = textOf(element);
      final lower = text.toLowerCase();
      if (link.isEmpty) continue;
      if (lower.contains('fsl server')) {
        links.add(
          ExtractorLink(
            source: '$ref [FSL Server]',
            name: '$ref [FSL Server] $extras',
            url: link,
            quality: quality,
          ),
        );
      } else if (lower.contains('download file')) {
        links.add(
          ExtractorLink(
            source: ref,
            name: '$ref $extras',
            url: link,
            quality: quality,
          ),
        );
      } else if (lower.contains('buzzserver')) {
        final response = await send(
          '$link/download',
          referer: link,
          followRedirects: false,
        );
        final redirect = response.header('hx-redirect');
        if (redirect.isNotEmpty) {
          links.add(
            ExtractorLink(
              source: '$ref [BuzzServer]',
              name: '$ref [BuzzServer] $extras',
              url: redirect,
              quality: quality,
            ),
          );
        }
      } else if (lower.contains('pixeldra') || lower.contains('pixel')) {
        final base = _originOf(link);
        final finalUrl = link.toLowerCase().contains('download')
            ? link
            : '$base/api/file/${link.split('/').last}?download';
        links.add(
          ExtractorLink(
            source: 'Pixeldrain',
            name: 'Pixeldrain $extras',
            url: finalUrl,
            quality: quality,
          ),
        );
      } else if (lower.contains('s3 server')) {
        links.add(
          ExtractorLink(
            source: '$ref S3 Server',
            name: '$ref S3 Server $extras',
            url: link,
            quality: quality,
          ),
        );
      } else if (lower.contains('fslv2')) {
        links.add(
          ExtractorLink(
            source: '$ref FSLv2',
            name: '$ref FSLv2 $extras',
            url: link,
            quality: quality,
          ),
        );
      } else if (lower.contains('mega server')) {
        links.add(
          ExtractorLink(
            source: '$ref [Mega Server]',
            name: '$ref [Mega Server] $extras',
            url: link,
            quality: quality,
          ),
        );
      } else if (RegExp(
        r'\.(?:mp4|mkv|m3u8|avi|webm)(?:$|\?)',
        caseSensitive: false,
      ).hasMatch(link)) {
        links.add(
          ExtractorLink(
            source: ref,
            name: '$ref $extras',
            url: link,
            quality: quality,
          ),
        );
      }
    }
    return links;
  }

  static int _indexQuality(String header) {
    final raw = group1(header, r'(\d{3,4})[pP]');
    return int.tryParse(raw ?? '') ?? 2160;
  }

  static const List<String> _qualityTags = [
    'WEBRip', 'WEB-DL', 'WEB', 'BluRay', 'HDRip', 'DVDRip', 'HDTV', //
    'CAM', 'TS', 'R5', 'DVDScr', 'BRRip', 'BDRip', 'DVD', 'PDTV', 'HD', //
  ];
  static const List<String> _audioTags = [
    'AAC', 'AC3', 'DTS', 'MP3', 'FLAC', 'DD5', 'EAC3', 'Atmos', //
  ];
  static const List<String> _subTags = [
    'ESub', 'ESubs', 'Subs', 'MultiSub', 'NoSub', 'EnglishSub', 'HindiSub', //
  ];
  static const List<String> _codecTags = [
    'x264',
    'x265',
    'H264',
    'HEVC',
    'AVC',
  ];

  static String _cleanTitle(String title) {
    final parts = title.split(RegExp('[._-]'));
    bool has(List<String> tags, String part) =>
        tags.any((tag) => part.toLowerCase().contains(tag.toLowerCase()));
    var startIndex = -1;
    for (var i = 0; i < parts.length; i++) {
      if (has(_qualityTags, parts[i])) {
        startIndex = i;
        break;
      }
    }
    var endIndex = -1;
    for (var i = parts.length - 1; i >= 0; i--) {
      if (has(_subTags, parts[i]) ||
          has(_audioTags, parts[i]) ||
          has(_codecTags, parts[i])) {
        endIndex = i;
        break;
      }
    }
    if (startIndex != -1 && endIndex != -1 && endIndex >= startIndex) {
      return parts.sublist(startIndex, endIndex + 1).join('.');
    }
    if (startIndex != -1) return parts.sublist(startIndex).join('.');
    final last = parts.length > 3 ? parts.sublist(parts.length - 3) : parts;
    return last.join('.');
  }
}

/// HubuCloud: the embed page has a <source> element.
class HubuCloudExtractor extends ExtractorApi {
  HubuCloudExtractor({super.fetch, super.decode});

  @override
  String get name => 'Hubu';
  @override
  String get mainUrl => 'https://hubu.cloud';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url));
    final stream = attrOfNode(selectFirst(doc, 'source'), 'src');
    if (stream == null || stream.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: fixUrl(stream, url))];
  }
}

/// StreamTape: the bot link is assembled by a one-line script expression.
class StreamTapeExtractor extends ExtractorApi {
  StreamTapeExtractor({super.fetch, super.decode});

  @override
  String get name => 'StreamTape';
  @override
  String get mainUrl => 'https://streamtape.com';
  @override
  List<String> get aliases => const [
    'https://watchadsontape.com',
    'https://streamtape.net',
    'https://streamtape.xyz',
    'https://shavetape.cash',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    String? expression;
    for (final script in scripts(page)) {
      final marker = script.indexOf("botlink').innerHTML");
      if (marker < 0) continue;
      final after = script.substring(marker + "botlink').innerHTML".length);
      final equals = after.indexOf('=');
      if (equals < 0) continue;
      var raw = after.substring(equals + 1).trim();
      final semicolon = raw.indexOf(';');
      if (semicolon >= 0) raw = raw.substring(0, semicolon);
      expression = raw;
      break;
    }
    if (expression == null) return const [];
    final value = evalJsString(expression);
    if (value == null || value.isEmpty) return const [];
    final resolved = value.startsWith('http')
        ? value
        : value.startsWith('//')
        ? 'https:$value'
        : 'https://$value';
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: '$resolved&stream=1',
        referer: url,
      ),
    ];
  }
}

/// MixDrop: a packed script holds `wurl = "..."`.
class MixDropExtractor extends ExtractorApi {
  MixDropExtractor({super.fetch, super.decode});

  @override
  String get name => 'MixDrop';
  @override
  String get mainUrl => 'https://mixdrop.co';
  @override
  List<String> get aliases => const [
    'https://mixdrop.ps',
    'https://mdy48tn97.com',
    'https://mxdrop.to',
    'https://mixdrop.si',
    'https://mixdrop.bz',
    'https://mixdrop.ag',
    'https://mixdrop.ch',
    'https://mixdrop.to',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url.replaceFirst('/f/', '/e/'));
    final unpacked = getAndUnpack(page);
    final link = group1(unpacked, r'wurl.*?=.*?"(.*?)";');
    if (link == null || link.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: httpsify(link),
        referer: url,
      ),
    ];
  }
}

/// Filemoon: the embed is an iframe whose packed script holds the player
/// setup.
class FilemoonExtractor extends ExtractorApi {
  FilemoonExtractor({super.fetch, super.decode});

  @override
  String get name => 'Filemoon';
  @override
  String get mainUrl => 'https://filemoon.to';
  @override
  List<String> get aliases => const [
    'https://filemoon.in',
    'https://filemoon.sx',
  ];

  static const Map<String, String> _headers = {
    'Sec-Fetch-Dest': 'iframe',
    'Sec-Fetch-Mode': 'navigate',
    'Sec-Fetch-Site': 'cross-site',
  };

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final response = await send(url, headers: _headers, referer: url);
    final doc = parseHtml(response.body);
    final iframe = attrOfNode(selectFirst(doc, 'iframe'), 'src');
    if (iframe == null || iframe.isEmpty) {
      return _jwPlayerAll(
        this,
        _playerScript(doc),
        base: mainUrl,
        headers: _headers,
      );
    }
    final iframeResponse = await send(
      iframe,
      headers: {..._headers, 'Accept-Language': 'en-US,en;q=0.5'},
    );
    final iframeDoc = parseHtml(iframeResponse.body);
    return _jwPlayerAll(
      this,
      _playerScript(iframeDoc),
      base: mainUrl,
      headers: _headers,
    );
  }

  String _playerScript(dynamic doc) {
    final packed = _scriptContaining(doc, 'function(p,a,c,k,e,d)');
    if (packed.isNotEmpty) return getAndUnpack(packed);
    final setup = _scriptContaining(doc, 'jwplayer(');
    return setup.isNotEmpty ? setup : _scriptContaining(doc, 'sources:');
  }
}

/// DoodStream: a signed pass path plus a random suffix makes the file URL.
class DoodExtractor extends ExtractorApi {
  DoodExtractor({super.fetch, super.decode});

  @override
  String get name => 'DoodStream';
  @override
  String get mainUrl => 'https://dood.la';
  @override
  List<String> get aliases => const [
    'https://doods.pro',
    'https://dsvplay.com',
    'https://d0000d.com',
    'https://d000d.com',
    'https://doodstream.com',
    'https://dooood.com',
    'https://dood.wf',
    'https://dood.cx',
    'https://dood.sh',
    'https://dood.watch',
    'https://dood.pm',
    'https://dood.to',
    'https://dood.so',
    'https://dood.ws',
    'https://dood.yt',
    'https://dood.li',
    'https://ds2play.com',
    'https://ds2video.com',
    'https://vide0.net',
    'https://myvidplay.com',
    'https://playmogo.com',
  ];

  static const String _alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final embedUrl = url.replaceFirst('/d/', '/e/');
    final response = await send(embedUrl);
    final host = _originOf(response.url);
    final pass = group1(response.body, r"(/pass_md5/[^']*)");
    if (pass == null) return const [];
    final signed = await fetchText('$host$pass', referer: response.url);
    final random = String.fromCharCodes(
      List.generate(
        10,
        (_) => _alphabet.codeUnitAt(Random().nextInt(_alphabet.length)),
      ),
    );
    final token = pass.split('/').last;
    final title = titleOf(response.body);
    final quality = qualityFromName(group1(title, r'(\d{3,4}[pP])'));
    return [
      ExtractorLink(
        source: name,
        name: quality == null ? name : '${quality}p',
        url: '$signed$random?token=$token',
        quality: quality,
        referer: '$mainUrl/',
      ),
    ];
  }
}

/// Voe: an obfuscated JSON blob holds the HLS source and a direct MP4.
class VoeExtractor extends ExtractorApi {
  VoeExtractor({super.fetch, super.decode});

  @override
  String get name => 'Voe';
  @override
  String get mainUrl => 'https://voe.sx';
  @override
  List<String> get aliases => const [
    'https://tubelessceliolymph.com',
    'https://simpulumlamerop.com',
    'https://urochsunloath.com',
    'https://nathanfromsubject.com',
    'https://yip.su',
    'https://metagnathtuggers.com',
    'https://donaldlineelse.com',
    'https://charlestoughrace.com',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    var response = await send(url, referer: referer);
    final redirect = group1(
      response.body,
      r"window\.location\.href\s*=\s*'([^']+)';",
    );
    if (redirect != null) {
      response = await send(redirect, referer: referer);
    }
    final doc = parseHtml(response.body);
    final json = textOf(selectFirst(doc, 'script[type="application/json"]'));
    if (json.isEmpty) return const [];
    var encoded = json;
    final start = json.indexOf('["');
    final end = json.lastIndexOf('"]');
    if (start >= 0 && end > start) encoded = json.substring(start + 2, end);
    final data = _decrypt(encoded);
    if (data == null) return const [];
    final links = <ExtractorLink>[];
    final source = (data['source'] ?? '').toString();
    final direct = (data['direct_access_url'] ?? '').toString();
    if (source.isNotEmpty) {
      links.addAll(
        await resolveM3u8(
          source,
          name: name,
          referer: '$mainUrl/',
          headers: {'Origin': '$mainUrl/'},
        ),
      );
    }
    if (direct.isNotEmpty) {
      links.add(
        ExtractorLink(
          source: '$name MP4',
          name: '$name MP4',
          url: direct,
          referer: url,
        ),
      );
    }
    return links;
  }

  Map<String, dynamic>? _decrypt(String input) {
    try {
      final rot = _rot13(input);
      final replaced = _replacePatterns(rot);
      final cleaned = replaced.replaceAll('_', '');
      final first = String.fromCharCodes(base64ToBytes(cleaned));
      final shifted = String.fromCharCodes(
        first.codeUnits.map((code) => code - 3),
      );
      final reversed = shifted.split('').reversed.join();
      final json = String.fromCharCodes(base64ToBytes(reversed));
      final data = decodeJson(json);
      return data is Map<String, dynamic> ? data : null;
    } catch (_) {
      return null;
    }
  }

  static String _rot13(String input) {
    final out = StringBuffer();
    for (final ch in input.split('')) {
      final code = ch.codeUnitAt(0);
      if (code >= 65 && code <= 90) {
        out.writeCharCode((code - 65 + 13) % 26 + 65);
      } else if (code >= 97 && code <= 122) {
        out.writeCharCode((code - 97 + 13) % 26 + 97);
      } else {
        out.write(ch);
      }
    }
    return out.toString();
  }

  static const List<String> _patterns = [
    r'@$', '^^', '~@', '%?', '*~', '!!', '#&', //
  ];

  static String _replacePatterns(String input) {
    var result = input;
    for (final pattern in _patterns) {
      result = result.replaceAll(pattern, '_');
    }
    return result;
  }
}

/// LuluStream: a POST to /dl returns the player setup script.
class LuluStreamExtractor extends ExtractorApi {
  LuluStreamExtractor({super.fetch, super.decode});

  @override
  String get name => 'LuluStream';
  @override
  String get mainUrl => 'https://luluvdo.com';
  @override
  List<String> get aliases => const [
    'https://lulustream.com',
    'https://kinoger.pw',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final fileCode = url.split('/').last;
    final response = await postForm('$mainUrl/dl', {
      'op': 'embed',
      'file_code': fileCode,
      'auto': '1',
      'referer': referer ?? '',
    });
    final script = _scriptContaining(parseHtml(response.body), 'vplayer');
    if (script.isEmpty) return const [];
    return _jwPlayerAll(this, script, base: mainUrl);
  }
}

/// StreamWish: a packed script (or jwplayer setup) holds the sources.
class StreamWishExtractor extends ExtractorApi {
  StreamWishExtractor({super.fetch, super.decode});

  @override
  String get name => 'Streamwish';
  @override
  String get mainUrl => 'https://streamwish.to';
  @override
  List<String> get aliases => const [
    'https://mwish.pro',
    'https://dwish.pro',
    'https://embedwish.com',
    'https://hgcloud.to',
    'https://wishembed.pro',
    'https://kswplayer.info',
    'https://wishfast.top',
    'https://streamwish.site',
    'https://sfastwish.com',
    'https://strwish.xyz',
    'https://strwish.com',
    'https://flaswish.com',
    'https://awish.pro',
    'https://obeywish.com',
    'https://jodwish.com',
    'https://swhoi.com',
    'https://multimovies.cloud',
    'https://uqloads.xyz',
    'https://doodporn.xyz',
    'https://cdnwish.com',
    'https://asnwish.com',
    'https://nekowish.my.id',
    'https://neko-stream.click',
    'https://swdyu.com',
    'https://wishonly.site',
    'https://playerwish.com',
    'https://streamhls.to',
    'https://hlswish.com',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final headers = <String, String>{
      'Accept': '*/*',
      'Connection': 'keep-alive',
      'Sec-Fetch-Dest': 'empty',
      'Sec-Fetch-Mode': 'cors',
      'Sec-Fetch-Site': 'cross-site',
      'Referer': '$mainUrl/',
      'Origin': '$mainUrl/',
    };
    final response = await send(_embedUrl(url), referer: referer);
    String script;
    if (getPacked(response.body) != null) {
      script = getAndUnpack(response.body);
    } else {
      final doc = parseHtml(response.body);
      script = _scriptContaining(doc, 'jwplayer("vplayer").setup(');
      if (script.isEmpty) script = _scriptContaining(doc, 'sources:');
    }
    if (script.isEmpty) return const [];
    return _jwPlayerAll(this, script, base: mainUrl, headers: headers);
  }

  String _embedUrl(String input) {
    if (input.contains('/f/')) return '$mainUrl/${input.split('/f/').last}';
    if (input.contains('/e/')) return '$mainUrl/${input.split('/e/').last}';
    return input;
  }
}

/// VidHidePro: a packed script (or jwplayer setup) holds the sources.
class VidHideProExtractor extends ExtractorApi {
  VidHideProExtractor({super.fetch, super.decode});

  @override
  String get name => 'VidHidePro';
  @override
  String get mainUrl => 'https://vidhidepro.com';
  @override
  List<String> get aliases => const [
    'https://ryderjet.com',
    'https://vidhidehub.com',
    'https://filelions.live',
    'https://filelions.online',
    'https://filelions.to',
    'https://kinoger.be',
    'https://vidhidevip.com',
    'https://vidhidepre.com',
    'https://smoothpre.com',
    'https://dhtpre.com',
    'https://peytonepre.com',
    'https://vidhide.com',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final headers = <String, String>{
      'Sec-Fetch-Dest': 'empty',
      'Sec-Fetch-Mode': 'cors',
      'Sec-Fetch-Site': 'cross-site',
      'Origin': mainUrl,
    };
    final response = await send(
      _embedUrl(url),
      headers: headers,
      referer: referer,
    );
    final script = getPacked(response.body) != null
        ? getAndUnpack(response.body)
        : _scriptContaining(parseHtml(response.body), 'sources:');
    if (script.isEmpty) return const [];
    return _jwPlayerAll(this, script, base: mainUrl, headers: headers);
  }

  String _embedUrl(String url) {
    if (url.contains('/d/')) return url.replaceFirst('/d/', '/v/');
    if (url.contains('/download/'))
      return url.replaceFirst('/download/', '/v/');
    if (url.contains('/file/')) return url.replaceFirst('/file/', '/v/');
    return url.replaceFirst('/f/', '/v/');
  }
}

/// Builds one site extractor with the fetcher/decoder the host supplies.
typedef SiteExtractorBuilder = ExtractorApi Function({
  ExtractorFetch? fetch,
  ExtractorDecode? decode,
});

/// The site extractors ported so far.
final List<SiteExtractorBuilder> siteExtractors = [
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      HubCloudExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      HubuCloudExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      StreamTapeExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      MixDropExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      FilemoonExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      DoodExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VoeExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      LuluStreamExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      StreamWishExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VidHideProExtractor(fetch: fetch, decode: decode),
];
