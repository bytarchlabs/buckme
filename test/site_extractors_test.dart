// The site extractors ported from CloudStream, exercised against saved
// pages (the fetch hook is replaced with fixtures).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/extractors/extractor_api.dart';
import 'package:buckme_savings/extractors/extractors.dart';
import 'package:buckme_savings/extractors/js.dart';
import 'package:buckme_savings/extractors/site_extractors.dart';

void main() {
  group('evalJsString', () {
    test('joins literals and applies string methods', () {
      expect(evalJsString("'a' + 'b'"), 'ab');
      expect(evalJsString("'https:' + '//x'"), 'https://x');
      expect(evalJsString("'abcdef'.substring(1, 4)"), 'bcd');
      expect(evalJsString("'abcdef'.substring(4, 1)"), 'bcd');
      expect(evalJsString("'abcdef'.substr(-2)"), 'ef');
      expect(evalJsString("'abcdef'.slice(1, -1)"), 'bcde');
      expect(evalJsString("('ab' + 'cd').replace('b', 'B')"), 'aBcd');
      expect(evalJsString("' a '.trim()"), 'a');
      expect(evalJsString('unknownVar'), isNull);
      expect(evalJsString("'a'.unknownMethod()"), isNull);
      expect(evalJsString("'unterminated"), isNull);
    });
  });

  group('batch 1 extractors', () {
    test('HubuCloud reads the source element', () async {
      final ex = HubuCloudExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<video><source src="//cdn.hubu.test/v.mp4"></video>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://hubu.cloud/embed/abc');
      expect(links.single.url, 'https://cdn.hubu.test/v.mp4');
    });

    test('HubCloud reads the card mirrors', () async {
      final pages = <String, String>{
        'https://hubcloud.xyz/drive/abc':
            '<a id="download" href="/file/abc">Go</a>',
        'https://hubcloud.xyz/file/abc': '''
<i id="size">700MB</i>
<div class="card-header">Film.2024.1080p.WEB-DL.x264</div>
<div class="card-body"><h2>
  <a class="btn" href="https://fsl.test/f/1">FSL Server</a>
  <a class="btn" href="https://cdn.test/direct.mp4">Download File</a>
  <a class="btn" href="https://buzz.test/file/9">BuzzServer</a>
  <a class="btn" href="https://pixeldrain.test/u/xyz">Pixel</a>
  <a class="btn" href="https://s3.test/a.mkv">S3 Server</a>
  <a class="btn" href="https://hub.test/fsl2">FSLv2</a>
  <a class="btn" href="https://mega.test/x">Mega Server</a>
</h2></div>
''',
      };
      final ex = HubCloudExtractor(
        fetch: (request) async {
          if (request.url == 'https://buzz.test/file/9/download') {
            expect(request.followRedirects, isFalse);
            return ExtractorResponse(
              url: request.url,
              statusCode: 302,
              body: '',
              headers: {'hx-redirect': 'https://cdn.test/buzz.mp4'},
            );
          }
          return ExtractorResponse.ok(
            pages[request.url] ?? '',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl(
        'https://hubcloud.xyz/drive/abc',
        referer: 'https://ref.test/',
      );
      expect(links.map((l) => l.url).toList(), [
        'https://fsl.test/f/1',
        'https://cdn.test/direct.mp4',
        'https://cdn.test/buzz.mp4',
        'https://pixeldrain.test/api/file/xyz?download',
        'https://s3.test/a.mkv',
        'https://hub.test/fsl2',
        'https://mega.test/x',
      ]);
      expect(links.every((l) => l.quality == 1080), isTrue);
      expect(links[0].source, 'https://ref.test/ [FSL Server]');
      expect(links[1].name, contains('https://ref.test/'));
      expect(links[1].name, contains('[700MB]'));
      expect(links[3].source, 'Pixeldrain');
    });

    test('StreamTape evaluates the bot link expression', () async {
      const page =
          "<script>document.getElementById('botlink').innerHTML = "
          "'//tape.test/get_video?id=abc' + '&expires=1';</script>";
      final ex = StreamTapeExtractor(
        fetch: (request) async => ExtractorResponse.ok(page, url: request.url),
      );
      final links = await ex.getUrl('https://streamtape.com/e/abc');
      expect(
        links.single.url,
        'https://tape.test/get_video?id=abc&expires=1&stream=1',
      );
      expect(links.single.referer, 'https://streamtape.com/e/abc');
      final none = StreamTapeExtractor(
        fetch: (_) async => ExtractorResponse.ok('<script>var a = 1;</script>'),
      );
      expect(await none.getUrl('https://streamtape.com/e/x'), isEmpty);
    });

    test('StreamTape routes its mirror domains', () {
      expect(
        extractorFor('https://shavetape.cash/e/x'),
        isA<StreamTapeExtractor>(),
      );
    });

    test('MixDrop unpacks the wurl', () async {
      final ex = MixDropExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          'var src = 1;\nwurl = "//cdn.mix.test/v.mp4";\n',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://mixdrop.co/f/abc');
      expect(links.single.url, 'https://cdn.mix.test/v.mp4');
      final empty = MixDropExtractor(
        fetch: (_) async => ExtractorResponse.ok('nothing here'),
      );
      expect(await empty.getUrl('https://mixdrop.co/e/x'), isEmpty);
    });

    test('Filemoon follows the iframe and reads the player script', () async {
      final pages = <String, String>{
        'https://filemoon.to/e/abc':
            '<iframe src="https://filemoon.to/embed/abc">',
        'https://filemoon.to/embed/abc': '''
<script>
jwplayer("v").setup({ sources: [{ file: "https://cdn.test/master.m3u8", label: "720p" }] });
</script>
''',
      };
      final ex = FilemoonExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok(pages[request.url] ?? '', url: request.url),
      );
      final links = await ex.getUrl('https://filemoon.to/e/abc');
      expect(links.single.url, 'https://cdn.test/master.m3u8');
      expect(links.single.quality, 720);
    });

    test('DoodStream builds the signed file URL', () async {
      final requested = <String>[];
      final ex = DoodExtractor(
        fetch: (request) async {
          requested.add(request.url);
          if (request.url == 'https://dood.test/e/abc') {
            return ExtractorResponse.ok(
              '<title>Film 480p</title>'
              "<script>var pass = '/pass_md5/aa/bb/token123';</script>",
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            'https://cdn.dood.test/video/',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://dood.test/d/abc');
      expect(requested, [
        'https://dood.test/e/abc',
        'https://dood.test/pass_md5/aa/bb/token123',
      ]);
      expect(links.single.url, startsWith('https://cdn.dood.test/video/'));
      expect(links.single.url, endsWith('?token=token123'));
      expect(
        links.single.url.length,
        'https://cdn.dood.test/video/'.length + 10 + '?token=token123'.length,
      );
      expect(links.single.quality, 480);
      expect(links.single.referer, 'https://dood.la/');
    });

    test('Voe decrypts the JSON blob', () async {
      const json =
          '{"source":"https://cdn.test/master.m3u8",'
          '"direct_access_url":"https://cdn.test/file.mp4"}';
      final encoded = _voeEncode(json);
      final pages = <String, String>{
        'https://voe.sx/e/abc':
            '<script type="application/json">["$encoded"]</script>',
        'https://cdn.test/master.m3u8':
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:RESOLUTION=1280x720\n720/index.m3u8\n',
      };
      final ex = VoeExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok(pages[request.url] ?? '', url: request.url),
      );
      final links = await ex.getUrl('https://voe.sx/e/abc');
      expect(links.map((l) => l.url).toList(), [
        'https://cdn.test/720/index.m3u8',
        'https://cdn.test/file.mp4',
      ]);
      expect(links.first.quality, 720);
    });

    test('LuluStream posts the file code and reads vplayer', () async {
      final ex = LuluStreamExtractor(
        fetch: (request) async {
          expect(request.method, 'POST');
          expect(request.url, 'https://luluvdo.com/dl');
          expect(request.body, contains('file_code=abc'));
          expect(request.body, contains('op=embed'));
          return ExtractorResponse.ok(
            '<script>jwplayer("vplayer").setup({ sources: '
            '[{ file: "https://cdn.test/master.m3u8", label: "1080p" }] });'
            '</script>',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl(
        'https://luluvdo.com/e/abc',
        referer: 'https://ref.test/',
      );
      expect(links.single.url, 'https://cdn.test/master.m3u8');
      expect(links.single.quality, 1080);
    });

    test('StreamWish reads the setup script from a mirror link', () async {
      final ex = StreamWishExtractor(
        fetch: (request) async {
          expect(request.url, 'https://streamwish.to/abc');
          return ExtractorResponse.ok(
            '<script>jwplayer("vplayer").setup({ sources: '
            '[{ file: "https://cdn.test/master.m3u8", label: "720p" }] });'
            '</script>',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl(
        'https://hgcloud.to/e/abc',
        referer: 'https://ref.test/',
      );
      expect(links.single.url, 'https://cdn.test/master.m3u8');
      expect(links.single.headers['Referer'], 'https://streamwish.to/');
    });

    test('VidHidePro rewrites the embed path and reads sources', () async {
      final ex = VidHideProExtractor(
        fetch: (request) async {
          expect(request.url, 'https://vidhidepro.com/v/abc');
          return ExtractorResponse.ok(
            '<script>var player = jwplayer("v"); player.setup({ sources: '
            '[{ file: "https://cdn.test/master.m3u8", label: "480p" }] });'
            '</script>',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://vidhidepro.com/d/abc');
      expect(links.single.url, 'https://cdn.test/master.m3u8');
      expect(links.single.quality, 480);
    });

    test('the registry routes every ported host', () {
      expect(
        extractorFor('https://hubcloud.ist/drive/x'),
        isA<HubCloudExtractor>(),
      );
      expect(
        extractorFor('https://hubdrive.space/drive/x'),
        isA<HubCloudExtractor>(),
      );
      expect(
        extractorFor('https://hubu.cloud/embed/x'),
        isA<HubuCloudExtractor>(),
      );
      expect(extractorFor('https://mixdrop.ps/e/x'), isA<MixDropExtractor>());
      expect(extractorFor('https://filemoon.sx/e/x'), isA<FilemoonExtractor>());
      expect(extractorFor('https://dood.watch/e/x'), isA<DoodExtractor>());
      expect(extractorFor('https://voe.sx/e/x'), isA<VoeExtractor>());
      expect(extractorFor('https://yip.su/e/x'), isA<VoeExtractor>());
      expect(
        extractorFor('https://luluvdo.com/e/x'),
        isA<LuluStreamExtractor>(),
      );
      expect(
        extractorFor('https://streamwish.to/e/x'),
        isA<StreamWishExtractor>(),
      );
      expect(
        extractorFor('https://filelions.to/e/x'),
        isA<VidHideProExtractor>(),
      );
    });
  });
}

/// The inverse of Voe's decoder, to build a fixture payload.
String _voeEncode(String json) {
  final first = base64Encode(utf8.encode(json));
  final reversed = first.split('').reversed.join();
  final shifted = String.fromCharCodes(
    reversed.codeUnits.map((code) => code + 3),
  );
  final second = base64Encode(utf8.encode(shifted));
  final decorated = second.replaceRange(4, 4, '_').replaceRange(9, 9, '_');
  final out = StringBuffer();
  for (final ch in decorated.split('')) {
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
