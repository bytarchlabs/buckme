// Site extractors ported from CloudStream's extractor library. Each one
// turns a host's watch/embed page into the direct stream links inside it,
// using only https GET/POST, regular expressions, JSON and the DOM.
//
// The JavaScript-only fallbacks (WebView interception) are not here: the app
// has no JavaScript engine. Everything the page serves as HTML, JSON or a
// packed script is handled.
//
// Five CloudStream extractors are not ported because they need machinery
// this app does not have: Streamplay and Vinovo (captcha solving), WatchSB
// (a WebView interceptor), Userload (JavaScript evaluation; its obfuscation
// strings were already lost in the CloudStream source) and YouTube
// (NewPipeExtractor, a JVM library).

import 'dart:convert';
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
    'https://hgplaycdn.com',
    'https://habetar.com',
    'https://yuguaab.com',
    'https://guxhag.com',
    'https://auvexiug.com',
    'https://xenolyzb.com',
    'https://haxloppd.com',
    'https://cavanhabg.com',
    'https://dumbalag.com',
    'https://uasopt.com',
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
    if (url.contains('/download/')) {
      return url.replaceFirst('/download/', '/v/');
    }
    if (url.contains('/file/')) return url.replaceFirst('/file/', '/v/');
    return url.replaceFirst('/f/', '/v/');
  }
}

/// Gdriveplayer: an AES-encrypted, packed player script holds the sources.
class GdriveplayerExtractor extends ExtractorApi {
  GdriveplayerExtractor({super.fetch, super.decode});

  @override
  String get name => 'Gdrive';
  @override
  String get mainUrl => 'https://gdriveplayer.to';
  @override
  List<String> get aliases => const [
    'https://databasegdriveplayer.co',
    'https://series.databasegdriveplayer.co',
    'https://gdriveplayerapi.com',
    'https://gdriveplayer.app',
    'https://gdriveplayer.fun',
    'https://gdriveplayer.io',
    'https://gdriveplayer.me',
    'https://gdriveplayer.biz',
    'https://gdriveplayer.org',
    'https://gdriveplayer.us',
    'https://gdriveplayer.co',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url));
    final packed = _scriptContaining(doc, 'eval(function(p,a,c,k,e,d)');
    if (packed.isEmpty) return const [];
    final eval = getAndUnpack(packed).replaceAll('\\', '');
    final data = group1(eval, r"data='(\S+?)'");
    if (data == null) return const [];
    final digits = group1(eval, 'null,[\'|"](\\w+)');
    if (digits == null) return const [];
    final joined = digits
        .split(RegExp(r'\D+'))
        .where((part) => part.isNotEmpty)
        .map((part) => String.fromCharCode(int.tryParse(part) ?? 0))
        .join();
    final password = group1(joined, r'var pass = "(\S+?)"');
    if (password == null) return const [];
    final key = await _decrypt(data, password);
    if (key == null) return const [];
    final sourceData = _between(key, 'sources:[', '],');
    final subData = _between(key, 'tracks:[', '],');
    final links = <ExtractorLink>[];
    final seen = <String>{};
    for (final match in RegExp(
      r'"file":"(\S+?)".*?res=(\d+)',
    ).allMatches(sourceData ?? '')) {
      final link = match.group(1) ?? '';
      final quality = match.group(2) ?? '';
      if (link.isEmpty || !seen.add(quality)) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: '${httpsify(link)}&res=$quality',
          quality: int.tryParse(quality),
          referer: mainUrl,
          headers: const {'Range': 'bytes=0-'},
        ),
      );
    }
    if (subData != null) {
      var marked = subData;
      for (final key in ['file', 'kind', 'label']) {
        marked = marked.replaceAll(RegExp('"?$key"?:'), '"$key":');
      }
      try {
        final tracks = decodeJson('[$marked]');
        if (tracks is List) {
          for (final track in tracks) {
            if (track is! Map) continue;
            final file = (track['file'] ?? '').toString();
            final label = (track['label'] ?? '').toString();
            if (file.isEmpty || label.isEmpty) continue;
            addSubtitle(
              ExtractorSubtitle(
                url: httpsify(file),
                label: label,
                kind: 'subtitles',
              ),
            );
          }
        }
      } catch (_) {}
    }
    return links;
  }

  Future<String?> _decrypt(String data, String password) async {
    final clear = await _cryptoAesJson(data, password, padding: false);
    if (clear == null) return null;
    return getAndUnpack(clear).replaceAll('\\', '');
  }
}

/// GUpload: a JSON player config holds the video URL.
class GUploadExtractor extends ExtractorApi {
  GUploadExtractor({super.fetch, super.decode});

  @override
  String get name => 'GUpload';
  @override
  String get mainUrl => 'https://gupload.xyz';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url, referer: referer);
    final configString = _between(page, 'const config = ', ';');
    if (configString == null) return const [];
    final videoUrl = _textAt(decodeJson(configString), ['videoUrl']);
    if (videoUrl.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: videoUrl,
        quality: qualityFromName(group1(videoUrl, r'/(\d+p)\.')),
      ),
    ];
  }
}

/// Gofile: the contents API lists every file of a folder with its direct
/// link.
class GofileExtractor extends ExtractorApi {
  GofileExtractor({super.fetch, super.decode});

  @override
  String get name => 'Gofile';
  @override
  String get mainUrl => 'https://gofile.io';

  static const String _mainApi = 'https://api.gofile.io';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = group1(url, r'/(?:\?c=|d/)([\da-zA-Z-]+)');
    if (id == null) return const [];
    final account = await send('$_mainApi/accounts', method: 'POST');
    final token = _textAt(_tryDecode(account.body), ['data', 'token']);
    if (token.isEmpty) return const [];
    final config = await fetchText('$mainUrl/dist/js/config.js');
    final wt = group1(config, 'appdata\\.wt\\s*=\\s*["\']([^"\']+)["\']') ?? '';
    if (wt.isEmpty) return const [];
    final contents = await send(
      '$_mainApi/contents/$id?contentFilter=&page=1&pageSize=1000'
      '&sortField=name&sortDirection=1',
      headers: {'Authorization': 'Bearer $token', 'X-Website-Token': wt},
    );
    final children = _at(_tryDecode(contents.body), ['data', 'children']);
    if (children is! Map) return const [];
    final links = <ExtractorLink>[];
    for (final file in children.values) {
      if (file is! Map) continue;
      final link = (file['link'] ?? '').toString();
      if (link.isEmpty || file['type'] != 'file') continue;
      final fileName = (file['name'] ?? '').toString();
      final size = int.tryParse('${file['size'] ?? 0}') ?? 0;
      links.add(
        ExtractorLink(
          source: name,
          name: '[Gofile] $fileName [${_formatBytes(size)}]',
          url: link,
          quality: qualityFromName(fileName),
          headers: {'Cookie': 'accountToken=$token'},
        ),
      );
    }
    return links;
  }

  static String _formatBytes(int bytes) {
    const mb = 1024 * 1024;
    const gb = mb * 1024;
    String round(double value) {
      final rounded = (value * 100).round() / 100;
      final intPart = rounded.truncate();
      final decPart = ((rounded - intPart) * 100).round();
      return '$intPart.${decPart.toString().padLeft(2, '0')}';
    }

    return bytes < gb ? '${round(bytes / mb)} MB' : '${round(bytes / gb)} GB';
  }
}

/// Filesim (Streamhide and friends): an iframe or packed script holds the
/// jwplayer setup.
class FilesimExtractor extends ExtractorApi {
  FilesimExtractor({super.fetch, super.decode});

  @override
  String get name => 'Filesim';
  @override
  String get mainUrl => 'https://files.im';
  @override
  List<String> get aliases => const [
    'https://multimoviesshg.com',
    'https://guccihide.com',
    'https://ahvsh.com',
    'https://moviesm4u.com',
    'https://streamhide.to',
    'https://streamhide.com',
    'https://movhide.pro',
    'https://ztreamhub.com',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    var response = await send(
      url.replaceFirst('/download/', '/e/'),
      referer: referer,
    );
    final iframe = attrOfNode(
      selectFirst(parseHtml(response.body), 'iframe'),
      'src',
    );
    if (iframe != null && iframe.isNotEmpty) {
      response = await send(
        fixUrl(iframe, response.url),
        headers: const {
          'Accept-Language': 'en-US,en;q=0.5',
          'Sec-Fetch-Dest': 'iframe',
        },
        referer: response.url,
      );
    }
    final script = getPacked(response.body) != null
        ? getAndUnpack(response.body)
        : _scriptContaining(parseHtml(response.body), 'sources:');
    if (script.isEmpty) return const [];
    return _jwPlayerAll(this, script, base: mainUrl);
  }
}

/// Flyfile: the streaming API assigns an HLS master playlist to a file id.
class FlyfileExtractor extends ExtractorApi {
  FlyfileExtractor({super.fetch, super.decode});

  @override
  String get name => 'FlyFile';
  @override
  String get mainUrl => 'https://flyfile.app';

  String get apiUrl => 'https://api.flyfile.app';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final videoId = url.split('/').last;
    final info = _tryDecode(
      await fetchText('$apiUrl/api/streaming/assign/$videoId'),
    );
    final streamUrl =
        '${_textAt(info, ['url'])}/hls/${_textAt(info, ['token'])}/master.m3u8';
    if (!streamUrl.startsWith('http')) return const [];
    return [
      ExtractorLink(source: name, name: name, url: streamUrl, isM3u8: true),
    ];
  }
}

/// Hxfile: every script is either packed or a jwplayer setup.
class HxfileExtractor extends ExtractorApi {
  HxfileExtractor({super.fetch, super.decode});

  @override
  String get name => 'Hxfile';
  @override
  String get mainUrl => 'https://hxfile.co';
  @override
  List<String> get aliases => const [
    'https://neonime.fun',
    'https://8njctn.neonime.net',
    'https://nontonanimeid.bio',
    'https://yufiles.com',
    'https://aico.pw',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url, referer: referer));
    final links = <ExtractorLink>[];
    for (final script in scriptTexts(doc)) {
      if (getPacked(script) != null) {
        links.addAll(_jwPlayerAll(this, getAndUnpack(script), base: mainUrl));
      } else if (script.contains('sources:') || script.contains('jwplayer(')) {
        links.addAll(_jwPlayerAll(this, script, base: mainUrl));
      }
    }
    return links;
  }
}

/// Streamhub: a packed eval block holds `sources: [{src: "..."}]`.
class StreamhubExtractor extends ExtractorApi {
  StreamhubExtractor({super.fetch, super.decode});

  @override
  String get name => 'Streamhub';
  @override
  String get mainUrl => 'https://streamhub.to';

  @override
  String getExtractorUrl(String id) => '$mainUrl/e/$id';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    final jsEval = group1(page, r'eval((.|\n)*?)</script>');
    if (jsEval == null) return const [];
    final unpacked = unpackPacker('eval$jsEval');
    if (unpacked == null) return const [];
    final link = group1(unpacked, r'sources:\[\{src:"(.*?)"');
    if (link == null || link.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: link)];
  }
}

/// Streamlare / Slmaxed: one JSON POST returns every stream of the video.
class StreamlareExtractor extends ExtractorApi {
  StreamlareExtractor({super.fetch, super.decode});

  @override
  String get name => 'Streamlare';
  @override
  String get mainUrl => 'https://slmaxed.com';
  @override
  List<String> get aliases => const ['https://streamlare.com'];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = group1(url, r'/e/([^/]*)');
    if (id == null) return const [];
    final response = await send(
      '$mainUrl/api/video/stream/get',
      method: 'POST',
      headers: const {'content-type': 'application/json'},
      body: '{"id":"$id"}',
    );
    final result = _at(_tryDecode(response.body), ['result']);
    if (result is! Map) return const [];
    final links = <ExtractorLink>[];
    for (final entry in result.values) {
      final file = _textAt(entry, ['file']);
      if (file.isEmpty) continue;
      final label = _textAt(entry, ['label']);
      final type = _textAt(entry, ['type']).toLowerCase();
      links.add(
        ExtractorLink(
          source: name,
          name: label.isEmpty ? name : label,
          url: file,
          quality: int.tryParse(label.replaceAll('p', '').trim()),
          referer: url,
          isM3u8: type.contains('hls'),
        ),
      );
    }
    return links;
  }
}

/// Uqload: a `sources:` line holds the file.
class UqloadExtractor extends ExtractorApi {
  UqloadExtractor({super.fetch, super.decode});

  @override
  String get name => 'Uqload';
  @override
  String get mainUrl => 'https://www.uqload.com';
  @override
  List<String> get aliases => const [
    'https://uqload.com',
    'https://uqload.co',
    'https://uqload.cx',
    'https://uqload.bz',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    final link = firstMatch(
      page,
      r'sources:.*?"(https?[^"]+)"',
      dotAll: false,
    )?.group(1);
    if (link == null || link.isEmpty) return const [];
    return [
      ExtractorLink(source: name, name: name, url: link, referer: '$mainUrl/'),
    ];
  }
}

/// Acefile: the player script names a service and a signed server URL.
class AcefileExtractor extends ExtractorApi {
  AcefileExtractor({super.fetch, super.decode});

  @override
  String get name => 'Acefile';
  @override
  String get mainUrl => 'https://acefile.co';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = group1(url, r'/(?:d|download|player|f|file)/(\w+)');
    if (id == null) return const [];
    final script = getAndUnpack(await fetchText('$mainUrl/player/$id'));
    final service = group1(script, 'service\\s*=\\s*[\'"]([^\'"]+)');
    var serverUrl = group1(script, r'''['"](\S+check&id\S+?)['"]''');
    if (serverUrl == null) return const [];
    serverUrl = serverUrl.replaceAll('"+service+"', service ?? '');
    final video = _textAt(
      _tryDecode(await fetchText(serverUrl, referer: '$mainUrl/')),
      ['data'],
    );
    if (video.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: video)];
  }
}

/// Dailymotion: the player metadata JSON lists the HLS qualities and the
/// subtitle tracks.
class DailymotionExtractor extends ExtractorApi {
  DailymotionExtractor({super.fetch, super.decode});

  @override
  String get name => 'Dailymotion';
  @override
  String get mainUrl => 'https://www.dailymotion.com';
  @override
  List<String> get aliases => const ['https://geo.dailymotion.com'];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    var embedUrl = url;
    if (!url.contains('/embed/') && !url.contains('/video/')) {
      if (!url.contains('geo.dailymotion.com')) return const [];
      embedUrl = '$mainUrl/embed/video/${url.split('video=').last}';
    }
    final path = Uri.parse(embedUrl).path;
    final id = path.split('/video/').length > 1
        ? path.split('/video/').last
        : '';
    if (!RegExp(r'^[kx][a-zA-Z0-9]+$').hasMatch(id)) return const [];
    final meta = _tryDecode(
      await fetchText('$mainUrl/player/metadata/video/$id', referer: embedUrl),
    );
    final links = <ExtractorLink>[];
    final auto = _at(meta, ['qualities', 'auto']);
    if (auto is List) {
      for (final quality in auto) {
        final videoUrl = _textAt(quality, ['url']);
        if (videoUrl.isEmpty || !videoUrl.contains('.m3u8')) continue;
        links.add(
          ExtractorLink(source: name, name: name, url: videoUrl, isM3u8: true),
        );
      }
    }
    final data = _at(meta, ['subtitles', 'data']);
    if (data is Map) {
      for (final sub in data.values) {
        final label = _textAt(sub, ['label']);
        final urls = _at(sub, ['urls']);
        if (urls is! List) continue;
        for (final subUrl in urls) {
          if (subUrl is! String || subUrl.isEmpty) continue;
          addSubtitle(
            ExtractorSubtitle(url: subUrl, label: label, language: label),
          );
        }
      }
    }
    return links;
  }
}

/// Embedgram: the last <source> of the video holds the file and its title.
class EmbedgramExtractor extends ExtractorApi {
  EmbedgramExtractor({super.fetch, super.decode});

  @override
  String get name => 'Embedgram';
  @override
  String get mainUrl => 'https://embedgram.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url, referer: referer));
    final sources = selectAll(doc, 'video source');
    final source = sources.isEmpty ? null : sources.last;
    final link = attrOfNode(source, 'src') ?? '';
    if (link.isEmpty) return const [];
    final quality = attrOfNode(source, 'title');
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: httpsify(link),
        quality: qualityFromName(quality),
        referer: '$mainUrl/',
        headers: const {'Range': 'bytes=0-'},
      ),
    ];
  }
}

/// Evoload: a captcha token and pass unlock the SecurePlayer endpoint.
class EvoloadExtractor extends ExtractorApi {
  EvoloadExtractor({super.fetch, super.decode});

  @override
  String get name => 'Evoload';
  @override
  String get mainUrl => 'https://www.evoload.io';
  @override
  List<String> get aliases => const ['https://evoload.io'];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = url.split('/').last;
    final token = await fetchText('https://csrv.evosrv.com/captcha?m412548=');
    final js = await fetchText('https://cd2.evosrv.com/html/jsx/e.jsx');
    final head = js.length > 300 ? js.substring(0, 300) : js;
    final pass = _between(head, "captcha_pass = '", "'");
    if (pass == null) return const [];
    final response = await postForm('https://evoload.io/SecurePlayer', {
      'code': id,
      'csrv_token': token,
      'pass': pass,
    });
    final link = group1(response.body, 'src":"(.*?)"');
    if (link == null || link.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: link, referer: url)];
  }
}

/// Fastream: every packed script holds a jwplayer setup.
class FastreamExtractor extends ExtractorApi {
  FastreamExtractor({super.fetch, super.decode});

  @override
  String get name => 'Fastream';
  @override
  String get mainUrl => 'https://fastream.to';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    String page;
    if (RegExp('emb.html.*fastream').hasMatch(url)) {
      final id = group1(url, r'emb.html\?(.*)=') ?? '';
      final response = await postForm(
        '$mainUrl/dl',
        {'op': 'embed', 'file_code': id, 'auto': '1'},
        headers: const {'Referer': 'https://fastream.to/'},
      );
      page = response.body;
    } else {
      page = await fetchText(url, referer: url);
    }
    final links = <ExtractorLink>[];
    for (final script in scriptTexts(parseHtml(page))) {
      if (getPacked(script) == null) continue;
      links.addAll(_jwPlayerAll(this, getAndUnpack(script), base: mainUrl));
    }
    return links;
  }
}

/// Filegram: the embed page's packed script holds the player setup.
class FilegramExtractor extends ExtractorApi {
  FilegramExtractor({super.fetch, super.decode});

  @override
  String get name => 'Filegram';
  @override
  String get mainUrl => 'https://filegram.to';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final videoId =
        (url.startsWith(mainUrl)
                ? url.substring(mainUrl.length)
                : url.split('/').last)
            .replaceFirst(RegExp(r'^/+'), '');
    final embedUrl = url.contains('/embed-') ? url : '$mainUrl/embed-$videoId';
    final doc = parseHtml(await fetchText(embedUrl, referer: referer));
    final packed = _scriptContaining(doc, 'eval(function(p,a,c,k,e,d)');
    if (packed.isEmpty) return const [];
    return _jwPlayerAll(
      this,
      getAndUnpack(packed),
      base: mainUrl,
      headers: <String, String>{
        'Accept': '*/*',
        'Accept-language': 'en-US,en;q=0.9',
        'Origin': mainUrl,
        'Sec-Fetch-Dest': 'empty',
        'Sec-Fetch-Mode': 'cors',
        'Sec-Fetch-Site': 'same-site',
      },
    );
  }
}

/// Firestream: a token blob is exchanged for the signed video URL.
class FirestreamExtractor extends ExtractorApi {
  FirestreamExtractor({super.fetch, super.decode});

  @override
  String get name => 'Firestream';
  @override
  String get mainUrl => 'https://firestream.to';
  @override
  List<String> get aliases => const ['https://firestream.site'];

  @override
  String getExtractorUrl(String id) => '$mainUrl/e/$id';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = url
        .replaceFirst(RegExp(r'/$'), '')
        .split('/')
        .last
        .split('?')
        .first;
    final doc = parseHtml(await fetchText(getExtractorUrl(id)));
    final token = textOf(selectFirst(doc, 'script[id="token-blob"]'));
    if (token.isEmpty) return const [];
    final response = await postJson('$mainUrl/api/videos/$id/resolve', {
      'blob': token,
    });
    final signed = _textAt(_tryDecode(response.body), ['signedVideoUrl']);
    if (signed.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: signed)];
  }
}

/// GamoVideo: the first script with a jwplayer setup holds the sources.
class GamoVideoExtractor extends ExtractorApi {
  GamoVideoExtractor({super.fetch, super.decode});

  @override
  String get name => 'GamoVideo';
  @override
  String get mainUrl => 'https://gamovideo.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url, referer: referer));
    for (final script in scriptTexts(doc)) {
      if (!_canParseJwScript(script)) continue;
      return _jwPlayerAll(this, script, base: mainUrl);
    }
    return const [];
  }
}

/// Hexload: a data dictionary becomes the download form, whose JSON answer
/// holds the file URL.
class HexloadExtractor extends ExtractorApi {
  HexloadExtractor({super.fetch, super.decode});

  @override
  String get name => 'Hexload';
  @override
  String get mainUrl => 'https://hexload.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    final data = _between(page, 'data: {', 'success');
    if (data == null) return const [];
    final fields = <String, String>{};
    for (final match in RegExp(
      '(\\w+):\\s*[\'"](\\w+)[\'"]',
    ).allMatches(data)) {
      fields[match.group(1)!] = match.group(2)!;
    }
    final response = await postForm('$mainUrl/download', fields);
    final stream = _textAt(_tryDecode(response.body), ['result', 'url']);
    if (stream.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: stream)];
  }
}

/// Jeniusplay: a hashed POST returns the HLS source; packed scripts hold the
/// rest.
class JeniusplayExtractor extends ExtractorApi {
  JeniusplayExtractor({super.fetch, super.decode});

  @override
  String get name => 'Jeniusplay';
  @override
  String get mainUrl => 'https://jeniusplay.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url, referer: '$mainUrl/'));
    final last = url.split('/').last;
    final hash = last.contains('data=') ? last.split('data=').last : last;
    final response = await postForm(
      '$mainUrl/player/index.php?data=$hash&do=getVideo',
      {'hash': hash, 'r': referer ?? ''},
      referer: url,
      headers: const {'X-Requested-With': 'XMLHttpRequest'},
    );
    final m3uLink = _textAt(_tryDecode(response.body), ['videoSource']);
    final links = m3uLink.isEmpty
        ? <ExtractorLink>[]
        : await resolveM3u8(m3uLink, name: name, referer: url);
    for (final script in scriptTexts(doc)) {
      if (getPacked(script) == null) continue;
      links.addAll(_jwPlayerAll(this, getAndUnpack(script), base: mainUrl));
    }
    return links;
  }
}

/// Linkbox: two JSON APIs turn a share token into the file's resolutions.
class LinkboxExtractor extends ExtractorApi {
  LinkboxExtractor({super.fetch, super.decode});

  @override
  String get name => 'Linkbox';
  @override
  String get mainUrl => 'https://www.linkbox.to';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final token = group1(url, r'(?:/f/|/file/|\?id=)(\w+)');
    if (token == null) return const [];
    final list = _tryDecode(
      await fetchText(
        '$mainUrl/api/file/share_out_list/'
        '?sortField=utime&sortAsc=0&pageNo=1&pageSize=50&shareToken=$token',
      ),
    );
    final id = _textAt(list, ['data', 'itemId']);
    if (id.isEmpty) return const [];
    final detail = _tryDecode(
      await fetchText('$mainUrl/api/file/detail?itemId=$id', referer: url),
    );
    final resolutions = _at(detail, ['data', 'itemInfo', 'resolutionList']);
    if (resolutions is! List) return const [];
    final links = <ExtractorLink>[];
    for (final link in resolutions) {
      final linkUrl = _textAt(link, ['url']);
      if (linkUrl.isEmpty) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: linkUrl,
          quality: qualityFromName(_textAt(link, ['resolution'])),
          referer: url,
        ),
      );
    }
    return links;
  }
}

/// MailRu: the video metadata lists every rendition; the video key cookie is
/// required to play them.
class MailRuExtractor extends ExtractorApi {
  MailRuExtractor({super.fetch, super.decode});

  @override
  String get name => 'MailRu';
  @override
  String get mainUrl => 'https://my.mail.ru';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final vidId = url.split('video/embed/').last.trim();
    final response = await send('$mainUrl/+/video/meta/$vidId', referer: url);
    final videoKey = response.cookies['video_key'] ?? '';
    final data = _tryDecode(response.body);
    final videos = _at(data, ['videos']);
    if (videos is! List) return const [];
    final links = <ExtractorLink>[];
    for (final video in videos) {
      var videoUrl = _textAt(video, ['url']);
      if (videoUrl.isEmpty) continue;
      if (videoUrl.startsWith('//')) videoUrl = 'https:$videoUrl';
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: videoUrl,
          quality: qualityFromName(_textAt(video, ['key'])),
          referer: url,
          headers: {'Cookie': 'video_key=$videoKey'},
          isM3u8: true,
        ),
      );
    }
    return links;
  }
}

/// Maxstream: a packed script holds the HLS source.
class MaxstreamExtractor extends ExtractorApi {
  MaxstreamExtractor({super.fetch, super.decode});

  @override
  String get name => 'Maxstream';
  @override
  String get mainUrl => 'https://maxstream.video';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    final packed = group1(page, 'cript">eval((.|\\n)*?)</script>');
    if (packed == null) return const [];
    final unpacked = unpackPacker('eval$packed');
    if (unpacked == null) return const [];
    final extracted = group1(unpacked, 'src:"((.|\\n)*?)",type');
    if (extracted == null || extracted.isEmpty) return const [];
    return resolveM3u8(
      extracted,
      name: name,
      referer: url,
      headers: {'referer': url},
    );
  }
}

/// Moviehab: the player's source redirects to the HLS stream.
class MoviehabExtractor extends ExtractorApi {
  MoviehabExtractor({super.fetch, super.decode});

  @override
  String get name => 'Moviehab';
  @override
  String get mainUrl => 'https://play.moviehab.com';
  @override
  List<String> get aliases => const ['https://play.moviehab.asia'];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    final doc = parseHtml(page);
    final player = selectFirst(doc, 'video#player');
    if (player == null) return const [];
    final src = attrOfNode(selectFirst(player, 'source'), 'src') ?? '';
    if (src.isEmpty) return const [];
    final link = (await send('$mainUrl/$src', referer: url)).url;
    final links = await resolveM3u8(link, name: name, referer: url);
    final sub = group1(page, 'src["|\'],\\s["|\'](\\S+)["|\']\\)');
    if (sub != null && sub.isNotEmpty) {
      final label = attrOfNode(selectFirst(player, 'track'), 'label') ?? '';
      addSubtitle(
        ExtractorSubtitle(url: '$mainUrl/$sub', label: label, language: label),
      );
    }
    return links;
  }
}

/// Mp4Upload: the unpacked player script holds the file and its height.
class Mp4UploadExtractor extends ExtractorApi {
  Mp4UploadExtractor({super.fetch, super.decode});

  @override
  String get name => 'Mp4Upload';
  @override
  String get mainUrl => 'https://www.mp4upload.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = group1(url, r'mp4upload\.com/(embed-|)([A-Za-z0-9]*)', group: 2);
    final realUrl = id == null ? url : '$mainUrl/embed-$id.html';
    final response = await fetchText(realUrl);
    final unpacked = getAndUnpack(response);
    final lower = unpacked.toLowerCase();
    final quality = lower.contains(' height=')
        ? int.tryParse(lower.split(' height=').last.split(' ').first)
        : null;
    var link = group1(unpacked, r'player\.src\("(.*?)"');
    link ??= group1(unpacked, r'player\.src\([\w\W]*src: "(.*?)"');
    if (link == null || link.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: link,
        quality: quality,
        referer: url,
      ),
    ];
  }
}

/// Mvidoo: a hex-encoded array is reversed and joined into the player HTML.
class MvidooExtractor extends ExtractorApi {
  MvidooExtractor({super.fetch, super.decode});

  @override
  String get name => 'Mvidoo';
  @override
  String get mainUrl => 'https://mvidoo.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url, referer: referer);
    final raw = group1(page, r'\{var\s*[^\s]+\s*=\s*(\[[^\]]+])');
    if (raw == null) return const [];
    final data = raw
        .substring(1, raw.length - 1)
        .replaceAll('"', '')
        .replaceAll(r'\x', '')
        .split(',')
        .map((part) {
          try {
            return utf8.decode(hexToBytes(part));
          } catch (_) {
            return '';
          }
        })
        .toList()
        .reversed
        .join();
    final link = group1(data, 'source\\s*src="([^"]+)');
    if (link == null || link.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: link,
        referer: '$mainUrl/',
        headers: const {'Range': 'bytes=0-'},
      ),
    ];
  }
}

/// Odnoklassniki / OK.ru: the embed page lists the videos as JSON.
class OdnoklassnikiExtractor extends ExtractorApi {
  OdnoklassnikiExtractor({super.fetch, super.decode});

  @override
  String get name => 'Odnoklassniki';
  @override
  String get mainUrl => 'https://odnoklassniki.ru';
  @override
  List<String> get aliases => const ['https://ok.ru', 'https://m.ok.ru'];

  static const Map<String, String> _headers = {
    'Accept': '*/*',
    'Connection': 'keep-alive',
    'Sec-Fetch-Dest': 'empty',
    'Sec-Fetch-Mode': 'cors',
    'Sec-Fetch-Site': 'cross-site',
  };

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final embedUrl = url.replaceFirst('/video/', '/videoembed/');
    var page = await fetchText(
      embedUrl,
      headers: {..._headers, 'Origin': mainUrl},
    );
    page = page
        .replaceAll(r'\&quot;', '"')
        .replaceAll(r'\\', r'\')
        .replaceAllMapped(
          RegExp(r'\\u([0-9A-Fa-f]{4})'),
          (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
        );
    final videosStr = group1(page, r'"videos":(\[[^\]]*])');
    if (videosStr == null) return const [];
    final videos = _tryDecode(videosStr);
    if (videos is! List) return const [];
    final links = <ExtractorLink>[];
    for (final video in videos) {
      var videoUrl = _textAt(video, ['url']);
      if (videoUrl.isEmpty) continue;
      if (videoUrl.startsWith('//')) videoUrl = 'https:$videoUrl';
      final quality = _textAt(video, ['name'])
          .toUpperCase()
          .replaceAll('MOBILE', '144p')
          .replaceAll('LOWEST', '240p')
          .replaceAll('LOW', '360p')
          .replaceAll('SD', '480p')
          .replaceAll('HD', '720p')
          .replaceAll('FULL', '1080p')
          .replaceAll('QUAD', '1440p')
          .replaceAll('ULTRA', '4k');
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: videoUrl,
          quality: qualityFromName(quality),
          referer: '$mainUrl/',
          headers: {..._headers, 'Origin': mainUrl},
        ),
      );
    }
    return links;
  }
}

/// PeaceMakerst / HDStreamAble: a hashed POST returns the player sources.
class PeaceMakerstExtractor extends ExtractorApi {
  PeaceMakerstExtractor({super.fetch, super.decode});

  @override
  String get name => 'PeaceMakerst';
  @override
  String get mainUrl => 'https://peacemakerst.com';
  @override
  List<String> get aliases => const ['https://hdstreamable.com'];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final extRef = referer ?? '';
    final response = await postForm(
      '$url?do=getVideo',
      {'hash': url.split('video/').last, 'r': extRef, 's': ''},
      referer: extRef,
      headers: const {
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'X-Requested-With': 'XMLHttpRequest',
      },
    );
    String? m3uLink;
    if (response.body.contains(r'teve2.com.tr\/embed\/')) {
      final id = response.body
          .split(r'teve2.com.tr\/embed\/')
          .last
          .split('"')
          .first;
      final teve2 = _tryDecode(
        await fetchText(
          'https://www.teve2.com.tr/action/media/$id',
          referer: 'https://www.teve2.com.tr/embed/$id',
        ),
      );
      m3uLink =
          '${_textAt(teve2, ['Media', 'Link', 'ServiceUrl'])}//'
          '${_textAt(teve2, ['Media', 'Link', 'SecurePath'])}';
    } else {
      final sources = _at(_tryDecode(response.body), ['videoSources']);
      if (sources is List && sources.isNotEmpty) {
        m3uLink = _textAt(sources.last, ['file']);
      }
    }
    if (m3uLink == null || m3uLink.isEmpty) return const [];
    return [
      ExtractorLink(source: name, name: name, url: m3uLink, referer: extRef),
    ];
  }
}

/// Voxzer: the list page holds an HLS URL.
class PlayerVoxzerExtractor extends ExtractorApi {
  PlayerVoxzerExtractor({super.fetch, super.decode});

  @override
  String get name => 'Voxzer';
  @override
  String get mainUrl => 'https://player.voxzer.org';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final listUrl = url.replaceFirst('/view/', '/list/');
    final page = await fetchText(listUrl, referer: url);
    final match = RegExp(r'(https?:)?//.*\.m3u8').firstMatch(page);
    final listM3 = match?.group(0);
    if (listM3 == null || !listM3.contains('m3u8')) return const [];
    final headers = (await send(url)).headers;
    return resolveM3u8(listM3, name: name, referer: url, headers: headers);
  }
}

/// PlayLt: a script holds the user and file ids used by the API.
class PlayLtExtractor extends ExtractorApi {
  PlayLtExtractor({super.fetch, super.decode});

  @override
  String get name => 'PlayLt';
  @override
  String get mainUrl => 'https://play.playlt.xyz';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url, referer: referer));
    String bodyText = '';
    for (final script in selectAll(doc, 'script')) {
      final text = script.outerHtml;
      if (text.contains('var idUser')) {
        bodyText = text;
        break;
      }
    }
    if (bodyText.isEmpty) return const [];
    final idUser =
        firstMatch(
          bodyText,
          r'(?<=var idUser = ")(.*)(?=";)',
          dotAll: false,
        )?.group(0) ??
        '';
    final idFile =
        firstMatch(
          bodyText,
          r'(?<=var idfile = ")(.*)(?=";)',
          dotAll: false,
        )?.group(0) ??
        '';
    if (idUser.isEmpty || idFile.isEmpty) return const [];
    final data = await postForm(
      'https://api-plhq.playlt.xyz/apiv5/$idUser/$idFile',
      {'referrer': referer ?? mainUrl, 'typeend': 'html'},
      headers: {
        'Origin': mainUrl,
        'Referer': mainUrl,
        'Sec-Fetch-Site': 'same-site',
        'Sec-Fetch-Mode': 'cors',
        'Sec-Fetch-Dest': 'empty',
      },
    );
    if (!data.isOk) return const [];
    final linkUrl = _textAt(_tryDecode(data.body), ['data']);
    if (linkUrl.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: linkUrl,
        referer: url,
        isM3u8: true,
      ),
    ];
  }
}

/// Playmate: one JSON POST returns the stream.
class PlaymateExtractor extends ExtractorApi {
  PlaymateExtractor({super.fetch, super.decode});

  @override
  String get name => 'Playmate';
  @override
  String get mainUrl => 'https://playmate.to';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = url.split('/').last;
    final response = await postJson(
      '$mainUrl/api/s',
      {'c': id, 'd': 'web'},
      headers: const {
        'User-Agent':
            'Mozilla/5.0 (X11; Linux x86_64; rv:153.0) '
            'Gecko/20100101 Firefox/153.0',
      },
    );
    final stream = _textAt(_tryDecode(response.body), ['sx']);
    if (stream.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: stream, isM3u8: true)];
  }
}

/// Rabbitstream / Dokicloud: the sources are AES-encrypted with a key from a
/// remote list.
class RabbitstreamExtractor extends ExtractorApi {
  RabbitstreamExtractor({super.fetch, super.decode});

  @override
  String get name => 'Rabbitstream';
  @override
  String get mainUrl => 'https://rabbitstream.net';
  @override
  List<String> get aliases => const ['https://dokicloud.one'];

  String get embed => 'ajax/embed-4';
  String get keyUrl =>
      'https://raw.githubusercontent.com/eatmynerds/key/e4/key.txt';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = url.split('/').last.split('?').first;
    final response = await fetchText(
      '$mainUrl/$embed/getSources?id=$id',
      referer: mainUrl,
      headers: {'X-Requested-With': 'XMLHttpRequest'},
    );
    final json = _tryDecode(response);
    final rawSources = _at(json, ['sources']);
    final encrypted = _at(json, ['encrypted']);
    final tracks = _at(json, ['tracks']);
    List<dynamic>? sources;
    if (rawSources is! String || encrypted == false) {
      if (rawSources is List) sources = rawSources;
    } else {
      final pair = await extractRealKey(rawSources);
      final decrypted = _tryDecode(await _decrypt(pair.$2, pair.$1));
      if (decrypted is List) sources = decrypted;
    }
    final links = <ExtractorLink>[];
    for (final source in sources ?? const <dynamic>[]) {
      final file = _textAt(source, ['file']);
      if (file.isEmpty) continue;
      links.addAll(await resolveM3u8(file, name: name, referer: '$mainUrl/'));
    }
    if (tracks is List) {
      for (final track in tracks) {
        final label = _textAt(track, ['label']);
        final file = _textAt(track, ['file']);
        if (label.isEmpty || file.isEmpty) continue;
        addSubtitle(
          ExtractorSubtitle(
            url: file,
            label: label,
            language: label,
            kind: 'subtitles',
          ),
        );
      }
    }
    return links;
  }

  Future<(String, String)> extractRealKey(String sources) async {
    final rawKeys = _tryDecode(await fetchText(keyUrl));
    if (rawKeys is! List) return ('', sources);
    final bytes = <int>[];
    for (final value in rawKeys) {
      bytes.add(int.tryParse('$value') ?? 0);
    }
    return (bytesToBase64(bytes), sources);
  }

  Future<String> _decrypt(String input, String key) async {
    final raw = base64ToBytes(input);
    if (raw.length < 16) return '';
    final salt = raw.sublist(8, 16);
    final secret = utf8.encode(key);
    var current = md5Bytes(<int>[...secret, ...salt]);
    final generated = <int>[...current];
    while (generated.length < 48) {
      current = md5Bytes(<int>[...current, ...secret, ...salt]);
      generated.addAll(current);
    }
    final keyBytes = generated.sublist(0, 32);
    final ivBytes = generated.sublist(32, 48);
    final cipherData = base64ToBytes(input);
    final encrypted = cipherData.sublist(16);
    final clear = await aesCbcDecrypt(
      encrypted,
      keyBytes,
      ivBytes,
      padding: true,
    );
    return utf8.decode(clear, allowMalformed: true);
  }
}

/// Megacloud: Rabbitstream with the key indices read from the player script.
class MegacloudExtractor extends RabbitstreamExtractor {
  MegacloudExtractor({super.fetch, super.decode});

  @override
  String get name => 'Megacloud';
  @override
  String get mainUrl => 'https://megacloud.tv';
  @override
  List<String> get aliases => const [];
  @override
  String get embed => 'embed-2/ajax/e-1';
  String get scriptUrl => '$mainUrl/js/player/a/prod/e1-player.min.js';

  @override
  Future<(String, String)> extractRealKey(String sources) async {
    final rawKeys = await _getKeys();
    final sourcesArray = sources.split('');
    var extractedKey = '';
    var currentIndex = 0;
    for (final index in rawKeys) {
      final start = index[0] + currentIndex;
      final end = start + index[1];
      for (var i = start; i < end; i++) {
        if (i < 0 || i >= sourcesArray.length) break;
        extractedKey += sourcesArray[i];
        sourcesArray[i] = ' ';
      }
      currentIndex += index[1];
    }
    return (extractedKey, sourcesArray.join().replaceAll(' ', ''));
  }

  Future<List<List<int>>> _getKeys() async {
    final script = await fetchText(scriptUrl);
    String matchingKey(String value) {
      final match = RegExp(',$value=((?:0x)?([0-9a-fA-F]+))')
          .firstMatch(script);
      final found = match?.group(1)?.replaceFirst('0x', '');
      if (found == null) throw StateError('Failed to match the key');
      return found;
    }

    final regex = RegExp(
      r'case\s*0x[0-9a-f]+:(?![^;]*=partKey)\s*\w+\s*=\s*(\w+)\s*,\s*\w+\s*=\s*(\w+);',
    );
    final pairs = <List<int>>[];
    for (final match in regex.allMatches(script)) {
      try {
        pairs.add([
          int.parse(matchingKey(match.group(1)!), radix: 16),
          int.parse(matchingKey(match.group(2)!), radix: 16),
        ]);
      } catch (_) {}
    }
    return pairs;
  }
}

/// RapidVid: the file is hex-encoded (sometimes inside a double-packed
/// script).
class RapidVidExtractor extends ExtractorApi {
  RapidVidExtractor({super.fetch, super.decode});

  @override
  String get name => 'RapidVid';
  @override
  String get mainUrl => 'https://rapidvid.net';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final extRef = referer ?? '';
    final page = await fetchText(url, referer: extRef);
    final seen = <String>{};
    for (final match in allMatches(
      page,
      r'captions","file":"([^"]+)","label":"([^"]+)"',
    )) {
      final subUrl = match.group(1) ?? '';
      final label = match.group(2) ?? '';
      if (subUrl.isEmpty || !seen.add(subUrl)) continue;
      addSubtitle(
        ExtractorSubtitle(
          url: fixUrl(subUrl.replaceAll('\\', ''), url),
          label: label,
          language: label,
        ),
      );
    }
    String? decoded;
    final extracted = firstMatch(
      page,
      r'file": "(.*)",',
      dotAll: false,
    )?.group(1);
    if (extracted != null) {
      final bytes = <int>[];
      for (final part in extracted.split(r'\x')) {
        if (part.isEmpty) continue;
        final value = int.tryParse(part, radix: 16);
        if (value == null) return const [];
        bytes.add(value);
      }
      decoded = utf8.decode(bytes, allowMalformed: true);
    } else {
      final evalSetup = group1(
        page,
        r'\};\s*(eval\(function[\s\S]*?)var played = \d+;',
      );
      if (evalSetup == null) return const [];
      final setup = getAndUnpack(getAndUnpack(evalSetup))
          .replaceAll(r'\\', r'\');
      final value = group1(
        setup,
        r'file":"(.*)","label',
      )?.replaceAll(r'\\x', '');
      if (value == null) return const [];
      final bytes = <int>[];
      for (var i = 0; i + 1 < value.length; i += 2) {
        final parsed = int.tryParse(value.substring(i, i + 2), radix: 16);
        if (parsed == null) return const [];
        bytes.add(parsed);
      }
      decoded = utf8.decode(bytes, allowMalformed: true);
    }
    if (decoded.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: decoded,
        referer: extRef,
        isM3u8: true,
      ),
    ];
  }
}

/// SBPlay: every table row's download button resolves to a direct file.
class SBPlayExtractor extends ExtractorApi {
  SBPlayExtractor({super.fetch, super.decode});

  @override
  String get name => 'SBPlay';
  @override
  String get mainUrl => 'https://sbplay.one';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url, referer: referer);
    final doc = parseHtml(page);
    final links = <ExtractorLink>[];
    for (final item in selectAll(doc, 'table > tbody > tr > td > a')) {
      final onclick = attrOfNode(item, 'onclick') ?? '';
      final label = textOf(item);
      final match = RegExp(r"download_video\('(.*?)','(.*?)','(.*?)'\)")
          .firstMatch(onclick);
      if (match == null) continue;
      final id = match.group(1)!;
      final mode = match.group(2)!;
      final hash = match.group(3)!;
      final href =
          'https://sbplay.one/dl?op=download_orig&id=$id&mode=$mode&hash=$hash';
      final hrefResponse = await fetchText(href);
      await send(
        'https://sbplay.one/?op=notifications&open=&_='
        '${DateTime.now().millisecondsSinceEpoch}',
        referer: href,
      );
      final hrefDoc = parseHtml(hrefResponse);
      final spanHref = attrOfNode(selectFirst(hrefDoc, 'span > a'), 'href');
      if (spanHref != null) {
        links.add(
          ExtractorLink(source: name, name: '$name - $label', url: spanHref),
        );
        continue;
      }
      final fields = formFields(hrefResponse);
      if (fields.isEmpty) continue;
      final action = attrOf(hrefResponse, 'form', 'action') ?? href;
      final post = await postForm(fixUrl(action, href), fields, referer: href);
      final postDoc = parseHtml(post.body);
      final download = attrOfNode(
        selectFirst(postDoc, 'a.downloadbtn'),
        'href',
      );
      if (download != null && download.isNotEmpty) {
        links.add(
          ExtractorLink(source: name, name: '$name - $label', url: download),
        );
        continue;
      }
      final span2 = attrOfNode(selectFirst(postDoc, 'span > a'), 'href');
      if (span2 != null && span2.startsWith('https://')) {
        links.add(
          ExtractorLink(source: name, name: '$name - $label', url: span2),
        );
      }
    }
    return links;
  }
}

/// Secvideo1 / Fsst / Csst / Dsst: scripts list the files and subtitles.
class SecvideoOnlineExtractor extends ExtractorApi {
  SecvideoOnlineExtractor({super.fetch, super.decode});

  @override
  String get name => 'Secvideo1';
  @override
  String get mainUrl => 'https://secvideo1.online';
  @override
  List<String> get aliases => const [
    'https://fsst.online',
    'https://csst.online',
    'https://dsst.online',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url, referer: referer));
    final links = <ExtractorLink>[];
    for (final script in selectAll(doc, 'script')) {
      final text = textOf(script);
      final files = <String>{};
      for (final match in allMatches(text, r'file:\s*"(.*)"')) {
        files.addAll((match.group(1) ?? '').split(','));
      }
      for (final file in files) {
        final label = firstMatch(file, r'\[(.*?)\](.*)');
        if (label == null) continue;
        links.add(
          ExtractorLink(
            source: name,
            name: name,
            url: label.group(2) ?? '',
            quality: int.tryParse((label.group(1) ?? '').replaceAll('p', '')),
          ),
        );
      }
      final subtitles = <String>{};
      for (final match in allMatches(text, r'subtitle:\s*"(.*)"')) {
        subtitles.addAll((match.group(1) ?? '').split(','));
      }
      for (final subtitle in subtitles) {
        final label = firstMatch(subtitle, r'\[(.*?)\](.*)');
        if (label == null) continue;
        addSubtitle(
          ExtractorSubtitle(
            url: label.group(2) ?? '',
            label: label.group(1) ?? '',
            language: label.group(1) ?? '',
          ),
        );
      }
    }
    return links;
  }
}

/// Seen: a JSON config script holds the stream URL.
class SeenStExtractor extends ExtractorApi {
  SeenStExtractor({super.fetch, super.decode});

  @override
  String get name => 'Seen';
  @override
  String get mainUrl => 'https://seen.st';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url));
    final data = _tryDecode(textOf(selectFirst(doc, 'script#pl-cfg')));
    final src = _textAt(data, ['src']);
    if (src.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: src)];
  }
}

/// SibNet: the player source is relative to the video host.
class SibNetExtractor extends ExtractorApi {
  SibNetExtractor({super.fetch, super.decode});

  @override
  String get name => 'SibNet';
  @override
  String get mainUrl => 'https://video.sibnet.ru';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final extRef = referer ?? '';
    final page = await fetchText(url, referer: extRef);
    final path = group1(page, r'player\.src\(\[\{src: "([^"]+)');
    if (path == null) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: '$mainUrl$path',
        referer: url,
      ),
    ];
  }
}

/// Sobreatsesuyp: the page names a playlist, whose entries are posted back.
class SobreatsesuypExtractor extends ExtractorApi {
  SobreatsesuypExtractor({super.fetch, super.decode});

  @override
  String get name => 'Sobreatsesuyp';
  @override
  String get mainUrl => 'https://sobreatsesuyp.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final extRef = referer ?? '';
    final page = await fetchText(url, referer: extRef);
    final file = group1(page, r'file\":\"([^"]+)');
    if (file == null) return const [];
    final postLink = '$mainUrl/${file.replaceAll('\\', '')}';
    final rawList = _tryDecode(
      (await send(postLink, method: 'POST', referer: extRef)).body,
    );
    if (rawList is! List) return const [];
    final links = <ExtractorLink>[];
    for (final item in rawList.skip(1)) {
      if (item is! Map) continue;
      final title = item['title'];
      final entry = item['file'];
      if (title is! String || entry is! String) continue;
      final videoData = (await send(
        '$mainUrl/playlist/${entry.substring(1)}.txt',
        method: 'POST',
        referer: extRef,
      )).body;
      links.add(
        ExtractorLink(
          source: name,
          name: '$name - $title',
          url: videoData,
          referer: extRef,
        ),
      );
    }
    return links;
  }
}

/// Streamcash: the file id is enough to build the HLS URL.
class StreamcashExtractor extends ExtractorApi {
  StreamcashExtractor({super.fetch, super.decode});

  @override
  String get name => 'Streamcash';
  @override
  String get mainUrl => 'https://streamcash.to';

  String get cdnUrl => 'https://cdn.streamcash.to';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = url.replaceFirst(RegExp(r'/$'), '').split('/').last;
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: '$cdnUrl/videos/$id/index.m3u8',
        isM3u8: true,
      ),
    ];
  }
}

/// StreamoUpload: every packed script holds a jwplayer setup.
class StreamoUploadExtractor extends ExtractorApi {
  StreamoUploadExtractor({super.fetch, super.decode});

  @override
  String get name => 'StreamoUpload';
  @override
  String get mainUrl => 'https://streamoupload.xyz';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url, referer: referer);
    final links = <ExtractorLink>[];
    for (final script in scriptTexts(parseHtml(page))) {
      if (getPacked(script) == null) continue;
      links.addAll(_jwPlayerAll(this, getAndUnpack(script), base: mainUrl));
    }
    return links;
  }
}

/// StreamSB: the file id is hex-encoded with random padding and resolved by
/// a JSON API.
class StreamSBExtractor extends ExtractorApi {
  StreamSBExtractor({super.fetch, super.decode});

  @override
  String get name => 'StreamSB';
  @override
  String get mainUrl => 'https://watchsb.com';
  @override
  List<String> get aliases => const [
    'https://sblona.com',
    'https://lvturbo.com',
    'https://sbrapid.com',
    'https://sbface.com',
    'https://sbsonic.com',
    'https://vidgomunimesb.xyz',
    'https://sbasian.pro',
    'https://sbnet.one',
    'https://keephealth.info',
    'https://sbspeed.com',
    'https://streamsss.net',
    'https://sbflix.xyz',
    'https://vidgomunime.xyz',
    'https://sbthe.com',
    'https://ssbstream.net',
    'https://sbfull.com',
    'https://sbplay1.com',
    'https://sbplay2.com',
    'https://sbplay3.com',
    'https://cloudemb.com',
    'https://sbplay.org',
    'https://embedsb.com',
    'https://pelistop.co',
    'https://streamsb.net',
    'https://sbplay2.xyz',
    'https://sbbrisk.com',
    'https://sblongvu.com',
  ];

  static const String _alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final matches = RegExp(
      r'(embed-[a-zA-Z\d]{0,8}[a-zA-Z\d_-]+|/e/[a-zA-Z\d]{0,8}[a-zA-Z\d_-]+)',
    ).allMatches(url);
    if (matches.isEmpty) return const [];
    final id = matches.first.group(0)!.replaceFirst(RegExp('(embed-|/e/)'), '');
    final master =
        '$mainUrl/375664356a494546326c4b797c7c6e756577776778623171737/${_encodeId(id)}'
            .toLowerCase();
    const headers = {'watchsb': 'sbstream'};
    final mapped = _tryDecode(
      await fetchText(master, headers: headers, referer: url),
    );
    final file = _textAt(mapped, ['stream_data', 'file']);
    if (file.isEmpty) return const [];
    final links = await resolveM3u8(
      file,
      name: name,
      referer: url,
      headers: headers,
    );
    final subs = _at(mapped, ['stream_data', 'subs']);
    if (subs is List) {
      for (final sub in subs) {
        final subFile = _textAt(sub, ['file']);
        final label = _textAt(sub, ['label']);
        if (subFile.isEmpty) continue;
        addSubtitle(
          ExtractorSubtitle(url: subFile, label: label, language: label),
        );
      }
    }
    return links;
  }

  String _encodeId(String id) {
    final code = '${_hashTable()}||$id||${_hashTable()}||streamsb';
    return code
        .split('')
        .map((char) => char.codeUnitAt(0).toRadixString(16))
        .join();
  }

  String _hashTable() => String.fromCharCodes(
    List.generate(
      12,
      (_) => _alphabet.codeUnitAt(Random().nextInt(_alphabet.length)),
    ),
  );
}

/// StreamSilk: a H.U.N.T.E.R-coded script holds the HLS URL.
class StreamSilkExtractor extends ExtractorApi {
  StreamSilkExtractor({super.fetch, super.decode});

  @override
  String get name => 'StreamSilk';
  @override
  String get mainUrl => 'https://streamsilk.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url, headers: const {'Accept': '*/*'});
    final hunted = _scriptContaining(parseHtml(page), 'h,u,n,t,e,r');
    if (hunted.isEmpty) return const [];
    final script = dehunt(hunted);
    if (script == null) return const [];
    final link = group1(script, r'var urlPlay =\s*"(.*?m3u8.*?)"')?.trim();
    if (link == null || link.isEmpty) return const [];
    return resolveM3u8(
      link,
      name: name,
      referer: '$mainUrl/',
      headers: {'Origin': mainUrl, 'Referer': '$mainUrl/'},
    );
  }
}

/// Supervideo: a packed script holds the player setup.
class SupervideoExtractor extends ExtractorApi {
  SupervideoExtractor({super.fetch, super.decode});

  @override
  String get name => 'Supervideo';
  @override
  String get mainUrl => 'https://supervideo.cc';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    final packed = group1(page, 'eval((.|\\n)*?)</script>');
    if (packed == null) return const [];
    final unpacked = unpackPacker('eval$packed') ?? unpackPacker(packed);
    if (unpacked == null) return const [];
    return _jwPlayerAll(this, unpacked, base: mainUrl);
  }
}

/// Tantifilm: the source API returns the files with their labels.
class TantifilmExtractor extends ExtractorApi {
  TantifilmExtractor({super.fetch, super.decode});

  @override
  String get name => 'Tantifilm';
  @override
  String get mainUrl => 'https://cercafilm.net';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final link = '$mainUrl/api/source/${url.split('/').last}';
    final response = (await send(
      link,
      method: 'POST',
    )).body.replaceAll(r'\"', '"');
    final list = _at(_tryDecode(response), ['data']);
    if (list is! List) return const [];
    final links = <ExtractorLink>[];
    for (final item in list) {
      final file = _textAt(item, ['file']);
      final type = _textAt(item, ['type']);
      final label = _textAt(item, ['label']);
      if (file.isEmpty) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: '$file.$type',
          quality: int.tryParse(label.replaceAll(RegExp(r'\D'), '')),
          referer: mainUrl,
        ),
      );
    }
    return links;
  }
}

/// TauVideo: the API lists every URL with its label.
class TauVideoExtractor extends ExtractorApi {
  TauVideoExtractor({super.fetch, super.decode});

  @override
  String get name => 'TauVideo';
  @override
  String get mainUrl => 'https://tau-video.xyz';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final key = url.split('/').last;
    final urls = _at(_tryDecode(await fetchText('$mainUrl/api/video/$key')), [
      'urls',
    ]);
    if (urls is! List) return const [];
    final links = <ExtractorLink>[];
    for (final video in urls) {
      final videoUrl = _textAt(video, ['url']);
      if (videoUrl.isEmpty) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: videoUrl,
          quality: qualityFromName(_textAt(video, ['label'])),
          referer: referer ?? '',
        ),
      );
    }
    return links;
  }
}

/// TRsTX: like Sobreatsesuyp, with duplicate playlists removed.
class TRsTXExtractor extends ExtractorApi {
  TRsTXExtractor({super.fetch, super.decode});

  @override
  String get name => 'TRsTX';
  @override
  String get mainUrl => 'https://trstx.org';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final extRef = referer ?? '';
    final page = await fetchText(url, referer: extRef);
    final file = group1(page, r'file\":\"([^"]+)');
    if (file == null) return const [];
    final postLink = '$mainUrl/${file.replaceAll('\\', '')}';
    final rawList = _tryDecode(
      (await send(postLink, method: 'POST', referer: extRef)).body,
    );
    if (rawList is! List) return const [];
    final seen = <String>{};
    final links = <ExtractorLink>[];
    for (final item in rawList.skip(1)) {
      if (item is! Map) continue;
      final title = item['title'];
      final entry = item['file'];
      if (title is! String || entry is! String) continue;
      final videoData = (await send(
        '$mainUrl/playlist/${entry.substring(1)}.txt',
        method: 'POST',
        referer: extRef,
      )).body;
      if (!seen.add(videoData)) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: '$name - $title',
          url: videoData,
          referer: extRef,
        ),
      );
    }
    return links;
  }
}

/// Up4Stream: a wait form must be posted after five seconds, then the packed
/// player script is read.
class Up4StreamExtractor extends ExtractorApi {
  Up4StreamExtractor({super.fetch, super.decode});

  @override
  String get name => 'Up4Stream';
  @override
  String get mainUrl => 'https://up4stream.com';
  @override
  List<String> get aliases => const ['https://up4fun.top'];

  /// The page only accepts the form after this wait.
  Duration get wait => const Duration(seconds: 5);

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final movieId = url.split('/').last.split('.html').first;
    final redirect = await send(url, headers: {'Cookie': 'id=$movieId'});
    final form = selectFirst(parseHtml(redirect.body), 'form[method=POST]');
    if (form == null) return const [];
    final redirectUrl = fixUrl(attrOfNode(form, 'action') ?? '', redirect.url);
    final params = <String, String>{};
    for (final input in selectAll(form, 'input[type=hidden]')) {
      final fieldName = attrOfNode(input, 'name');
      if (fieldName == null || fieldName.isEmpty) continue;
      params[fieldName] = attrOfNode(input, 'value') ?? '';
    }
    await Future<void>.delayed(wait);
    final response = await postForm(redirectUrl, params, referer: redirect.url);
    final packed = _scriptContaining(
      parseHtml(response.body),
      'function(p,a,c,k,e,d)',
    );
    if (packed.isEmpty) return const [];
    return _jwPlayerAll(this, getAndUnpack(packed), base: mainUrl);
  }
}

/// Upstream: the page names a domain and the HLS paths to split.
class UpstreamExtractor extends ExtractorApi {
  UpstreamExtractor({super.fetch, super.decode});

  @override
  String get name => 'Upstream';
  @override
  String get mainUrl => 'https://upstream.to';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url, referer: referer);
    if (page.isEmpty) return const [];
    var domain = '';
    final match = RegExp(r'(?<=\|file\|)(.*)(?=\|remove\|)').firstMatch(page);
    final domainList = match?.group(1)?.split('|');
    if (domainList != null && domainList.isNotEmpty) {
      var domName = '';
      for (final part in domainList) {
        domName = '$part.$domName';
      }
      domain = domName.replaceFirst(RegExp(r'\.+$'), '');
    }
    if (domain.isEmpty) domain = 's96.upstreamcdn.co';
    final links = <ExtractorLink>[];
    final seen = <String>{};
    for (final m in RegExp(r'(?<=master)(.*)(?=hls)').allMatches(page)) {
      final path = (m.group(1) ?? '').replaceAll(RegExp(r'^\|+|\|+$'), '');
      if (path.isEmpty || !seen.add(path)) continue;
      links.addAll(
        await resolveM3u8(
          'https://$domain/hls/$path/master.m3u8',
          name: name,
          referer: '$mainUrl/',
          headers: {'Origin': mainUrl},
        ),
      );
    }
    return links;
  }
}

/// Byse: the playback payload is AES-GCM encrypted with two key parts.
class ByseSXExtractor extends ExtractorApi {
  ByseSXExtractor({super.fetch, super.decode});

  @override
  String get name => 'Byse';
  @override
  String get mainUrl => 'https://byse.sx';
  @override
  List<String> get aliases => const [
    'https://bysezejataos.com',
    'https://bysebuho.com',
    'https://bysevepoin.com',
    'https://byseqekaho.com',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final refererUrl = _originOf(url);
    final details = _tryDecode(
      await fetchText('$refererUrl/api/videos/${_codeOf(url)}/embed/details'),
    );
    final embedFrame = _textAt(details, ['embed_frame_url']);
    if (embedFrame.isEmpty) return const [];
    final playback = _tryDecode(
      await fetchText(
        '${_originOf(embedFrame)}/api/videos/${_codeOf(embedFrame)}/embed/playback',
        headers: {
          'accept': '*/*',
          'accept-language': 'en-US,en;q=0.5',
          'priority': 'u=1, i',
          'referer': embedFrame,
          'x-embed-parent': url,
        },
      ),
    );
    final data = _at(playback, ['playback']);
    final keyParts = _at(data, ['key_parts']);
    if (keyParts is! List || keyParts.length < 2) return const [];
    final key = <int>[
      ..._b64Url('${keyParts[0]}'),
      ..._b64Url('${keyParts[1]}'),
    ];
    final iv = _b64Url(_textAt(data, ['iv']));
    final payload = _b64Url(_textAt(data, ['payload']));
    if (key.isEmpty || iv.isEmpty || payload.length < 16) return const [];
    final clear = await aesGcmDecrypt(payload, key, iv);
    var json = utf8.decode(clear, allowMalformed: true);
    if (json.startsWith('\uFEFF')) json = json.substring(1);
    final sources = _at(_tryDecode(json), ['sources']);
    if (sources is! List || sources.isEmpty) return const [];
    final streamUrl = _textAt(sources.first, ['url']);
    if (streamUrl.isEmpty) return const [];
    return resolveM3u8(
      streamUrl,
      name: name,
      referer: mainUrl,
      headers: {'Referer': refererUrl},
    );
  }

  static String _codeOf(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    final trimmed = path.replaceFirst(RegExp(r'/+$'), '');
    return trimmed.split('/').last;
  }
}

/// Base64url-decoded bytes.
List<int> _b64Url(String input) {
  var fixed = input.replaceAll('-', '+').replaceAll('_', '/');
  final pad = (4 - fixed.length % 4) % 4;
  fixed += List.filled(pad, '=').join();
  return base64ToBytes(fixed);
}

/// Cda (Polish host): the player data attribute holds an obfuscated file.
class CdaExtractor extends ExtractorApi {
  CdaExtractor({super.fetch, super.decode});

  @override
  String get name => 'Cda';
  @override
  String get mainUrl => 'https://ebd.cda.pl';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final mediaId = url.split('/').last.split('?').first;
    final pageUrl = 'https://ebd.cda.pl/647x500/$mediaId';
    final doc = parseHtml(
      await fetchText(
        pageUrl,
        headers: {'Referer': pageUrl, 'Cookie': 'cda.player=html5'},
      ),
    );
    final raw = attrOfNode(selectFirst(doc, '[player_data]'), 'player_data');
    if (raw == null) return const [];
    final file = _textAt(_tryDecode(raw), ['video', 'file']);
    if (file.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: _cdaFile(file),
        referer: pageUrl,
      ),
    ];
  }

  static String _cdaFile(String value) {
    if (value.startsWith('uggc')) {
      final decoded = _rot13(value);
      return decoded.endsWith('adc.mp4')
          ? decoded.replaceAll('adc.mp4', '.mp4')
          : decoded;
    }
    if (value.startsWith('http')) return value;
    var a = value
        .replaceAll('_XDDD', '')
        .replaceAll('_CDA', '')
        .replaceAll('_ADC', '')
        .replaceAll('_CXD', '')
        .replaceAll('_QWE', '')
        .replaceAll('_Q5', '')
        .replaceAll('_IKSDE', '');
    a = Uri.decodeComponent(a);
    final out = StringBuffer();
    for (final char in a.split('')) {
      final code = char.codeUnitAt(0);
      if (code >= 33 && code <= 126) {
        out.writeCharCode(33 + (code + 14) % 94);
      } else {
        out.write(char);
      }
    }
    a = out
        .toString()
        .replaceAll('.cda.mp4', '')
        .replaceAll('.2cda.pl', '.cda.pl')
        .replaceAll('.3cda.pl', '.cda.pl');
    if (a.contains('/upstream')) {
      return 'https://${a.replaceAll('/upstream', '.mp4/upstream')}';
    }
    return 'https://$a.mp4';
  }

  static String _rot13(String input) {
    final out = StringBuffer();
    for (final char in input.split('')) {
      final code = char.codeUnitAt(0);
      if ((code >= 65 && code <= 77) || (code >= 97 && code <= 109)) {
        out.writeCharCode(code + 13);
      } else if ((code >= 78 && code <= 90) || (code >= 110 && code <= 122)) {
        out.writeCharCode(code - 13);
      } else {
        out.write(char);
      }
    }
    return out.toString();
  }
}

/// CineMM: redirects pick a random mirror, each one a VidHidePro host.
class CineMMRedirectExtractor extends ExtractorApi {
  CineMMRedirectExtractor({super.fetch, super.decode});

  @override
  String get name => 'CineMMRedirect';
  @override
  String get mainUrl => 'https://hglink.to';
  @override
  List<String> get aliases => const ['https://dhcplay.com'];

  static const List<String> mirrors = [
    'hgplaycdn.com',
    'habetar.com',
    'yuguaab.com',
    'guxhag.com',
    'auvexiug.com',
    'xenolyzb.com',
    'haxloppd.com',
    'cavanhabg.com',
    'dumbalag.com',
    'uasopt.com',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final videoId = Uri.tryParse(url)?.path ?? '';
    final mirror = mirrors[Random().nextInt(mirrors.length)];
    return VidHideProExtractor(fetch: fetcher)
        .getUrl('https://$mirror$videoId', referer: referer);
  }
}

/// CloudMailRu: the video page names the HLS base for the public id.
class CloudMailRuExtractor extends ExtractorApi {
  CloudMailRuExtractor({super.fetch, super.decode});

  @override
  String get name => 'CloudMailRu';
  @override
  String get mainUrl => 'https://cloud.mail.ru';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final headers = <String, String>{
      'Accept': '*/*',
      'Connection': 'keep-alive',
      'Sec-Fetch-Dest': 'empty',
      'Sec-Fetch-Mode': 'cors',
      'Sec-Fetch-Site': 'cross-site',
      'Origin': mainUrl,
    };
    final vidId = utf8.encode(url.split('public/').last);
    final encoded = bytesToBase64(vidId);
    final page = await fetchText(url, headers: headers);
    final base = firstMatch(
      page,
      'videowl_view":\\{"count":"1","url":"([^"]*)"\\}',
      dotAll: false,
    )?.group(1);
    if (base == null || base.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: '$base/0p/$encoded.m3u8?double_encode=1',
        referer: '$mainUrl/',
        headers: headers,
      ),
    ];
  }
}

/// ContentX (and its mirrors): a player call hides the source id.
class ContentXExtractor extends ExtractorApi {
  ContentXExtractor({super.fetch, super.decode});

  @override
  String get name => 'ContentX';
  @override
  String get mainUrl => 'https://contentx.me';
  @override
  List<String> get aliases => const [
    'https://hotlinger.com',
    'https://four.contentx.me',
    'https://playru.net',
    'https://four.playru.net',
    'https://pichive.online',
    'https://four.pichive.online',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final extRef = referer ?? '';
    final page = await fetchText(url, referer: extRef);
    final sourceId = group1(page, r"window\.openPlayer\('([^']+)'");
    if (sourceId == null) return const [];
    final seen = <String>{};
    for (final match in allMatches(
      page,
      r'"file":"([^"]+)","label":"([^"]+)"',
    )) {
      final subUrl = match.group(1) ?? '';
      final label = match.group(2) ?? '';
      if (subUrl.isEmpty || !seen.add(subUrl)) continue;
      addSubtitle(
        ExtractorSubtitle(
          url: fixUrl(subUrl.replaceAll('\\', ''), url),
          label: label,
          language: label,
        ),
      );
    }
    final links = <ExtractorLink>[];
    Future<void> addSource(String id, String name) async {
      final source = await fetchText(
        '$mainUrl/source2.php?v=$id',
        referer: extRef,
      );
      final file = group1(source, r'file":"([^"]+)');
      if (file == null || file.isEmpty) return;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: file.replaceAll('\\', ''),
          referer: url,
          isM3u8: true,
        ),
      );
    }

    await addSource(sourceId, name);
    final dublaj = group1(page, ',"([^",]+)","Türkçe"');
    if (dublaj != null) {
      await addSource(dublaj, '$name Türkçe Dublaj');
    }
    return links;
  }
}

/// Emturbovid: the player script holds urlPlay.
class EmturbovidExtractor extends ExtractorApi {
  EmturbovidExtractor({super.fetch, super.decode});

  @override
  String get name => 'Emturbovid';
  @override
  String get mainUrl => 'https://emturbovid.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url, referer: referer ?? '$mainUrl/');
    final script = _scriptContaining(parseHtml(page), 'var urlPlay');
    if (script.isEmpty) return const [];
    final link = _between(script, "var urlPlay = '", "'");
    if (link == null || link.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: link,
        referer: '$mainUrl/',
        isM3u8: true,
      ),
    ];
  }
}

/// Goodstream: a script lists the file.
class GoodstreamExtractor extends ExtractorApi {
  GoodstreamExtractor({super.fetch, super.decode});

  @override
  String get name => 'Goodstream';
  @override
  String get mainUrl => 'https://goodstream.uno';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url));
    final links = <ExtractorLink>[];
    for (final script in scriptTexts(doc)) {
      if (!RegExp('file|player').hasMatch(script)) continue;
      final link = group1(script, r'file: "(https:\/\/[a-z0-9.\/-_?=&]+)",');
      if (link == null || link.isEmpty) continue;
      links.add(
        ExtractorLink(source: name, name: name, url: link, referer: mainUrl),
      );
    }
    return links;
  }
}

/// HDMomPlayer: a bePlayer call (AES-encrypted JSON) or a plain file entry.
class HDMomPlayerExtractor extends ExtractorApi {
  HDMomPlayerExtractor({super.fetch, super.decode});

  @override
  String get name => 'HDMomPlayer';
  @override
  String get mainUrl => 'https://hdmomplayer.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final extRef = referer ?? '';
    final page = await fetchText(url, referer: extRef);
    String? m3uLink;
    final bePlayer = firstMatch(
      page,
      r"bePlayer\('([^']+)',\s*'(\{[^\}]+\})'\);",
      dotAll: false,
    );
    if (bePlayer != null) {
      final password = bePlayer.group(1) ?? '';
      final data = bePlayer.group(2) ?? '';
      final clear = await _cryptoAesJson(data, password);
      if (clear == null) return const [];
      m3uLink = group1(clear.replaceAll('\\', ''), r'video_location":"([^"]+)');
    } else {
      m3uLink = group1(page, r'file:"([^"]+)');
      final trackStr = group1(page, r'tracks:\[([^\]]+)');
      if (trackStr != null) {
        try {
          final tracks = decodeJson('[$trackStr]');
          if (tracks is List) {
            for (final track in tracks) {
              if (track is! Map) continue;
              final file = (track['file'] ?? '').toString();
              final label = (track['label'] ?? '').toString();
              if (file.isEmpty || label.isEmpty) continue;
              if (label.contains('Forced')) continue;
              addSubtitle(
                ExtractorSubtitle(
                  url: fixUrl(mainUrl + file, mainUrl),
                  label: label,
                  language: label,
                ),
              );
            }
          }
        } catch (_) {}
      }
    }
    if (m3uLink == null || m3uLink.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: m3uLink,
        referer: url,
        isM3u8: true,
      ),
    ];
  }
}

/// HDPlayerSystem: a hashed POST returns the secured link.
class HDPlayerSystemExtractor extends ExtractorApi {
  HDPlayerSystemExtractor({super.fetch, super.decode});

  @override
  String get name => 'HDPlayerSystem';
  @override
  String get mainUrl => 'https://hdplayersystem.live';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final extRef = referer ?? '';
    final vidId = url.contains('video/')
        ? url.split('video/').last
        : url.split('?data=').last;
    final response = await postForm(
      '$mainUrl/player/index.php?data=$vidId&do=getVideo',
      {'hash': vidId, 'r': extRef},
      referer: extRef,
      headers: const {
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'X-Requested-With': 'XMLHttpRequest',
      },
    );
    final secured = _textAt(_tryDecode(response.body), ['securedLink']);
    if (secured.isEmpty) return const [];
    return [
      ExtractorLink(source: name, name: name, url: secured, referer: extRef),
    ];
  }
}

/// Decrypts CloudStream's AesHelper JSON (`{ct, iv, s}`) with [password].
Future<String?> _cryptoAesJson(
  String data,
  String password, {
  bool padding = true,
}) async {
  try {
    final parsed = jsonDecode(data);
    if (parsed is! Map) return null;
    final ct = (parsed['ct'] ?? '').toString();
    final iv = (parsed['iv'] ?? '').toString();
    final salt = (parsed['s'] ?? '').toString();
    final derived = deriveKeyAndIv(
      utf8.encode(password),
      hexToBytes(salt),
      keyLength: 32,
      ivLength: iv.length ~/ 2,
    );
    final clear = await aesCbcDecrypt(
      base64ToBytes(ct),
      derived.sublist(0, 32),
      derived.sublist(32),
      padding: padding,
    );
    return utf8.decode(clear, allowMalformed: true);
  } catch (_) {
    return null;
  }
}

/// StreamEmbed: a JSON details blob builds the master HLS URL.
class StreamEmbedExtractor extends ExtractorApi {
  StreamEmbedExtractor({super.fetch, super.decode});

  @override
  String get name => 'StreamEmbed';
  @override
  String get mainUrl => 'https://watch.gxplayer.xyz';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url, referer: mainUrl);
    final raw = _between(page, 'var video = ', ';');
    if (raw == null) return const [];
    final video = _tryDecode(raw);
    final id = _textAt(video, ['id']);
    final uid = _textAt(video, ['uid']);
    final md5 = _textAt(video, ['md5']);
    final status = _textAt(video, ['status']);
    if (id.isEmpty || uid.isEmpty || md5.isEmpty) return const [];
    return resolveM3u8(
      '$mainUrl/m3u8/$uid/$md5/master.txt?s=1&id=$id&cache=$status',
      name: name,
      referer: '$mainUrl/',
    );
  }
}

/// Userscloud: the video element holds the file, the heading its quality.
class UserscloudExtractor extends ExtractorApi {
  UserscloudExtractor({super.fetch, super.decode});

  @override
  String get name => 'Userscloud';
  @override
  String get mainUrl => 'https://userscloud.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url));
    final video = attrOfNode(selectFirst(doc, 'video#vjsplayer source'), 'src');
    if (video == null || video.isEmpty) return const [];
    final quality = textOf(selectFirst(doc, 'div.innerTB h2 b'));
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: video,
        quality: qualityFromName(quality),
        referer: '$mainUrl/',
        headers: const {
          'Accept':
              'video/webm,video/ogg,video/*;q=0.9,application/ogg;q=0.7,'
              'audio/*;q=0.6,*/*;q=0.5',
          'Range': 'bytes=0-',
          'Sec-Fetch-Dest': 'video',
          'Sec-Fetch-Mode': 'no-cors',
        },
      ),
    ];
  }
}

/// Uservideo: a script names the host and server of the sources JSON.
class UservideoExtractor extends ExtractorApi {
  UservideoExtractor({super.fetch, super.decode});

  @override
  String get name => 'Uservideo';
  @override
  String get mainUrl => 'https://uservideo.xyz';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url));
    final script = _scriptContaining(doc, 'hosts =');
    final host = _between(script, 'hosts = ["', '"];');
    final servers = _between(script, 'servers = "', '";');
    if (host == null || servers == null) return const [];
    final quality = qualityFromName(group1(url, r'(\d{3,4})[Pp]'));
    final page = await fetchText('$host/s/$servers');
    final raw = _between(page, '"sources":[', '],');
    if (raw == null) return const [];
    final sources = _tryDecode('[$raw]');
    if (sources is! List) return const [];
    final links = <ExtractorLink>[];
    for (final source in sources) {
      final src = _textAt(source, ['src']);
      if (src.isEmpty) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: src,
          quality: quality,
          referer: url,
        ),
      );
    }
    return links;
  }
}

/// Vicloud: the page's apiQuery parameter selects the sources API.
class VicloudExtractor extends ExtractorApi {
  VicloudExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vicloud';
  @override
  String get mainUrl => 'https://vicloud.sbs';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    final query = group1(page, '"apiQuery":"(.*?)"');
    if (query == null) return const [];
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final response = await send(
      '$mainUrl/api/?$query=&_=$stamp',
      headers: const {'X-Requested-With': 'XMLHttpRequest'},
      referer: url,
    );
    final sources = _at(_tryDecode(response.body), ['sources']);
    if (sources is! List) return const [];
    final links = <ExtractorLink>[];
    for (final source in sources) {
      final file = _textAt(source, ['file']);
      if (file.isEmpty) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: file,
          quality: qualityFromName(_textAt(source, ['label'])),
          referer: url,
        ),
      );
    }
    return links;
  }
}

/// Vidara: one JSON POST returns the stream and its subtitles.
class VidaraExtractor extends ExtractorApi {
  VidaraExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vidara';
  @override
  String get mainUrl => 'https://vidara.to';
  @override
  List<String> get aliases => const [
    'https://vidavaca.net',
    'https://vidaarax.net',
    'https://vidaarax.com',
    'https://vidaratem.com',
    'https://vidaraw.com',
    'https://vidarax.cc',
    'https://vidaraa.cc',
    'https://vidara.so',
    'https://odysseusa.cc',
    'https://handfacesnap.cc',
    'https://namefacesnap.cc',
    'https://thebesthosterv.com',
    'https://vidmatrixa.com',
    'https://vidchampions.com',
    'https://antarcticadocs.com',
    'https://nameitweb.com',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final fileCode = url.split('/').last.split('?').first;
    final response = await postJson('$mainUrl/api/stream', {
      'filecode': fileCode,
      'device': 'web',
    });
    final info = _tryDecode(response.body);
    final streamingUrl = _textAt(info, ['streaming_url']);
    if (streamingUrl.isEmpty) return const [];
    final subtitles = _at(info, ['subtitles']);
    if (subtitles is List) {
      for (final subtitle in subtitles) {
        final path = _textAt(subtitle, ['file_path']);
        final language = _textAt(subtitle, ['language']);
        if (path.isEmpty) continue;
        addSubtitle(
          ExtractorSubtitle(url: path, label: language, language: language),
        );
      }
    }
    return [
      ExtractorLink(source: name, name: name, url: streamingUrl, isM3u8: true),
    ];
  }
}

/// Videa: RC4-encrypted XML with a nonce-derived token pair.
class VideaExtractor extends ExtractorApi {
  VideaExtractor({super.fetch, super.decode});

  @override
  String get name => 'Videa';
  @override
  String get mainUrl => 'https://videa.hu';

  static const String _secret =
      'xHb0ZvME5q8CBcoQi6AngerDu3FGO9fkUlwPmLVY_RTzj2hJIS4NasXWKy1td7p';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    var currentUrl = url;
    var key = '';
    final visited = <String>{};
    var count = 10;
    final links = <ExtractorLink>[];
    while (!visited.contains(currentUrl) && count > 0) {
      visited.add(currentUrl);
      count--;
      final webUrl = await _xmlUrl(currentUrl);
      if (webUrl == null) return links;
      final response = await send(webUrl);
      final rawBytes = utf8.encode(response.body);
      final isXml =
          rawBytes.length >= 5 &&
          rawBytes[0] == 0x3C &&
          rawBytes[1] == 0x3F &&
          rawBytes[2] == 0x78 &&
          rawBytes[3] == 0x6D &&
          rawBytes[4] == 0x6C;
      final String videaXml;
      if (isXml) {
        videaXml = response.body;
      } else {
        final xs = response.header('X-Videa-Xs');
        if (xs.isEmpty) return links;
        key += xs;
        videaXml = _rc4Decrypt(rawBytes, key);
      }
      final redirect = RegExp(r'<error.*?"noembed".*>(.*)</error>')
          .firstMatch(videaXml);
      if (redirect != null && redirect.group(1) != currentUrl) {
        currentUrl = redirect.group(1)!;
      } else {
        _parseSources(videaXml, links);
        break;
      }
    }
    return links;
  }

  Future<String?> _xmlUrl(String url) async {
    final html = await fetchText(url);
    String playerUrl;
    if (url.contains('/player')) {
      playerUrl = url;
    } else {
      final iframe = group1(html, r'<iframe.*?src="(/player\?[^"]+)');
      if (iframe == null) return null;
      playerUrl = '$mainUrl$iframe';
    }
    final playerHtml = await fetchText(playerUrl);
    final nonce = group1(playerHtml, r'_xt\s*=\s*"([^"]+)');
    if (nonce == null) return null;
    final tokens = _tokens(nonce);
    String videoParam;
    if (playerUrl.contains('f=')) {
      videoParam = 'f=${playerUrl.split('f=').last.split('&').first}';
    } else if (playerUrl.contains('v=')) {
      videoParam = 'v=${playerUrl.split('v=').last.split('&').first}';
    } else {
      return null;
    }
    return '$mainUrl/player/xml?platform=desktop&$videoParam'
        '&_s=${tokens[0]}&_t=${tokens[1]}';
  }

  static List<String> _tokens(String nonce) {
    final lo = nonce.substring(0, 32);
    final s = nonce.substring(32);
    final result = StringBuffer();
    for (var i = 0; i < 32; i++) {
      final index = _secret.indexOf(lo[i]) - 31;
      final at = i - index;
      if (at < 0 || at >= s.length) return const ['', ''];
      result.write(s[at]);
    }
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final seed = String.fromCharCodes(
      List.generate(8, (_) => chars.codeUnitAt(Random().nextInt(chars.length))),
    );
    final value = result.toString();
    return [seed, value.substring(0, 16)];
  }

  void _parseSources(String xml, List<ExtractorLink> links) {
    final regex = RegExp(
      r'video_source\s*name="([^"]+)".*exp="([^"]+)"[^>]*>([^<]+)',
    );
    for (final match in regex.allMatches(xml)) {
      final sourceName = match.group(1)!;
      final exp = match.group(2)!;
      var sourceUrl = match.group(3)!;
      if (sourceUrl.startsWith('//')) sourceUrl = 'https:$sourceUrl';
      final hash = group1(xml, '<hash_value_$sourceName>([^<]+)<');
      if (hash == null) continue;
      final finalUrl = '$sourceUrl?md5=$hash&expires=$exp'.replaceAll(
        '&amp;',
        '&',
      );
      links.add(
        ExtractorLink(
          source: name,
          name: '$sourceName - $name',
          url: finalUrl,
          referer: mainUrl,
        ),
      );
    }
  }

  static String _rc4Decrypt(List<int> encrypted, String key) {
    final printable = encrypted.every((byte) {
      final char = byte & 0xFF;
      return (char >= 32 && char <= 126) || char == 10 || char == 13;
    });
    final data = printable
        ? base64ToBytes(
            utf8
                .decode(encrypted)
                .replaceAll('\r', '')
                .replaceAll('\n', '')
                .replaceAll(' ', '')
                .trim(),
          )
        : encrypted;
    final keyBytes = utf8.encode(key);
    final s = List<int>.generate(256, (i) => i);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j + s[i] + (keyBytes[i % keyBytes.length] & 0xFF)) % 256;
      final swap = s[i];
      s[i] = s[j];
      s[j] = swap;
    }
    var i = 0;
    j = 0;
    final result = List<int>.filled(data.length, 0);
    for (var k = 0; k < data.length; k++) {
      i = (i + 1) % 256;
      j = (j + s[i]) % 256;
      final swap = s[i];
      s[i] = s[j];
      s[j] = swap;
      final keyStream = s[(s[i] + s[j]) % 256];
      result[k] = (data[k] & 0xFF) ^ keyStream;
    }
    return utf8.decode(result, allowMalformed: true);
  }
}

/// VideoSeyred: a playlist JSON lists the sources and caption tracks.
class VideoSeyredExtractor extends ExtractorApi {
  VideoSeyredExtractor({super.fetch, super.decode});

  @override
  String get name => 'VideoSeyred';
  @override
  String get mainUrl => 'https://videoseyred.in';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final videoId = url.split('embed/').last.split('?').first;
    final response = _tryDecode(
      await fetchText('$mainUrl/playlist/$videoId.json'),
    );
    if (response is! List || response.isEmpty) return const [];
    final data = response.first;
    final tracks = _at(data, ['tracks']);
    if (tracks is List) {
      for (final track in tracks) {
        final label = _at(track, ['label']);
        if (label == null || _at(track, ['kind']) != 'captions') continue;
        addSubtitle(
          ExtractorSubtitle(
            url: fixUrl(_textAt(track, ['file']), url),
            label: '$label',
            language: '$label',
          ),
        );
      }
    }
    final sources = _at(data, ['sources']);
    if (sources is! List) return const [];
    final links = <ExtractorLink>[];
    for (final source in sources) {
      final file = _textAt(source, ['file']);
      if (file.isEmpty) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: file,
          referer: '$mainUrl/',
        ),
      );
    }
    return links;
  }
}

/// Vidmoly: the sources script in the embed page.
class VidmolyExtractor extends ExtractorApi {
  VidmolyExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vidmoly';
  @override
  String get mainUrl => 'https://vidmoly.net';
  @override
  List<String> get aliases => const [
    'https://vidmoly.me',
    'https://vidmoly.to',
    'https://vidmoly.biz',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final newUrl = url.contains('/w/')
        ? '${url.replaceFirst('/w/', '/embed-')}.html'
        : url;
    final page = await fetchText(
      newUrl,
      headers: const {'Sec-Fetch-Dest': 'iframe'},
      referer: referer,
    );
    final script = _scriptContaining(parseHtml(page), 'sources:');
    if (script.isEmpty) return const [];
    return _jwPlayerAll(this, script, base: mainUrl);
  }
}

/// VidMoxy: the same hex-encoded player as RapidVid.
class VidMoxyExtractor extends RapidVidExtractor {
  VidMoxyExtractor({super.fetch, super.decode});

  @override
  String get name => 'VidMoxy';
  @override
  String get mainUrl => 'https://vidmoxy.com';
  @override
  List<String> get aliases => const [];
}

/// Vido: a jwplayer sources line holds the HLS URL.
class VidoExtractor extends ExtractorApi {
  VidoExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vido';
  @override
  String get mainUrl => 'https://vido.lol';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url.replaceFirst('/e/', '/embed-'));
    final link = group1(page, r'sources:\s*\["(.*?)"\]');
    if (link == null || link.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: link,
        referer: url,
        isM3u8: true,
      ),
    ];
  }
}

/// Vidoza: the sourcesCode array is almost JSON; its keys only need quotes.
class VidozaExtractor extends ExtractorApi {
  VidozaExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vidoza';
  @override
  String get mainUrl => 'https://vidoza.net';
  @override
  List<String> get aliases => const ['https://videzz.net'];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url));
    final script = _scriptContaining(doc, 'sourcesCode');
    if (script.isEmpty) return const [];
    final marker = script.indexOf('sourcesCode:');
    var sourcesArray = script.substring(marker + 'sourcesCode:'.length);
    for (final key in ['src', 'type', 'label', 'res']) {
      sourcesArray = sourcesArray.replaceAll(RegExp('"?$key"?:'), '"$key":');
    }
    final start = sourcesArray.indexOf('[');
    final end = sourcesArray.lastIndexOf(']');
    if (start < 0 || end <= start) return const [];
    final data = _tryDecode(sourcesArray.substring(start, end + 1));
    if (data is! List) return const [];
    final links = <ExtractorLink>[];
    for (final stream in data) {
      final source = _textAt(stream, ['src']);
      if (source.isEmpty) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: source,
          quality: qualityFromName(_textAt(stream, ['res'])),
        ),
      );
    }
    return links;
  }
}

/// Vids: a constant holds the stream URL.
class VidsExtractor extends ExtractorApi {
  VidsExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vids';
  @override
  String get mainUrl => 'https://vids.st';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    final stream = group1(page, r'const url = "(.*?)";');
    if (stream == null) return const [];
    return [
      ExtractorLink(source: name, name: name, url: stream.replaceAll('\\', '')),
    ];
  }
}

/// Vidsonic: a hex-encoded, reversed stream URL.
class VidsonicExtractor extends ExtractorApi {
  VidsonicExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vidsonic';
  @override
  String get mainUrl => 'https://vidsonic.net';

  /// The encoded URL in [response]'s page.
  String extractEncodedVideoUrl(ExtractorResponse response) =>
      _between(response.body, 'const _0x1 = ', ';')?.replaceAll("'", '') ?? '';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final response = await send(url);
    final encoded = extractEncodedVideoUrl(response);
    if (encoded.isEmpty) return const [];
    final cleaned = encoded.replaceAll('|', '');
    final chars = <int>[
      for (var i = 0; i + 1 < cleaned.length; i += 2)
        int.tryParse(cleaned.substring(i, i + 2), radix: 16) ?? 0,
    ];
    final stream = String.fromCharCodes(chars).split('').reversed.join();
    if (stream.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: stream, isM3u8: true)];
  }
}

/// Vixeo: the stream config is a base64 JSON attribute.
class VixeoExtractor extends VidsonicExtractor {
  VixeoExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vixeo';
  @override
  String get mainUrl => 'https://vixeo.io';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final source = extractEncodedVideoUrl(await send(url));
    if (source.isEmpty) return const [];
    return [ExtractorLink(source: name, name: name, url: source, isM3u8: true)];
  }

  @override
  String extractEncodedVideoUrl(ExtractorResponse response) {
    final encoded = attrOfNode(
      selectFirst(parseHtml(response.body), '#streamsonic-player-root'),
      'data-config',
    );
    if (encoded == null || encoded.isEmpty) return '';
    try {
      final config = jsonDecode(String.fromCharCodes(base64ToBytes(encoded)));
      return _textAt(config, ['source']);
    } catch (_) {
      return '';
    }
  }
}

/// Vidstack: the API answers hex ciphertext; two candidate IVs are tried.
class VidStackExtractor extends ExtractorApi {
  VidStackExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vidstack';
  @override
  String get mainUrl => 'https://vidstack.io';
  @override
  List<String> get aliases => const ['https://server1.uns.bio'];

  static const String _key = 'kiemtienmua911ca';
  static const List<String> _ivs = ['1234567890oiuytr', '0123456789abcdef'];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final hash = url.split('#').last.split('/').last;
    final baseUrl = _originOf(url);
    final encoded = (await fetchText('$baseUrl/api/v1/video?id=$hash')).trim();
    String? decrypted;
    for (final iv in _ivs) {
      try {
        final clear = await aesCbcDecrypt(
          hexToBytes(encoded),
          utf8.encode(_key),
          utf8.encode(iv),
        );
        decrypted = utf8.decode(clear, allowMalformed: true);
        break;
      } catch (_) {}
    }
    if (decrypted == null) return const [];
    final m3u8 =
        group1(decrypted, r'"source":"(.*?)"')?.replaceAll(r'\/', '/') ?? '';
    final section = group1(decrypted, r'"subtitle":\{(.*?)\}');
    if (section != null) {
      for (final match in RegExp(
        r'"([^"]+)":\s*"([^"]+)"',
      ).allMatches(section)) {
        final lang = match.group(1) ?? '';
        final rawPath = (match.group(2) ?? '').split('#').first;
        if (rawPath.isEmpty) continue;
        final path = rawPath.replaceAll(r'\/', '/');
        addSubtitle(
          ExtractorSubtitle(
            url: fixUrl('$mainUrl$path', mainUrl),
            label: lang,
            language: lang,
          ),
        );
      }
    }
    if (m3u8.isEmpty) return const [];
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: m3u8,
        referer: url,
        isM3u8: true,
      ),
    ];
  }
}

/// Vk: the page holds every rendition as url<N> entries plus the HLS/DASH
/// manifests.
class VkExtractor extends ExtractorApi {
  VkExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vk';
  @override
  String get mainUrl => 'https://vkvideo.ru';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    const userAgent =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:144.0) '
        'Gecko/20100101 Firefox/144.0';
    final headers = <String, String>{
      'User-Agent': userAgent,
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'en-US,en;q=0.5',
      'Sec-GPC': '1',
      'Connection': 'keep-alive',
      'Upgrade-Insecure-Requests': '1',
      'Sec-Fetch-Dest': 'document',
      'Sec-Fetch-Mode': 'navigate',
      'Sec-Fetch-Site': 'none',
      'Sec-Fetch-User': '?1',
      'Priority': 'u=0, i',
      'Pragma': 'no-cache',
      'Cache-Control': 'no-cache',
    };
    final first = await send(url, headers: headers, followRedirects: false);
    final cookie = first.cookies.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
    final page = await fetchText(
      url,
      headers: {...headers, if (cookie.isNotEmpty) 'Cookie': cookie},
      followRedirects: false,
    );
    final links = <ExtractorLink>[];
    final playHeaders = <String, String>{
      'User-Agent': userAgent,
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.5',
      'Referer': '$mainUrl/',
    };
    for (final match in RegExp(
      r'"url([0-9]+)":"([^"]*)"',
      caseSensitive: false,
    ).allMatches(page)) {
      final video = (match.group(2) ?? '').replaceAll('\\', '');
      final quality = (match.group(1) ?? '').replaceAll('\\', '');
      if (video.isEmpty) continue;
      links.add(
        ExtractorLink(
          source: name,
          name: name,
          url: video,
          quality: qualityFromName(quality),
          referer: '$mainUrl/',
          headers: playHeaders,
        ),
      );
    }
    for (final linkType in ['dash_sep', 'hls']) {
      final video = group1(
        page,
        '"$linkType":"([^"]*)"',
        group: 1,
      )?.replaceAll('\\', '');
      if (video == null || video.isEmpty) continue;
      final type = linkType.contains('hls') ? 'HLS' : 'Dash';
      links.add(
        ExtractorLink(
          source: '$name $type',
          name: '$name $type',
          url: video,
          referer: '$mainUrl/',
          headers: playHeaders,
          isM3u8: linkType.contains('hls'),
        ),
      );
    }
    return links;
  }
}

/// Vtbe: the packed script holds the player setup.
class VtbeExtractor extends ExtractorApi {
  VtbeExtractor({super.fetch, super.decode});

  @override
  String get name => 'Vtbe';
  @override
  String get mainUrl => 'https://vtbe.to';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url, referer: mainUrl));
    final packed = _scriptContaining(doc, 'function(p,a,c,k,e,d)');
    if (packed.isEmpty) return const [];
    return _jwPlayerAll(this, getAndUnpack(packed), base: mainUrl);
  }
}

/// Wibufile: a src entry holds the file.
class WibufileExtractor extends ExtractorApi {
  WibufileExtractor({super.fetch, super.decode});

  @override
  String get name => 'Wibufile';
  @override
  String get mainUrl => 'https://wibufile.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final page = await fetchText(url);
    final video = group1(page, r'''src: ['"](.*?)['"]''');
    if (video == null) return const [];
    return [
      ExtractorLink(source: name, name: name, url: video, referer: '$mainUrl/'),
    ];
  }
}

/// XStreamCdn / Fembed (and mirrors): a POST to api/source/<id> returns the
/// files and caption tracks.
class XStreamCdnExtractor extends ExtractorApi {
  XStreamCdnExtractor({super.fetch, super.decode});

  @override
  String get name => 'XStreamCdn';
  @override
  String get mainUrl => 'https://embedsito.com';
  @override
  List<String> get aliases => const [
    'https://streamm4u.club',
    'https://fembed9hd.com',
    'https://cdnplayer.online',
    'https://kotakajair.xyz',
    'https://fembed.net',
    'https://rasa-cintaku-semakin-berantai.xyz',
    'https://layarkacaxxi.icu',
    'https://dbfilm.bar',
    'https://www.luxubu.review',
    'https://www.fembed.com',
    'https://fplayer.info',
    'https://fembed-hd.com',
  ];

  @override
  String getExtractorUrl(String id) => '$mainUrl/api/source/$id';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final headers = <String, String>{
      'Referer': url,
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; rv:78.0) '
          'Gecko/20100101 Firefox/78.0',
    };
    final domain = _originOf(url);
    final id = url.replaceFirst(RegExp(r'/+$'), '').split('/').last;
    final response = await send(
      '$domain/api/source/$id',
      method: 'POST',
      headers: headers,
    );
    final data = _tryDecode(response.body);
    if (data is! Map) return const [];
    final links = <ExtractorLink>[];
    if (data['success'] == true && data['data'] is List) {
      for (final source in data['data'] as List) {
        final file = _textAt(source, ['file']);
        if (file.isEmpty) continue;
        links.add(
          ExtractorLink(
            source: name,
            name: name,
            url: file,
            quality: qualityFromName(_textAt(source, ['label'])),
            referer: url,
          ),
        );
      }
    }
    final posterFile = _textAt(data, ['player', 'poster_file']);
    final parts = posterFile.split('/');
    final userData = parts.length > 2 ? parts[2] : '';
    final captions = data['captions'];
    if (captions is List) {
      for (final caption in captions) {
        final language = _textAt(caption, ['language']);
        final hash = _textAt(caption, ['hash']);
        final captionId = _textAt(caption, ['id']);
        final extension = _textAt(caption, ['extension']);
        if (captionId.isEmpty) continue;
        addSubtitle(
          ExtractorSubtitle(
            url:
                '$domain/asset/userdata/$userData/caption/$hash/'
                '$captionId.$extension',
            label: language,
            language: language,
          ),
        );
      }
    }
    return links;
  }
}

/// Zplayer: packed scripts hold the HLS URLs, each checked before use.
class ZplayerExtractor extends ExtractorApi {
  ZplayerExtractor({super.fetch, super.decode});

  @override
  String get name => 'Zplayer V2';
  @override
  String get mainUrl => 'https://v2.zplayer.live';
  @override
  List<String> get aliases => const [
    'https://zplayer.live',
    'https://streamhub.to',
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final doc = parseHtml(await fetchText(url));
    final links = <ExtractorLink>[];
    for (final script in scriptTexts(doc)) {
      if (!script.contains('eval(function(p,a,c,k,e,d)')) continue;
      final unpacked = getAndUnpack(script);
      for (final match in RegExp(
        r'((https?:)\/\/.*\.m3u8)',
      ).allMatches(unpacked)) {
        final m3u8 = match.group(0) ?? '';
        if (m3u8.isEmpty) continue;
        final check = await fetchText(m3u8, headers: {'Referer': url});
        if (!check.contains('EXTM3U')) continue;
        links.addAll(
          await resolveM3u8(
            m3u8,
            name: name,
            referer: url,
            headers: {'Referer': url},
          ),
        );
      }
    }
    return links;
  }
}

/// GDMirrorbot: an embed helper maps site keys to URLs, which are resolved by
/// the extractor of each host.
class GDMirrorbotExtractor extends ExtractorApi {
  GDMirrorbotExtractor({super.fetch, super.decode});

  @override
  String get name => 'GDMirrorbot';
  @override
  String get mainUrl => 'https://gdmirrorbot.nl';
  @override
  List<String> get aliases => const ['https://stream.techinmind.space'];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    String sid;
    String host;
    if (!url.contains('key=')) {
      sid = url.split('embed/').last;
      host = _originOf((await send(url)).url);
    } else {
      final pageText = await fetchText(url);
      final finalId = group1(pageText, r'FinalID\s*=\s*"([^"]+)"');
      final myKey = group1(pageText, r'myKey\s*=\s*"([^"]+)"');
      final idType = group1(pageText, r'idType\s*=\s*"([^"]+)"') ?? 'imdbid';
      final baseUrl = group1(pageText, r'let\s+baseUrl\s*=\s*"([^"]+)"');
      host = baseUrl == null ? '' : _originOf(baseUrl);
      var text = pageText;
      if (finalId != null && myKey != null) {
        String apiUrl;
        if (url.contains('/tv/')) {
          final season = group1(url, r'/tv/\d+/(\d+)/') ?? '1';
          final episode = group1(url, r'/tv/\d+/\d+/(\d+)') ?? '1';
          apiUrl =
              '$mainUrl/myseriesapi?tmdbid=$finalId&season=$season'
              '&epname=$episode&key=$myKey';
        } else {
          apiUrl = '$mainUrl/mymovieapi?$idType=$finalId&key=$myKey';
        }
        text = await fetchText(apiUrl);
      }
      final embedData = _tryDecode(text);
      final embedId = url.split('/').last;
      final first = _at(embedData, ['data', 0, 'fileslug']);
      sid = first is String && first.isNotEmpty ? first : embedId;
    }
    if (host.isEmpty) return const [];
    final helper = await send(
      '$host/embedhelper.php',
      method: 'POST',
      body: 'sid=$sid',
      headers: const {'content-type': 'application/x-www-form-urlencoded'},
    );
    final root = _tryDecode(helper.body);
    final siteUrls = _at(root, ['siteUrls']);
    if (siteUrls is! Map) return const [];
    final friendlyNames = _at(root, ['siteFriendlyNames']);
    final mresult = _decodeMresult(helper.body);
    if (mresult == null) return const [];
    final links = <ExtractorLink>[];
    for (final key in siteUrls.keys) {
      if (!mresult.containsKey(key)) continue;
      final base = '${siteUrls[key]}'.replaceFirst(RegExp(r'/+$'), '');
      final path = '${mresult[key]}'.replaceFirst(RegExp(r'^/+'), '');
      final fullUrl = '$base/$path';
      final friendly = _at(friendlyNames, ['$key'])?.toString() ?? '$key';
      try {
        if (friendly == 'StreamHG' || friendly == 'EarnVids') {
          links.addAll(
            await VidHideProExtractor(fetch: fetcher)
                .getUrl(fullUrl, referer: referer ?? mainUrl),
          );
        } else if (friendly == 'RpmShare' ||
            friendly == 'UpnShare' ||
            friendly == 'StreamP2p') {
          links.addAll(
            await VidStackExtractor(fetch: fetcher)
                .getUrl(fullUrl, referer: referer ?? mainUrl),
          );
        } else {
          final nested = nestedExtractorLookup?.call(fullUrl, fetcher);
          if (nested != null) {
            links.addAll(
              await nested.getUrl(fullUrl, referer: referer ?? mainUrl),
            );
          }
        }
      } catch (_) {}
    }
    return links;
  }

  Map<String, dynamic>? _decodeMresult(String responseText) {
    final marker = responseText.indexOf('"mresult":');
    if (marker < 0) return null;
    final raw = responseText.substring(marker + '"mresult":'.length).trimLeft();
    dynamic decoded;
    if (raw.startsWith('"')) {
      final base64 = raw.split('"').length > 1 ? raw.split('"')[1] : '';
      try {
        decoded = jsonDecode(String.fromCharCodes(base64ToBytes(base64)));
      } catch (_) {
        return null;
      }
    } else if (raw.startsWith('{')) {
      final json = extractJsonObject(responseText, '"mresult":');
      if (json.isEmpty) return null;
      decoded = _tryDecode(json);
    }
    if (decoded is Map) {
      return {for (final e in decoded.entries) '${e.key}': '${e.value}'};
    }
    return null;
  }
}

/// Set by the registry (`extractors.dart`) so multi-host extractors can
/// resolve nested links without importing the registry.
ExtractorApi? Function(String url, ExtractorFetch fetch)? nestedExtractorLookup;

/// A native YouTube resolver (set by the app when a platform bridge exists).
typedef YoutubeNativeResolver = Future<List<ExtractorLink>> Function(
    String url);

/// Set by the app: resolves YouTube URLs natively (Android's NewPipe
/// bridge). Null on platforms without one.
YoutubeNativeResolver? youtubeNativeResolver;

/// YouTube: the innertube player API. The iOS and Android clients still
/// answer without a login; their muxed formats or HLS manifest are used
/// first, and separate video-only renditions are returned (clearly labeled)
/// when that is all YouTube serves. When the app provides a native resolver
/// (NewPipe on Android) it is used as the last resort.
class YoutubeExtractor extends ExtractorApi {
  YoutubeExtractor({super.fetch, super.decode});

  @override
  String get name => 'YouTube';
  @override
  String get mainUrl => 'https://www.youtube.com';
  @override
  List<String> get aliases => const [
        'https://youtu.be',
        'https://youtube-nocookie.com',
      ];

  static const List<List<String>> _clients = <List<String>>[
    <String>[
      'IOS',
      '20.10.4',
      'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 '
          'like Mac OS X; en_US)',
    ],
    <String>[
      'ANDROID',
      '20.10.38',
      'com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip',
    ],
  ];

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final videoId = group1(
        url, r'(?:v=|youtu\.be/|/shorts/|/embed/|/live/)([a-zA-Z0-9_-]{6,})');
    if (videoId == null) return const [];
    var adaptiveFallback = const <ExtractorLink>[];
    for (final client in _clients) {
      final player = await _player(videoId, client);
      if (player == null) continue;
      final links = _linksOf(player);
      if (links.isNotEmpty) return links;
      if (adaptiveFallback.isEmpty) adaptiveFallback = _adaptiveOf(player);
    }
    // NewPipe (Android) deciphers everything, including a DASH manifest that
    // carries audio and video together.
    final native = youtubeNativeResolver;
    if (native != null) {
      try {
        final links = await native(url);
        if (links.isNotEmpty) return links;
      } catch (_) {}
    }
    return adaptiveFallback;
  }

  Future<Map<String, dynamic>?> _player(
      String videoId, List<String> client) async {
    final extra = client[0] == 'IOS'
        ? <String, dynamic>{
            'deviceMake': 'Apple',
            'deviceModel': 'iPhone16,2',
            'osName': 'iPhone',
            'osVersion': '18.3.2.22D82',
          }
        : <String, dynamic>{
            'androidSdkVersion': 34,
            'osName': 'Android',
            'osVersion': '14',
          };
    try {
      final response = await postJson(
        '$mainUrl/youtubei/v1/player?prettyPrint=false',
        <String, dynamic>{
          'context': <String, dynamic>{
            'client': <String, dynamic>{
              'clientName': client[0],
              'clientVersion': client[1],
              'hl': 'en',
              'gl': 'US',
              ...extra,
            },
          },
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
        },
        headers: <String, String>{
          'User-Agent': client[2],
          'X-YouTube-Client-Name': client[0] == 'IOS' ? '5' : '3',
          'X-YouTube-Client-Version': client[1],
          'Origin': mainUrl,
          'Referer': '$mainUrl/',
        },
      );
      final player = _tryDecode(response.body);
      if (player is! Map) return null;
      final status = _textAt(player, ['playabilityStatus', 'status']);
      if (status.isNotEmpty &&
          status != 'OK' &&
          status != 'CONTENT_CHECK_REQUIRED') {
        return null;
      }
      return Map<String, dynamic>.from(player);
    } catch (_) {
      return null;
    }
  }

  List<ExtractorLink> _linksOf(Map<String, dynamic> player) {
    final streaming = _at(player, ['streamingData']);
    final links = <ExtractorLink>[];
    void addFormats(Object? formats) {
      if (formats is! List) return;
      for (final item in formats) {
        final file = _textAt(item, ['url']);
        if (!file.startsWith('http')) continue;
        if (_textAt(item, ['mimeType']).startsWith('audio/')) continue;
        final height = int.tryParse(_textAt(item, ['height'])) ?? 0;
        links.add(ExtractorLink(
          source: name,
          name: height > 0 ? '$name ${height}p' : name,
          url: file,
          quality: height > 0 ? height : null,
        ));
      }
    }

    addFormats(_at(streaming, ['formats']));
    final hls = _textAt(streaming, ['hlsManifestUrl']);
    if (hls.isNotEmpty) {
      links.add(
          ExtractorLink(source: name, name: '$name HLS', url: hls, isM3u8: true));
    }
    return links;
  }

  /// The separate video renditions (no audio), best per height.
  List<ExtractorLink> _adaptiveOf(Map<String, dynamic> player) {
    final adaptive = _at(player, ['streamingData', 'adaptiveFormats']);
    final links = <ExtractorLink>[];
    final seen = <int>{};
    if (adaptive is List) {
      for (final item in adaptive) {
        if (!_textAt(item, ['mimeType']).startsWith('video/')) continue;
        final file = _textAt(item, ['url']);
        if (!file.startsWith('http')) continue;
        final height = int.tryParse(_textAt(item, ['height'])) ?? 0;
        if (!seen.add(height)) continue;
        links.add(ExtractorLink(
          source: name,
          name: height > 0 ? '$name ${height}p (video only)' : '$name (video only)',
          url: file,
          quality: height > 0 ? height : null,
        ));
      }
    }
    return links;
  }
}

/// Whether [script] looks like a jwplayer setup the parser can read.
bool _canParseJwScript(String script) =>
    script.contains('sources:') ||
    script.contains('"sources"') ||
    script.contains('jwplayer(');

/// The value at [path] in a decoded JSON tree, or null.
dynamic _at(dynamic value, List<Object> path) {
  var current = value;
  for (final key in path) {
    if (key is int) {
      if (current is! List || key >= current.length) return null;
      current = current[key];
    } else {
      if (current is! Map) return null;
      current = current[key];
    }
  }
  return current;
}

/// [path] in a decoded JSON tree as text, or '' when it is missing.
String _textAt(dynamic value, List<Object> path) =>
    _at(value, path)?.toString() ?? '';

/// Decoded JSON, or null when [source] is not valid JSON.
dynamic _tryDecode(String source) {
  try {
    return jsonDecode(source);
  } catch (_) {
    return null;
  }
}

/// The text between [start] and [end] in [source], or null.
String? _between(String source, String start, String end) {
  final from = source.indexOf(start);
  if (from < 0) return null;
  final begin = from + start.length;
  final to = source.indexOf(end, begin);
  if (to < 0) return null;
  return source.substring(begin, to);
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
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      GdriveplayerExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      GUploadExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      GofileExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      FilesimExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      FlyfileExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      HxfileExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      StreamhubExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      StreamlareExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      UqloadExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      AcefileExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      DailymotionExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      EmbedgramExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      EvoloadExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      FastreamExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      FilegramExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      FirestreamExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      GamoVideoExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      HexloadExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      JeniusplayExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      LinkboxExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      MailRuExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      MaxstreamExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      MoviehabExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      Mp4UploadExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      MvidooExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      OdnoklassnikiExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      PeaceMakerstExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      PlayerVoxzerExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      PlayLtExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      PlaymateExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      RabbitstreamExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      MegacloudExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      RapidVidExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      SBPlayExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      SecvideoOnlineExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      SeenStExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      SibNetExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      SobreatsesuypExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      StreamcashExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      StreamoUploadExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      StreamSBExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      StreamSilkExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      SupervideoExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      TantifilmExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      TauVideoExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      TRsTXExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      Up4StreamExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      UpstreamExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      ByseSXExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      CdaExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      CineMMRedirectExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      CloudMailRuExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      ContentXExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      EmturbovidExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      GoodstreamExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      HDMomPlayerExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      HDPlayerSystemExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      StreamEmbedExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      UserscloudExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      UservideoExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VicloudExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VidaraExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VideaExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VideoSeyredExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VidmolyExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VidMoxyExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VidoExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VidozaExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VidsExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VidsonicExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VixeoExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VidStackExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VkExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      VtbeExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      WibufileExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      XStreamCdnExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      ZplayerExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      GDMirrorbotExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      YoutubeExtractor(fetch: fetch, decode: decode),
];
