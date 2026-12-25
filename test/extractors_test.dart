// The native extractors and HTML/HLS helpers, exercised against saved pages
// (the fetch/JSON hooks are replaced with fixtures).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:buckme_savings/extractors/crypto.dart';
import 'package:buckme_savings/extractors/dom.dart';
import 'package:buckme_savings/extractors/extractor_api.dart';
import 'package:buckme_savings/extractors/extractors.dart';
import 'package:buckme_savings/extractors/html.dart';
import 'package:buckme_savings/extractors/js.dart';
import 'package:buckme_savings/extractors/network.dart';
import 'package:buckme_savings/extractors/subtitles.dart';
import 'package:buckme_savings/extractors/text.dart';

void main() {
  group('extractor helpers', () {
    test('fixUrl resolves every shape', () {
      const base = 'https://site.com/watch/1';
      expect(fixUrl('https://cdn.example.com/a.m3u8', base),
          'https://cdn.example.com/a.m3u8');
      expect(fixUrl('//cdn.example.com/a.mp4', base),
          'https://cdn.example.com/a.mp4');
      expect(fixUrl('/files/a.mp4', base), 'https://site.com/files/a.mp4');
      expect(fixUrl('a.mp4', base), 'https://site.com/watch/a.mp4');
      expect(fixUrl(r'https:\/\/cdn.example.com\/a.mp4', base),
          'https://cdn.example.com/a.mp4');
      expect(fixUrl('//cdn.example.com/a.mp4', 'http://site.com/watch'),
          'http://cdn.example.com/a.mp4');
      expect(fixUrl('?page=2', 'https://site.com/watch/1'),
          'https://site.com/watch/1?page=2');
      expect(fixUrl('../b.mp4', 'https://site.com/watch/a/index.html'),
          'https://site.com/watch/b.mp4');
      expect(fixUrl('', base), '');
      expect(httpsify('cdn.test/a'), 'https://cdn.test/a');
      expect(httpsify('//cdn.test/a'), 'https://cdn.test/a');
    });

    test('attrOf reads quoted and unquoted attributes', () {
      const html = '''
<a id="downloadButton" class="btn" href="https://x.test/file.mp4">Download</a>
<img src="/cover.jpg" data-id=7>
''';
      expect(attrOf(html, 'a', 'href', id: 'downloadButton'),
          'https://x.test/file.mp4');
      expect(attrOf(html, 'a', 'href'), 'https://x.test/file.mp4');
      expect(attrOf(html, 'img', 'src'), '/cover.jpg');
      expect(attrOf(html, 'img', 'data-id'), '7');
      expect(attrOf(html, 'a', 'href', id: 'missing'), isNull);
      expect(attrOf(html, 'video', 'src'), isNull);
      expect(attrOf('<a data-href="/wrong" href="/right">x</a>', 'a', 'href'),
          '/right');
    });

    test('metaContent reads either attribute order', () {
      expect(
          metaContent(
              '<meta property="og:video:secure_url" '
              'content="https://cdn.test/master.m3u8">',
              'og:video:secure_url'),
          'https://cdn.test/master.m3u8');
      expect(
          metaContent(
              "<meta content='https://cdn.test/a.mp4' "
              "property='og:video'>",
              'og:video'),
          'https://cdn.test/a.mp4');
      expect(metaContent('<meta name="x" content="y">', 'og:video'), isNull);
    });

    test('titleOf and scripts read the document', () {
      const html = '<html><head><title>Film 720p</title></head><body>'
          '<script>var a = 1;</script>'
          '<script type="text/javascript">var b = 2;</script>'
          '</body></html>';
      expect(titleOf(html), 'Film 720p');
      expect(scripts(html), ['var a = 1;', 'var b = 2;']);
      expect(titleOf('<html></html>'), '');
    });

    test('qualityFromName finds a height or nothing', () {
      expect(qualityFromName('Film 1080p'), 1080);
      expect(qualityFromName('720P copy'), 720);
      expect(qualityFromName('4K'), 2160);
      expect(qualityFromName('1080'), 1080);
      expect(qualityFromName('HD 480'), 480);
      expect(qualityFromName('Full HD'), 1080);
      expect(qualityFromName('no label'), isNull);
      expect(qualityFromName('Film 2024'), isNull);
      expect(qualityFromName(null), isNull);
      expect(qualityLabel(2160), '4K');
      expect(qualityLabel(1440), '2K');
      expect(qualityLabel(720), '720p');
      expect(qualityLabel(null), '');
    });

    test('extractJsonObject reads balanced JSON after a marker', () {
      const html = '<script>var x = 1; var ytInitialData = '
          '{"a":{"b":"}"},"c":[1,2]}; var next = 2;</script>';
      expect(extractJsonObject(html, 'ytInitialData'),
          '{"a":{"b":"}"},"c":[1,2]}');
      expect(extractJsonObject(html, 'missing'), '');
      expect(extractJsonObject('no brace after marker x=1', 'x='), '');
    });

    test('parseHls reads attributes, media tracks and skips trick play', () {
      const master = '''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES,URI="audio/en.m3u8"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Spanish",LANGUAGE="es",URI="subs/es.m3u8"
#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=100000,URI="iframe.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720,CODECS="avc1.4d401f,mp4a.40.2",AUDIO="aud",SUBTITLES="subs"
720/index.m3u8
''';
      final hls = parseHls(master, 'https://cdn.test/x/master.m3u8');
      expect(hls.variants, hasLength(1));
      expect(hls.variants.single.quality, 720);
      expect(hls.variants.single.bandwidth, 2400000);
      expect(hls.variants.single.codecs, 'avc1.4d401f,mp4a.40.2');
      expect(hls.variants.single.audioGroup, 'aud');
      expect(hls.media.map((m) => m.type).toList(), ['AUDIO', 'SUBTITLES']);
      expect(hls.media.first.uri, 'https://cdn.test/x/audio/en.m3u8');
      expect(hls.media.first.defaultTrack, isTrue);
      expect(hls.media.last.language, 'es');
      const trick = '#EXTM3U\n#EXT-X-I-FRAMES-ONLY\n#EXTINF:4,\nseg.ts\n';
      expect(parseM3u8(trick, 'https://cdn.test/trick.m3u8'), isEmpty);
      expect(
          parseM3u8('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlow.m3u8\n',
                  'https://cdn.test/master.m3u8')
              .single
              .bandwidth,
          1);
    });

    test('subtitle and string helpers normalize labels and match hosts', () {
      expect(normalizeLanguage('English - CC'), 'en');
      expect(normalizeLanguage('Spanish'), 'es');
      expect(normalizeLanguage('pt-BR'), 'pt');
      expect(normalizeLanguage('eng'), 'en');
      expect(normalizeLanguage('Unknown language'), '');
      expect(languageName('en'), 'English');
      expect(languageName('es'), 'Spanish');
      expect(partialRatio('abc', 'xxabcxx'), 1.0);
      expect(similarity('sendvid.com', 'sendvid.co'), greaterThan(0.8));
      expect(levenshtein('kitten', 'sitting'), 3);
    });

    test('manifestLinks sorts the qualities best first', () {
      final links = manifestLinks('{"auto":"https://cdn.test/auto.m3u8",'
          '"720":"https://cdn.test/720.m3u8",'
          '"1080":"https://cdn.test/1080.m3u8",'
          '"broken":"not-a-url"}');
      expect(links.map((l) => l.quality).toList(), ['1080p', '720p', 'Auto']);
      expect(links.first.url, 'https://cdn.test/1080.m3u8');
    });

    test('parseM3u8 splits a master playlist by resolution', () {
      const master = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
360/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720
https://cdn.test/720.m3u8
''';
      final variants = parseM3u8(master, 'https://cdn.test/abc/master.m3u8');
      expect(variants.map((v) => v.quality).toList(), [360, 720]);
      expect(variants[0].url, 'https://cdn.test/abc/360/index.m3u8');
      expect(variants[1].url, 'https://cdn.test/720.m3u8');
    });

    test('parseM3u8 keeps a variant without a resolution', () {
      const mixed = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=500000
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720
high/index.m3u8
''';
      final variants = parseM3u8(mixed, 'https://cdn.test/x/master.m3u8');
      expect(variants.map((v) => v.quality).toList(), [null, 720]);
      expect(variants[0].url, 'https://cdn.test/x/low/index.m3u8');
      expect(variants[1].url, 'https://cdn.test/x/high/index.m3u8');
    });

    test('parseM3u8 returns a media playlist as itself', () {
      const media = '''#EXTM3U
#EXT-X-TARGETDURATION:4
#EXTINF:4.0,
seg0.ts
''';
      final one = parseM3u8(media, 'https://cdn.test/360/index.m3u8');
      expect(one, hasLength(1));
      expect(one.first.url, 'https://cdn.test/360/index.m3u8');
      expect(one.first.quality, isNull);
      expect(parseM3u8('not a playlist', 'https://cdn.test/x'), isEmpty);
    });
  });

  group('dom helpers', () {
    const page = '''
<html><head><title>Film 720p</title>
<meta property="og:video" content="https://cdn.test/a.mp4">
<script>var a = 1;</script></head>
<body><div class="dl-btn-label">My Film 1080p</div>
<a id="downloadButton" class="btn" href="/download">Get</a>
<video><source src="//cdn.test/v.mp4" title="HD"></video></body></html>
''';

    test('parses, queries, reads attributes and text', () {
      final doc = parseHtml(page);
      expect(titleOfDom(doc), 'Film 720p');
      expect(metaContentOf(doc, 'og:video'), 'https://cdn.test/a.mp4');
      final label = selectFirst(doc, 'div.dl-btn-label');
      expect(textOf(label), 'My Film 1080p');
      expect(ownTextOf(label), 'My Film 1080p');
      expect(htmlOf(label), 'My Film 1080p');
      final link = selectFirst(doc, 'a#downloadButton');
      expect(attrOfNode(link, 'href'), '/download');
      expect(attrOfNode(link, 'CLASS'), 'btn');
      expect(attrOfNode(selectFirst(doc, 'video source'), 'src'),
          '//cdn.test/v.mp4');
      expect(attrOfNode(selectFirst(doc, 'a#missing'), 'href'), isNull);
      expect(selectAll(doc, 'div, a').length, 2);
      expect(scriptTexts(doc).single, contains('var a = 1;'));
      expect(selectFirst(doc.body!, 'a')?.id, 'downloadButton');
    });

    test('formFields, getPostForm and embeddedUrls', () {
      const formHtml = '''
<form action="/login" method="post">
<input type="hidden" name="op" value="login">
<input type="text" name="user" value="alice">
<input type="checkbox" name="remember" checked>
<input type="checkbox" name="spam">
<select name="mode"><option value="a">A</option><option value="b" selected>B</option></select>
<input type="submit" name="go" value="Go">
</form>
<iframe src="https://player.test/embed/1"></iframe>
<iframe src="//cdn.test/frame"></iframe>
<iframe src="https://player.test/embed/1"></iframe>
''';
      expect(formFields(formHtml), {
        'op': 'login',
        'user': 'alice',
        'remember': '',
        'mode': 'b',
      });
      expect(getPostForm(formHtml), 'op=login&user=alice&remember=&mode=b');
      expect(getPostForm('<div>none</div>'), isNull);
      expect(embeddedUrls(formHtml, 'https://host.test/page'), [
        'https://player.test/embed/1',
        'https://cdn.test/frame',
      ]);
    });

    test('missing title/meta and nested text', () {
      final doc = parseHtml('<div>outer <span>inner</span></div>');
      expect(titleOfDom(doc), '');
      expect(metaContentOf(doc, 'og:video'), isNull);
      final div = selectFirst(doc, 'div');
      expect(textOf(div), 'outer inner');
      expect(ownTextOf(div), 'outer');
    });
  });

  group('crypto and encoding helpers', () {
    test('md5, hex, base64 and url helpers', () {
      expect(md5Hex('hello'), '5d41402abc4b2a76b9719d911017c592');
      expect(bytesToHex([0, 15, 255]), '000fff');
      expect(hexToBytes('000fFf'), [0, 15, 255]);
      expect(() => hexToBytes('abc'), throwsArgumentError);
      expect(bytesToBase64([1, 2, 3]), 'AQID');
      expect(base64ToBytes('AQID'), [1, 2, 3]);
      expect(urlDecode('a+b%20c'), 'a b c');
      expect(urlEncode('a b/c'), 'a%20b%2Fc');
    });

    test('AES-CBC matches a standard vector without padding', () async {
      final key = hexToBytes('2b7e151628aed2a6abf7158809cf4f3c');
      final iv = hexToBytes('000102030405060708090a0b0c0d0e0f');
      final pt = hexToBytes('6bc1bee22e409f96e93d7e117393172a');
      final ct = await aesCbcEncrypt(pt, key, iv, padding: false);
      expect(bytesToHex(ct), '7649abac8119b246cee98e9b12e9197d');
      expect(await aesCbcDecrypt(ct, key, iv, padding: false), pt);
      final padded = await aesCbcEncrypt(utf8.encode('hello'), key, iv);
      expect(utf8.decode(await aesCbcDecrypt(padded, key, iv)), 'hello');
      await expectLater(aesCbcEncrypt([1], [1, 2], iv),
          throwsA(isA<ArgumentError>()));
      await expectLater(
          aesCbcEncrypt([1], key, [1]), throwsA(isA<ArgumentError>()));
    });

    test('EVP_BytesToKey and CryptoJS Salted__ match known output', () async {
      final derived =
          deriveKeyAndIv(utf8.encode('secret'), [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(bytesToHex(derived.sublist(0, 32)),
          'c9e5a1bd216dbe1317e230cef48f38ee7f0e17ad64022144bccec4a1aa2879ab');
      expect(bytesToHex(derived.sublist(32, 48)),
          'e24b32bbbc4ef02ecbcb6576523ad893');
      const encoded = 'U2FsdGVkX18BAgMEBQYHCN4vTQH4jGLp+Wak1VrMt48=';
      expect(await cryptoJsDecrypt('secret', encoded), 'hello');
      expect(
          await cryptoJsEncrypt('secret', 'hello',
              salt: [1, 2, 3, 4, 5, 6, 7, 8]),
          encoded);
      await expectLater(cryptoJsDecrypt('secret', 'aGVsbG8='),
          throwsA(isA<ArgumentError>()));
    });
  });

  group('js helpers', () {
    const packed = "eval(function(p,a,c,k,e,d){e=function(c){return c};"
        "if(!''.replace(/^/,String)){while(c--)d[c]=k[c]||c;"
        "k=[function(e){return d[e]}];e=function(){return'\\\\w+'};c=1};"
        "while(c--)if(k[c])p=p.replace(new RegExp('\\\\b'+e(c)+'\\\\b','g'),k[c]);"
        "return p}('0.1.2',10,3,'var|foo|bar'.split('|'),0,{}))";

    test('unpacks a packed script and leaves plain text alone', () {
      expect(unpackPacker(packed), 'var.foo.bar');
      expect(getAndUnpack('prefix $packed suffix'), 'prefix var.foo.bar suffix');
      expect(getAndUnpack('var plain = 1;'), 'var plain = 1;');
      expect(getPacked(packed), isNotNull);
      expect(getPacked('var plain = 1;'), isNull);
      expect(unpackPacker('var plain = 1;'), isNull);
    });

    test('decodes higher radix tokens', () {
      const base62 = "eval(function(p,a,c,k,e,r){return p}"
          "('a.b',62,12,'0|1|2|3|4|5|6|7|8|9|ten|eleven'.split('|'),0,{}))";
      expect(unpackPacker(base62), 'ten.eleven');
    });
  });

  group('extractors', () {
    test('Internet Archive finds its playable downloads', () async {
      const page = '''
<a href="https://archive.org/download/item/film_720p.mp4">720p</a>
<a href="/download/item/An%20Intro.mp4?cnt=0">Intro</a>
<a href="/download/item/notes.txt">Notes</a>
<meta property="og:video" content="https://archive.org/download/item/meta.mp4">
''';
      final ex = InternetArchiveExtractor(fetch: (_) async => ExtractorResponse.ok(page));
      final links = await ex.getUrl('https://archive.org/details/item');
      expect(links, hasLength(2));
      expect(links[0].name, 'film_720p.mp4');
      expect(links[0].url, 'https://archive.org/download/item/film_720p.mp4');
      expect(links[0].quality, 720);
      expect(links[1].name, 'An Intro.mp4');
      expect(links[1].url,
          'https://archive.org/download/item/An%20Intro.mp4?cnt=0');
      expect(links[1].quality, isNull);
    });

    test('Internet Archive falls back to the video meta', () async {
      const page =
          '<meta property="og:video" content="https://archive.org/download/x/f.mp4">';
      final ex = InternetArchiveExtractor(fetch: (_) async => ExtractorResponse.ok(page));
      final links = await ex.getUrl('https://archive.org/details/x');
      expect(links.single.url, 'https://archive.org/download/x/f.mp4');
    });

    test('Blogger reads the streams array', () async {
      const page = '''
<html><body><script>var cfg = {
"streams":[
  {"play_url":"https://video.test/360.mp4","format_id":18},
  {"play_url":"https://video.test/720.mp4","format_id":22},
  {"play_url":"https://video.test/hd.mp4","format_id":37}
]};</script></body></html>
''';
      final ex = BloggerExtractor(
          fetch: (_) async => ExtractorResponse.ok(page), decode: (source) => jsonDecode(source));
      final links =
          await ex.getUrl('https://www.blogger.com/video.g?token=x');
      expect(links.map((l) => l.quality).toList(), [360, 720, null]);
      expect(links.first.url, 'https://video.test/360.mp4');
      expect(links.first.name, '360p');
      expect(links.first.referer, 'https://www.youtube.com/');
      expect(links[2].name, 'Blogger');
    });

    test('Mediafire reads the download button', () async {
      const page = '''
<div class="dl-btn-label">My Film 1080p</div>
<a class="button" id="downloadButton" href="https://download123.mediafire.com/file/film.mp4/file">Download</a>
''';
      final ex = MediafireExtractor(fetch: (_) async => ExtractorResponse.ok(page));
      final links =
          await ex.getUrl('https://www.mediafire.com/file/abc/film.mp4/file');
      expect(links.single.quality, 1080);
      expect(links.single.name, '1080p');
      expect(links.single.url,
          'https://download123.mediafire.com/file/film.mp4/file');
      final empty = MediafireExtractor(fetch: (_) async => ExtractorResponse.ok('<html></html>'));
      expect(await empty.getUrl('https://www.mediafire.com/file/x/y'), isEmpty);
    });

    test('Sendvid splits its HLS playlist', () async {
      final pages = <String, String>{
        'https://sendvid.com/embed/abc':
            '<html><head><meta property="og:video:secure_url" '
                'content="https://vid.sendvid.com/abc/master.m3u8">'
                '</head></html>',
        'https://vid.sendvid.com/abc/master.m3u8': '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
360/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720
720/index.m3u8
''',
      };
      final requested = <String>[];
      final ex = SendvidExtractor(fetch: (request) async {
        requested.add(request.url);
        return ExtractorResponse.ok(pages[request.url] ?? '',
            url: request.url);
      });
      final links = await ex.getUrl('https://sendvid.com/embed/abc');
      expect(requested,
          ['https://sendvid.com/embed/abc', 'https://vid.sendvid.com/abc/master.m3u8']);
      expect(links.map((l) => l.quality).toList(), [360, 720]);
      expect(links.first.url, 'https://vid.sendvid.com/abc/360/index.m3u8');
      expect(links.first.isM3u8, isTrue);
    });

    test('JWPlayer reads unquoted sources with trailing commas', () async {
      const page = '''
<script>
jwplayer("vplayer").setup({
  sources: [{
    file: "https://cdn.test/master.m3u8",
    label: "1080p",
    type: "hls",
  }],
  tracks: []
});
</script>
''';
      final ex = JwPlayerExtractor(
          fetch: (_) async => ExtractorResponse.ok(page), decode: (source) => jsonDecode(source));
      final links = await ex.getUrl('https://site.test/embed/1');
      expect(links.single.url, 'https://cdn.test/master.m3u8');
      expect(links.single.name, '1080p');
      expect(links.single.quality, 1080);
      expect(links.single.isM3u8, isTrue);
      expect(links.single.referer, 'https://site.test/embed/1');
    });

    test('JWPlayer falls back to an HLS url in the script', () async {
      const page = '<script>jwplayer("v").setup({ sources: [{ file: links.hls, '
          'type: "hls" }], "hls2": '
          '"https://cdn.test/stream/master.m3u8?t=1" });</script>';
      final ex = JwPlayerExtractor(
          fetch: (_) async => ExtractorResponse.ok(page), decode: (source) => jsonDecode(source));
      final links = await ex.getUrl('https://site.test/embed/2');
      expect(links.single.url, 'https://cdn.test/stream/master.m3u8?t=1');
      expect(links.single.isM3u8, isTrue);
    });

    test('JWPlayer reads caption tracks and link headers', () async {
      const page = '''
<script>
jwplayer("v").setup({
  sources: [{ file: "https://cdn.test/master.m3u8", label: "720p" }],
  tracks: [
    { file: "https://cdn.test/subs/en.vtt", kind: "captions", label: "English" },
    { file: "https://cdn.test/subs/es.vtt", kind: "subtitles", label: "Spanish" },
    { file: "https://cdn.test/poster.jpg", kind: "thumbnails", label: "Thumb" }
  ]
});
</script>
''';
      final ex = JwPlayerExtractor(
          fetch: (_) async => ExtractorResponse.ok(page),
          decode: (source) => jsonDecode(source));
      final result = await ex.extract('https://site.test/embed/3');
      expect(result.links.single.url, 'https://cdn.test/master.m3u8');
      expect(result.links.single.allHeaders,
          {'Referer': 'https://site.test/embed/3'});
      expect(result.subtitles.map((s) => s.url).toList(),
          ['https://cdn.test/subs/en.vtt', 'https://cdn.test/subs/es.vtt']);
      expect(result.subtitles.first.label, 'English');
      expect(result.subtitles.first.kind, 'captions');
    });

    test('Generic m3u8 splits a playlist URL', () async {
      final requested = <String>[];
      final ex = GenericM3u8Extractor(fetch: (request) async {
        requested.add(request.url);
        return ExtractorResponse.ok('#EXTM3U\n'
            '#EXT-X-STREAM-INF:RESOLUTION=1920x1080\n'
            'high/index.m3u8\n', url: request.url);
      });
      final links = await ex.getUrl('https://cdn.test/master.m3u8');
      expect(requested, ['https://cdn.test/master.m3u8']);
      expect(links.single.quality, 1080);
      expect(links.single.url, 'https://cdn.test/high/index.m3u8');
    });

    test('Generic m3u8 finds a playlist in a page', () async {
      final ex = GenericM3u8Extractor(fetch: (request) async {
        if (request.url == 'https://site.test/watch') {
          return ExtractorResponse.ok('<script>var hls = '
              '"https://cdn.test/path/master.m3u8?token=1";</script>',
              url: request.url);
        }
        return ExtractorResponse.ok('#EXTM3U\n#EXTINF:4,\nseg.ts\n',
            url: request.url);
      });
      final links = await ex.getUrl('https://site.test/watch');
      expect(links.single.url, 'https://cdn.test/path/master.m3u8?token=1');
      expect(links.single.isM3u8, isTrue);
    });

    test('YourUpload reads jwplayerOptions', () async {
      const page = '''
<html><head><title>My Video 720p - YourUpload</title></head><body>
<script>
var jwplayerOptions = {
file: 'https://stream.yourupload.test/abc/video.mp4',
image: "https://img.test/thumb.jpg",
};
jwplayer("player").setup(jwplayerOptions);
</script></body></html>
''';
      final ex = YourUploadExtractor(fetch: (_) async => ExtractorResponse.ok(page));
      final links = await ex.getUrl('https://www.yourupload.com/watch/abc');
      expect(links.single.url,
          'https://stream.yourupload.test/abc/video.mp4');
      expect(links.single.quality, 720);
      expect(links.single.name, '720p');
    });

    test('PixelDrain turns a file page into its download API', () async {
      final ex = PixelDrainExtractor();
      final links = await ex.getUrl('https://pixeldrain.com/u/AbC123');
      expect(links.single.url,
          'https://pixeldrain.com/api/file/AbC123?download');
    });

    test('Krakenfiles reads the embed source', () async {
      final ex = KrakenfilesExtractor(fetch: (request) async {
        expect(request.url, 'https://krakenfiles.com/embed-video/abc123');
        return ExtractorResponse.ok('<video><source '
            'src="//cdn.krakenfiles.test/v/abc.mp4" '
            'type="video/mp4"></video>', url: request.url);
      });
      final links =
          await ex.getUrl('https://krakenfiles.com/view/abc123/file.html');
      expect(links.single.url, 'https://cdn.krakenfiles.test/v/abc.mp4');
      final relative = KrakenfilesExtractor(
          fetch: (_) async =>
              ExtractorResponse.ok('<source src="/storage/abc.mp4" type="video/mp4">'));
      final rel = await relative.getUrl('https://krakenfiles.com/view/abc123/x');
      expect(rel.single.url, 'https://krakenfiles.com/storage/abc.mp4');
    });
  });

  group('extractorFor', () {
    test('routes by host and falls back to the generic extractor', () {
      expect(extractorFor('https://www.mediafire.com/file/x'),
          isA<MediafireExtractor>());
      expect(extractorFor('https://sub.sendvid.com/embed/x'),
          isA<SendvidExtractor>());
      expect(extractorFor('https://pixeldrain.com/u/x'),
          isA<PixelDrainExtractor>());
      expect(extractorFor('https://archive.org/details/x'),
          isA<InternetArchiveExtractor>());
      expect(extractorFor('https://cdn.test/live/master.m3u8'),
          isA<GenericM3u8Extractor>());
      expect(extractorFor('https://random.test/page'),
          isA<GenericM3u8Extractor>());
      expect(extractorFor('http://random.test/page'), isNull);
      expect(extractorFor('not a url'), isNull);
      expect(extractorFor('https://sendvid.co/embed/x'),
          isA<SendvidExtractor>());
      expect(extractorFor('https://mediafire.net/file/x'),
          isA<MediafireExtractor>());
    });

    test('resolveM3u8 records subtitles and keeps the master for separate audio',
        () async {
      const master = '''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",LANGUAGE="en",URI="audio/en.m3u8"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Spanish",LANGUAGE="es",URI="subs/es.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720,AUDIO="aud"
720/index.m3u8
''';
      final ex = _ProbeExtractor(
          fetch: (request) async =>
              ExtractorResponse.ok(master, url: request.url));
      final links = await ex.resolveM3u8('https://cdn.test/x/master.m3u8',
          referer: 'https://ref.test/', headers: {'User-Agent': 'UA'});
      expect(links.single.url, 'https://cdn.test/x/master.m3u8');
      expect(links.single.referer, 'https://ref.test/');
      expect(links.single.headers, {'User-Agent': 'UA'});
      expect(ex.subtitles.single.url, 'https://cdn.test/x/subs/es.m3u8');
      expect(ex.subtitles.single.language, 'es');
      expect(ex.subtitles.single.label, 'Spanish');
    });

    test('extractMedia follows embedded frames to known hosts', () async {
      final pages = <String, String>{
        'https://wrapper.test/watch':
            '<html><body><iframe src="https://www.mediafire.com/file/abc/f">'
                '</iframe></body></html>',
        'https://www.mediafire.com/file/abc/f':
            '<div class="dl-btn-label">Film 720p</div>'
                '<a id="downloadButton" '
                'href="https://download.mediafire.test/f.mp4">Download</a>',
      };
      final result = await extractMedia('https://wrapper.test/watch',
          fetch: (request) async =>
              ExtractorResponse.ok(pages[request.url] ?? '', url: request.url));
      expect(result.links.single.url, 'https://download.mediafire.test/f.mp4');
      expect(result.links.single.quality, 720);
    });

    test('extractMedia runs the page extractor best quality first', () async {
      const page = '<div class="dl-btn-label">Film 1080p</div>'
          '<a id="downloadButton" href="https://download.mediafire.test/f.mp4">'
          'Download</a>';
      final result =
          await extractMedia('https://www.mediafire.com/file/abc/f',
              fetch: (_) async => ExtractorResponse.ok(page));
      expect(result.links.single.url, 'https://download.mediafire.test/f.mp4');
      expect(result.links.single.quality, 1080);
      expect((await extractMedia('not a url')).links, isEmpty);
    });
  });

  group('extractor http', () {
    test('follows https redirects and keeps cookies/headers', () async {
      final requests = <http.Request>[];
      final mock = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/start') {
          return http.Response('', 302, headers: {
            'location': '/next',
            'set-cookie': 'sid=abc; Path=/',
          });
        }
        if (request.url.path == '/next') {
          return http.Response('hello', 200, headers: {
            'x-test': 'yes',
            'set-cookie': 'theme=dark; Path=/',
          });
        }
        return http.Response('third', 200);
      });
      final client = ExtractorHttpClient(clientFactory: () => mock);
      final res = await client.send(ExtractorRequest(
        url: 'https://site.test/start',
        headers: {'Referer': 'https://ref.test/'},
      ));
      expect(res.url, 'https://site.test/next');
      expect(res.statusCode, 200);
      expect(res.isOk, isTrue);
      expect(res.body, 'hello');
      expect(res.header('X-Test'), 'yes');
      expect(res.cookies, {'theme': 'dark'});
      expect(_reqHeader(requests.first, 'referer'), 'https://ref.test/');
      expect(_reqHeader(requests[1], 'cookie'), contains('sid=abc'));
      final third =
          await client.send(ExtractorRequest(url: 'https://site.test/third'));
      expect(third.body, 'third');
      expect(_reqHeader(requests[2], 'cookie'),
          allOf(contains('sid=abc'), contains('theme=dark')));
      final stopped = await client.send(ExtractorRequest(
          url: 'https://site.test/start', followRedirects: false));
      expect(stopped.statusCode, 302);
      expect(stopped.header('location'), '/next');
      client.close();
    });

    test('rejects non-https URLs and redirects', () async {
      final client = ExtractorHttpClient(
          clientFactory: () => MockClient((request) async => http.Response(
              '', 302,
              headers: {'location': 'http://insecure.test/'})));
      for (final bad in [
        'http://site.test/a',
        'file:///x',
        'not a url',
        'https://site.test/a#frag',
      ]) {
        await expectLater(client.send(ExtractorRequest(url: bad)),
            throwsA(isA<ArgumentError>()));
      }
      await expectLater(
          client.send(ExtractorRequest(url: 'https://site.test/a')),
          throwsA(isA<ArgumentError>()));
      client.close();
    });

    test('postForm, postJson and send set method, body and headers', () async {
      final requests = <http.Request>[];
      final mock = MockClient((request) async {
        requests.add(request);
        return http.Response('{"ok":true}', 200,
            headers: {'content-type': 'application/json'});
      });
      final client = ExtractorHttpClient(clientFactory: () => mock);
      final ex = _ProbeExtractor(fetch: client.send);
      final form = await ex.postForm(
          'https://probe.test/form', {'a': 'bc', 'x': '1'},
          referer: 'https://ref.test/');
      expect(form.body, '{"ok":true}');
      expect(requests.last.method, 'POST');
      expect(requests.last.body, 'a=bc&x=1');
      expect(_reqHeader(requests.last, 'content-type'),
          'application/x-www-form-urlencoded');
      expect(_reqHeader(requests.last, 'referer'), 'https://ref.test/');
      await ex.postJson('https://probe.test/json', {'n': 1});
      expect(requests.last.body, '{"n":1}');
      expect(_reqHeader(requests.last, 'content-type'), 'application/json');
      final res = await ex.send('https://probe.test/get',
          referer: 'https://ref.test/');
      expect(res.header('content-type'), 'application/json');
      expect(_reqHeader(requests.last, 'referer'), 'https://ref.test/');
      expect(await ex.fetchText('https://probe.test/get'), '{"ok":true}');
      client.close();
    });
  });
}

class _ProbeExtractor extends ExtractorApi {
  _ProbeExtractor({super.fetch});

  @override
  String get name => 'Probe';

  @override
  String get mainUrl => 'https://probe.test';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async =>
      const [];
}

String _reqHeader(http.BaseRequest request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
  }
  return '';
}
