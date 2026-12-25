// The native extractors and HTML/HLS helpers, exercised against saved pages
// (the fetch/JSON hooks are replaced with fixtures).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/extractors/extractors.dart';
import 'package:buckme_savings/extractors/html.dart';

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
      expect(qualityFromName('no label'), isNull);
      expect(qualityFromName(null), isNull);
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

  group('extractors', () {
    test('Internet Archive finds its playable downloads', () async {
      const page = '''
<a href="https://archive.org/download/item/film_720p.mp4">720p</a>
<a href="/download/item/An%20Intro.mp4?cnt=0">Intro</a>
<a href="/download/item/notes.txt">Notes</a>
<meta property="og:video" content="https://archive.org/download/item/meta.mp4">
''';
      final ex = InternetArchiveExtractor(fetch: (_) async => page);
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
      final ex = InternetArchiveExtractor(fetch: (_) async => page);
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
          fetch: (_) async => page, decode: (source) => jsonDecode(source));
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
      final ex = MediafireExtractor(fetch: (_) async => page);
      final links =
          await ex.getUrl('https://www.mediafire.com/file/abc/film.mp4/file');
      expect(links.single.quality, 1080);
      expect(links.single.name, '1080p');
      expect(links.single.url,
          'https://download123.mediafire.com/file/film.mp4/file');
      final empty = MediafireExtractor(fetch: (_) async => '<html></html>');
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
      final ex = SendvidExtractor(fetch: (url) async {
        requested.add(url);
        return pages[url] ?? '';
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
          fetch: (_) async => page, decode: (source) => jsonDecode(source));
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
          fetch: (_) async => page, decode: (source) => jsonDecode(source));
      final links = await ex.getUrl('https://site.test/embed/2');
      expect(links.single.url, 'https://cdn.test/stream/master.m3u8?t=1');
      expect(links.single.isM3u8, isTrue);
    });

    test('Generic m3u8 splits a playlist URL', () async {
      final requested = <String>[];
      final ex = GenericM3u8Extractor(fetch: (url) async {
        requested.add(url);
        return '#EXTM3U\n'
            '#EXT-X-STREAM-INF:RESOLUTION=1920x1080\n'
            'high/index.m3u8\n';
      });
      final links = await ex.getUrl('https://cdn.test/master.m3u8');
      expect(requested, ['https://cdn.test/master.m3u8']);
      expect(links.single.quality, 1080);
      expect(links.single.url, 'https://cdn.test/high/index.m3u8');
    });

    test('Generic m3u8 finds a playlist in a page', () async {
      final ex = GenericM3u8Extractor(fetch: (url) async {
        if (url == 'https://site.test/watch') {
          return '<script>var hls = '
              '"https://cdn.test/path/master.m3u8?token=1";</script>';
        }
        return '#EXTM3U\n#EXTINF:4,\nseg.ts\n';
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
      final ex = YourUploadExtractor(fetch: (_) async => page);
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
      final ex = KrakenfilesExtractor(fetch: (url) async {
        expect(url, 'https://krakenfiles.com/embed-video/abc123');
        return '<video><source src="//cdn.krakenfiles.test/v/abc.mp4" '
            'type="video/mp4"></video>';
      });
      final links =
          await ex.getUrl('https://krakenfiles.com/view/abc123/file.html');
      expect(links.single.url, 'https://cdn.krakenfiles.test/v/abc.mp4');
      final relative = KrakenfilesExtractor(
          fetch: (_) async => '<source src="/storage/abc.mp4" type="video/mp4">');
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
    });

    test('extractLinks runs the page extractor best quality first', () async {
      const page = '<div class="dl-btn-label">Film 1080p</div>'
          '<a id="downloadButton" href="https://download.mediafire.test/f.mp4">'
          'Download</a>';
      final links = await extractLinks('https://www.mediafire.com/file/abc/f',
          fetch: (_) async => page);
      expect(links.single.url, 'https://download.mediafire.test/f.mp4');
      expect(links.single.quality, 1080);
      expect(await extractLinks('not a url'), isEmpty);
    });
  });
}
