// The site extractors ported from CloudStream, exercised against saved
// pages (the fetch hook is replaced with fixtures).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/extractors/crypto.dart';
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
  group('batch 2 extractors', () {
    test('Gdriveplayer decrypts the AES blob', () async {
      const decrypted =
          'var cfg = {sources:['
          '{"file":"https://cdn.test/720.mp4","label":"720p","res=720"},'
          '{"file":"https://cdn.test/360.mp4","label":"360p","res=360"}],'
          'tracks:[{"file":"https://cdn.test/en.vtt","kind":"captions",'
          '"label":"English"}],};';
      final padded = decrypted.padRight((decrypted.length / 16).ceil() * 16);
      final salt = List<int>.generate(16, (i) => i + 1);
      final derived = deriveKeyAndIv(
        utf8.encode('SECRET'),
        salt,
        keyLength: 32,
        ivLength: 16,
      );
      final ct = bytesToBase64(
        await aesCbcEncrypt(
          utf8.encode(padded),
          derived.sublist(0, 32),
          derived.sublist(32),
          padding: false,
        ),
      );
      final data = jsonEncode({
        'ct': ct,
        'iv': List.filled(16, '00').join(),
        's': bytesToHex(salt),
      });
      final passText = 'var pass = "SECRET"';
      final digits = passText.codeUnits.join('_');
      final page =
          '<script>eval(function(p,a,c,k,e,d){return p})\n'
          "var data='$data'; var x = null,'$digits';</script>";
      final ex = GdriveplayerExtractor(
        fetch: (request) async => ExtractorResponse.ok(page, url: request.url),
        decode: (source) => jsonDecode(source),
      );
      final result = await ex.extract('https://gdriveplayer.to/embed/x');
      expect(result.links.map((l) => l.quality).toList(), [720, 360]);
      expect(result.links.first.url, 'https://cdn.test/720.mp4&res=720');
      expect(result.links.first.referer, 'https://gdriveplayer.to');
      expect(result.links.first.headers, {'Range': 'bytes=0-'});
      expect(result.subtitles.single.url, 'https://cdn.test/en.vtt');
      expect(result.subtitles.single.label, 'English');
    });

    test('GUpload reads the player config', () async {
      final ex = GUploadExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>const config = '
          '{"videoUrl":"https://cdn.test/1080p.mp4","posterUrl":null};'
          '</script>',
          url: request.url,
        ),
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://gupload.xyz/e/abc');
      expect(links.single.url, 'https://cdn.test/1080p.mp4');
      expect(links.single.quality, 1080);
    });

    test('Gofile lists the folder files', () async {
      final requested = <ExtractorRequest>[];
      final ex = GofileExtractor(
        fetch: (request) async {
          requested.add(request);
          if (request.url == 'https://api.gofile.io/accounts') {
            return ExtractorResponse.ok(
              '{"data":{"token":"tok"}}',
              url: request.url,
            );
          }
          if (request.url == 'https://gofile.io/dist/js/config.js') {
            return ExtractorResponse.ok(
              "appdata.wt = 'wt123';",
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            '{"data":{"children":{"a":{"type":"file",'
            '"name":"Film 720p.mp4","link":"https://cdn.test/f1.mp4",'
            '"size":1572864},"b":{"type":"folder","name":"x",'
            '"link":"https://cdn.test/f2"}}}}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://gofile.io/d/AbC123');
      expect(requested.first.method, 'POST');
      expect(requested.last.url, contains('/contents/AbC123?'));
      expect(requested.last.headers['Authorization'], 'Bearer tok');
      expect(requested.last.headers['X-Website-Token'], 'wt123');
      expect(links.single.url, 'https://cdn.test/f1.mp4');
      expect(links.single.name, '[Gofile] Film 720p.mp4 [1.50 MB]');
      expect(links.single.quality, 720);
      expect(links.single.headers, {'Cookie': 'accountToken=tok'});
    });

    test('Filesim follows the iframe', () async {
      final pages = <String, String>{
        'https://files.im/e/abc': '<iframe src="/embed/abc"></iframe>',
        'https://files.im/embed/abc':
            '<script>jwplayer("v").setup({ '
            'sources: [{ file: "https://cdn.test/m.m3u8", label: "720p" }] '
            '});</script>',
      };
      final ex = FilesimExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok(pages[request.url] ?? '', url: request.url),
      );
      final links = await ex.getUrl('https://files.im/download/abc');
      expect(links.single.url, 'https://cdn.test/m.m3u8');
      expect(links.single.quality, 720);
    });

    test('Flyfile builds the HLS master', () async {
      final ex = FlyfileExtractor(
        fetch: (request) async {
          expect(
            request.url,
            'https://api.flyfile.app/api/streaming/assign/abc',
          );
          return ExtractorResponse.ok(
            '{"url":"https://cdn.fly.test","token":"t1"}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://flyfile.app/e/abc');
      expect(links.single.url, 'https://cdn.fly.test/hls/t1/master.m3u8');
      expect(links.single.isM3u8, isTrue);
    });

    test('Hxfile reads the setup script', () async {
      final ex = HxfileExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>jwplayer("v").setup({ sources: '
          '[{ file: "https://cdn.test/h.mp4", label: "480p" }] });'
          '</script>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://hxfile.co/abc');
      expect(links.single.quality, 480);
    });

    test('Streamhub unpacks the eval block', () async {
      const payload = 'sources:[{src:"https://cdn.test/s.mp4"}';
      final page =
          "<script>eval(function(p,a,c,k,e,d){return p}"
          "('0',10,1,'$payload'.split('|'),0,{}))</script>";
      final ex = StreamhubExtractor(
        fetch: (request) async => ExtractorResponse.ok(page, url: request.url),
      );
      final links = await ex.getUrl('https://streamhub.to/e/abc');
      expect(links.single.url, 'https://cdn.test/s.mp4');
    });

    test('Streamlare posts the id and reads the result map', () async {
      final ex = StreamlareExtractor(
        fetch: (request) async {
          expect(request.method, 'POST');
          expect(request.url, 'https://slmaxed.com/api/video/stream/get');
          expect(request.body, '{"id":"abc"}');
          return ExtractorResponse.ok(
            '{"result":{"a":{"label":"720p","file":"https://cdn.test/a.m3u8",'
            '"type":"hls"},"b":{"label":"360p",'
            '"file":"https://cdn.test/b.mp4","type":"mp4"}}}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://slmaxed.com/e/abc');
      expect(links.map((l) => l.quality).toList(), [720, 360]);
      expect(links.first.isM3u8, isTrue);
      expect(links.last.isM3u8, isFalse);
      expect(links.first.referer, 'https://slmaxed.com/e/abc');
    });

    test('Uqload reads the sources line', () async {
      final ex = UqloadExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>var player = new Playerjs({ sources: '
          '[{file: "https://cdn.test/u.mp4"}] });</script>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://uqload.com/embed-x.html');
      expect(links.single.url, 'https://cdn.test/u.mp4');
      expect(links.single.referer, 'https://www.uqload.com/');
    });

    test('the registry routes batch 2 hosts', () {
      expect(
        extractorFor('https://gdriveplayer.io/x'),
        isA<GdriveplayerExtractor>(),
      );
      expect(extractorFor('https://gupload.xyz/x'), isA<GUploadExtractor>());
      expect(extractorFor('https://gofile.io/d/x'), isA<GofileExtractor>());
      expect(
        extractorFor('https://streamhide.to/e/x'),
        isA<FilesimExtractor>(),
      );
      expect(extractorFor('https://flyfile.app/e/x'), isA<FlyfileExtractor>());
      expect(extractorFor('https://hxfile.co/x'), isA<HxfileExtractor>());
      expect(
        extractorFor('https://streamhub.to/e/x'),
        isA<StreamhubExtractor>(),
      );
      expect(
        extractorFor('https://streamlare.com/e/x'),
        isA<StreamlareExtractor>(),
      );
      expect(extractorFor('https://uqload.cx/x'), isA<UqloadExtractor>());
    });
  });
  group('batch 3 extractors', () {
    test('Acefile reads the service-signed server URL', () async {
      final pages = <String, String>{
        'https://acefile.co/player/abc123':
            'var script = 1;\nvar s = \'https://cdn.test/check&id=1srv\';\n'
            "service = 'srv';",
        'https://cdn.test/check&id=1srv':
            '{"data":"https://cdn.test/video.mp4"}',
      };
      final ex = AcefileExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok(pages[request.url] ?? '', url: request.url),
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://acefile.co/f/abc123');
      expect(links.single.url, 'https://cdn.test/video.mp4');
    });

    test('Dailymotion reads the metadata qualities and subtitles', () async {
      final ex = DailymotionExtractor(
        fetch: (request) async {
          expect(
            request.url,
            'https://www.dailymotion.com/player/metadata/video/x123abc',
          );
          expect(
            request.headers['Referer'],
            'https://www.dailymotion.com/video/x123abc',
          );
          return ExtractorResponse.ok(
            '{"qualities":{"auto":[{"type":"video/mp4",'
            '"url":"https://cdn.test/v.m3u8"}]},"subtitles":{"enable":true,'
            '"data":{"en":{"label":"English","urls":["https://cdn.test/en.vtt"]}}}}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final result = await ex.extract(
        'https://www.dailymotion.com/video/x123abc',
      );
      expect(result.links.single.url, 'https://cdn.test/v.m3u8');
      expect(result.links.single.isM3u8, isTrue);
      expect(result.subtitles.single.url, 'https://cdn.test/en.vtt');
      expect(result.subtitles.single.label, 'English');
    });

    test('Embedgram reads the last video source', () async {
      final ex = EmbedgramExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<video><source src="https://cdn.test/low.mp4" title="480p">'
          '<source src="//cdn.test/high.mp4" title="1080p"></video>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://embedgram.com/e/abc');
      expect(links.single.url, 'https://cdn.test/high.mp4');
      expect(links.single.quality, 1080);
      expect(links.single.referer, 'https://embedgram.com/');
      expect(links.single.headers, {'Range': 'bytes=0-'});
    });

    test('Evoload unlocks the SecurePlayer', () async {
      final requested = <ExtractorRequest>[];
      final ex = EvoloadExtractor(
        fetch: (request) async {
          requested.add(request);
          if (request.url.startsWith('https://csrv.evosrv.com/')) {
            return ExtractorResponse.ok('CAPTCHA', url: request.url);
          }
          if (request.url.startsWith('https://cd2.evosrv.com/')) {
            return ExtractorResponse.ok(
              "var captcha_pass = 'PASS';",
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            '{"src":"https://cdn.test/ev.mp4"}',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://evoload.io/e/VID');
      final post = requested.last;
      expect(post.url, 'https://evoload.io/SecurePlayer');
      expect(post.method, 'POST');
      expect(post.body, 'code=VID&csrv_token=CAPTCHA&pass=PASS');
      expect(links.single.url, 'https://cdn.test/ev.mp4');
      expect(links.single.referer, 'https://evoload.io/e/VID');
    });

    test('Fastream unpacks the setup script', () async {
      const setup =
          'jwplayer("v").setup({sources:[{file:"https://cdn.test/f.mp4",'
          'label:"720p"}]})';
      final page =
          "<script>eval(function(p,a,c,k,e,d){return p})"
          "('0',10,1,'$setup'.split('|'),0,{}))</script>";
      final ex = FastreamExtractor(
        fetch: (request) async => ExtractorResponse.ok(page, url: request.url),
      );
      final links = await ex.getUrl('https://fastream.to/e/abc');
      expect(links.single.url, 'https://cdn.test/f.mp4');
      expect(links.single.quality, 720);
    });

    test('Filegram reads the embed script', () async {
      const setup =
          'jwplayer("v").setup({sources:[{file:"https://cdn.test/fg.mp4",'
          'label:"480p"}]})';
      final page =
          "<script>eval(function(p,a,c,k,e,d){return p})"
          "('0',10,1,'$setup'.split('|'),0,{}))</script>";
      final requested = <String>[];
      final ex = FilegramExtractor(
        fetch: (request) async {
          requested.add(request.url);
          return ExtractorResponse.ok(page, url: request.url);
        },
      );
      final links = await ex.getUrl('https://filegram.to/abc');
      expect(requested.single, 'https://filegram.to/embed-abc');
      expect(links.single.url, 'https://cdn.test/fg.mp4');
    });

    test('Firestream exchanges the token blob', () async {
      final ex = FirestreamExtractor(
        fetch: (request) async {
          if (request.url == 'https://firestream.to/e/abc') {
            return ExtractorResponse.ok(
              '<script id="token-blob">TOK</script>',
              url: request.url,
            );
          }
          expect(request.url, 'https://firestream.to/api/videos/abc/resolve');
          expect(request.method, 'POST');
          expect(request.body, '{"blob":"TOK"}');
          return ExtractorResponse.ok(
            '{"signedVideoUrl":"https://cdn.test/signed.mp4"}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://firestream.to/e/abc');
      expect(links.single.url, 'https://cdn.test/signed.mp4');
    });

    test('GamoVideo reads the first setup script', () async {
      final ex = GamoVideoExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>var x = 1;</script>'
          '<script>jwplayer("v").setup({sources:[{file:"https://cdn.test/g.mp4",'
          'label:"360p"}]})</script>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://gamovideo.com/e/abc');
      expect(links.single.url, 'https://cdn.test/g.mp4');
      expect(links.single.quality, 360);
    });

    test('Hexload posts the data dictionary', () async {
      final ex = HexloadExtractor(
        fetch: (request) async {
          if (request.method == 'GET') {
            return ExtractorResponse.ok(
              'var cfg = { data: { op: "download", file_code: "abc" }, success: true }',
              url: request.url,
            );
          }
          expect(request.url, 'https://hexload.com/download');
          expect(request.body, 'op=download&file_code=abc');
          return ExtractorResponse.ok(
            '{"result":{"url":"https://cdn.test/h.mp4"},"status":200}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://hexload.com/abc');
      expect(links.single.url, 'https://cdn.test/h.mp4');
    });

    test('Jeniusplay resolves the hashed HLS source', () async {
      final pages = <String, String>{
        'https://jeniusplay.com/abc?data=HASH': '<script>var x = 1;</script>',
        'https://cdn.test/master.m3u8':
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:RESOLUTION=1280x720\n720/index.m3u8\n',
      };
      final ex = JeniusplayExtractor(
        fetch: (request) async {
          if (request.method == 'POST') {
            expect(
              request.url,
              'https://jeniusplay.com/player/index.php?data=HASH&do=getVideo',
            );
            expect(request.body, 'hash=HASH&r=https%3A%2F%2Fref.test%2F');
            expect(request.headers['X-Requested-With'], 'XMLHttpRequest');
            return ExtractorResponse.ok(
              '{"hls":true,"videoSource":"https://cdn.test/master.m3u8"}',
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            pages[request.url] ?? '',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl(
        'https://jeniusplay.com/abc?data=HASH',
        referer: 'https://ref.test/',
      );
      expect(links.single.url, 'https://cdn.test/720/index.m3u8');
      expect(links.single.quality, 720);
    });

    test('the registry routes batch 3 hosts', () {
      expect(extractorFor('https://acefile.co/f/x'), isA<AcefileExtractor>());
      expect(
        extractorFor('https://www.dailymotion.com/video/x1'),
        isA<DailymotionExtractor>(),
      );
      expect(
        extractorFor('https://embedgram.com/e/x'),
        isA<EmbedgramExtractor>(),
      );
      expect(extractorFor('https://evoload.io/e/x'), isA<EvoloadExtractor>());
      expect(extractorFor('https://fastream.to/e/x'), isA<FastreamExtractor>());
      expect(extractorFor('https://filegram.to/x'), isA<FilegramExtractor>());
      expect(
        extractorFor('https://firestream.site/e/x'),
        isA<FirestreamExtractor>(),
      );
      expect(
        extractorFor('https://gamovideo.com/e/x'),
        isA<GamoVideoExtractor>(),
      );
      expect(extractorFor('https://hexload.com/x'), isA<HexloadExtractor>());
      expect(
        extractorFor('https://jeniusplay.com/x'),
        isA<JeniusplayExtractor>(),
      );
    });
  });
  group('batch 4 extractors', () {
    test('Linkbox resolves the share token to its resolutions', () async {
      final pages = <String, String>{
        'https://www.linkbox.to/api/file/share_out_list/?sortField=utime&sortAsc=0&pageNo=1&pageSize=50&shareToken=TOK':
            '{"data":{"itemId":"42"}}',
        'https://www.linkbox.to/api/file/detail?itemId=42':
            '{"data":{"itemInfo":{"resolutionList":['
            '{"url":"https://cdn.test/720.mp4","resolution":"720p"},'
            '{"url":"https://cdn.test/1080.mp4","resolution":"1080p"}]}}}',
      };
      final ex = LinkboxExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok(pages[request.url] ?? '', url: request.url),
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://www.linkbox.to/f/TOK');
      expect(links.map((l) => l.quality).toList(), [720, 1080]);
      expect(links.first.referer, 'https://www.linkbox.to/f/TOK');
    });

    test('MailRu reads the renditions with the video key cookie', () async {
      final ex = MailRuExtractor(
        fetch: (request) async {
          expect(request.url, 'https://my.mail.ru/+/video/meta/abc');
          return ExtractorResponse(
            url: request.url,
            statusCode: 200,
            body:
                '{"provider":"mailru","videos":['
                '{"url":"//cdn.test/360.mp4","key":"360p"},'
                '{"url":"https://cdn.test/720.mp4","key":"720p"}]}',
            cookies: {'video_key': 'KEY'},
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://my.mail.ru/video/embed/abc');
      expect(links.map((l) => l.url).toList(), [
        'https://cdn.test/360.mp4',
        'https://cdn.test/720.mp4',
      ]);
      expect(links.map((l) => l.quality).toList(), [360, 720]);
      expect(links.first.headers, {'Cookie': 'video_key=KEY'});
      expect(links.first.isM3u8, isTrue);
    });

    test('Maxstream unpacks and splits the HLS source', () async {
      const payload = 'src:"https://cdn.test/max/master.m3u8",type:"hls"';
      final pages = <String, String>{
        'https://maxstream.video/e/abc':
            "<script>cript\">eval(function(p,a,c,k,e,d){return p}"
            "('0',10,1,'$payload'.split('|'),0,{}))</script>",
        'https://cdn.test/max/master.m3u8':
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:RESOLUTION=1280x720\n720/index.m3u8\n',
      };
      final ex = MaxstreamExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok(pages[request.url] ?? '', url: request.url),
      );
      final links = await ex.getUrl('https://maxstream.video/e/abc');
      expect(links.single.quality, 720);
      expect(links.single.url, 'https://cdn.test/max/720/index.m3u8');
    });

    test(
      'Moviehab follows the source redirect and reads the subtitle',
      () async {
        final pages = <String, String>{
          'https://play.moviehab.com/e/abc':
              '<video id="player"><source src="stream/abc.m3u8">'
              '<track label="English"></video>'
              '<script>var t = f("src", "https://cdn.test/en.vtt");</script>',
          'https://play.moviehab.com/stream/abc.m3u8':
              '#EXTM3U\n'
              '#EXT-X-STREAM-INF:RESOLUTION=640x360\n360/index.m3u8\n',
        };
        final ex = MoviehabExtractor(
          fetch: (request) async =>
              ExtractorResponse.ok(pages[request.url] ?? '', url: request.url),
        );
        final result = await ex.extract('https://play.moviehab.com/e/abc');
        expect(result.links.single.quality, 360);
        expect(
          result.subtitles.single.url,
          'https://play.moviehab.com/https://cdn.test/en.vtt',
        );
        expect(result.subtitles.single.label, 'English');
      },
    );

    test('Mp4Upload reads the player source and height', () async {
      final ex = Mp4UploadExtractor(
        fetch: (request) async {
          expect(request.url, 'https://www.mp4upload.com/embed-abc123.html');
          return ExtractorResponse.ok(
            '<script>jwplayer("v").setup({ height=720 '
            'player.src("https://cdn.test/mp4.mp4"); })</script>',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://www.mp4upload.com/abc123');
      expect(links.single.url, 'https://cdn.test/mp4.mp4');
      expect(links.single.quality, 720);
    });

    test('Mvidoo decodes the reversed hex array', () async {
      const first = 'var player = { source src="htt';
      const second = 'ps://cdn.test/mv.mp4" };';
      String hex(String value) => value.codeUnits
          .map((c) => c.toRadixString(16).padLeft(2, '0'))
          .join();
      final page = '{var x = ["\\x${hex(second)}", "\\x${hex(first)}"]}';
      final ex = MvidooExtractor(
        fetch: (request) async => ExtractorResponse.ok(page, url: request.url),
      );
      final links = await ex.getUrl('https://mvidoo.com/e/abc');
      expect(links.single.url, 'https://cdn.test/mv.mp4');
      expect(links.single.referer, 'https://mvidoo.com/');
    });

    test('Odnoklassniki unescapes and reads the videos', () async {
      final ex = OdnoklassnikiExtractor(
        fetch: (request) async {
          expect(request.url, 'https://odnoklassniki.ru/videoembed/123');
          return ExtractorResponse.ok(
            'var x = {\\u0022videos\\u0022:[{"name":"HD",'
            '"url":"//cdn.test/ok.mp4"},{"name":"LOW",'
            '"url":"https://cdn.test/low.mp4"}]};',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://odnoklassniki.ru/video/123');
      expect(links.map((l) => l.url).toList(), [
        'https://cdn.test/ok.mp4',
        'https://cdn.test/low.mp4',
      ]);
      expect(links.map((l) => l.quality).toList(), [720, 360]);
      expect(links.first.referer, 'https://odnoklassniki.ru/');
      expect(links.first.headers['Origin'], 'https://odnoklassniki.ru');
    });

    test('PeaceMakerst posts the hash and takes the last source', () async {
      final ex = PeaceMakerstExtractor(
        fetch: (request) async {
          expect(
            request.url,
            'https://peacemakerst.com/video/HASH?do=getVideo',
          );
          expect(request.method, 'POST');
          expect(request.body, 'hash=HASH&r=https%3A%2F%2Fref.test%2F&s=');
          expect(request.headers['X-Requested-With'], 'XMLHttpRequest');
          return ExtractorResponse.ok(
            '{"videoSources":[{"file":"https://cdn.test/p1.mp4"},'
            '{"file":"https://cdn.test/p2.mp4"}]}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl(
        'https://peacemakerst.com/video/HASH',
        referer: 'https://ref.test/',
      );
      expect(links.single.url, 'https://cdn.test/p2.mp4');
      expect(links.single.referer, 'https://ref.test/');
    });

    test('Voxzer finds the HLS URL in the list page', () async {
      final ex = PlayerVoxzerExtractor(
        fetch: (request) async {
          if (request.url == 'https://player.voxzer.org/list/xyz') {
            return ExtractorResponse(
              url: request.url,
              statusCode: 200,
              body: 'var stream = "https://cdn.test/vox.m3u8";',
              headers: {'x-test': 'yes'},
            );
          }
          if (request.url == 'https://player.voxzer.org/view/xyz') {
            return ExtractorResponse.ok('', url: request.url);
          }
          return ExtractorResponse.ok(
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720\n720/index.m3u8\n',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://player.voxzer.org/view/xyz');
      expect(links.single.url, 'https://cdn.test/720/index.m3u8');
      expect(links.single.quality, 720);
    });

    test('the registry routes batch 4 hosts', () {
      expect(
        extractorFor('https://www.linkbox.to/f/x'),
        isA<LinkboxExtractor>(),
      );
      expect(
        extractorFor('https://my.mail.ru/video/embed/x'),
        isA<MailRuExtractor>(),
      );
      expect(
        extractorFor('https://maxstream.video/e/x'),
        isA<MaxstreamExtractor>(),
      );
      expect(
        extractorFor('https://play.moviehab.asia/e/x'),
        isA<MoviehabExtractor>(),
      );
      expect(
        extractorFor('https://www.mp4upload.com/x'),
        isA<Mp4UploadExtractor>(),
      );
      expect(extractorFor('https://mvidoo.com/e/x'), isA<MvidooExtractor>());
      expect(extractorFor('https://mvidoo.com/e/x'), isA<MvidooExtractor>());
      expect(
        extractorFor('https://ok.ru/video/x'),
        isA<OdnoklassnikiExtractor>(),
      );
      expect(
        extractorFor('https://hdstreamable.com/video/x'),
        isA<PeaceMakerstExtractor>(),
      );
      expect(
        extractorFor('https://player.voxzer.org/view/x'),
        isA<PlayerVoxzerExtractor>(),
      );
    });
  });
  group('batch 5 extractors', () {
    test('PlayLt posts the user and file ids', () async {
      final ex = PlayLtExtractor(
        fetch: (request) async {
          if (request.url == 'https://play.playlt.xyz/e/abc') {
            return ExtractorResponse.ok(
              '<script>var idUser = "U1";\nvar idfile = "F1";</script>',
              url: request.url,
            );
          }
          expect(request.url, 'https://api-plhq.playlt.xyz/apiv5/U1/F1');
          expect(
            request.body,
            'referrer=https%3A%2F%2Fref.test%2F&typeend=html',
          );
          expect(request.headers['Origin'], 'https://play.playlt.xyz');
          return ExtractorResponse.ok(
            '{"data":"https://cdn.test/pl.m3u8"}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl(
        'https://play.playlt.xyz/e/abc',
        referer: 'https://ref.test/',
      );
      expect(links.single.url, 'https://cdn.test/pl.m3u8');
      expect(links.single.referer, 'https://play.playlt.xyz/e/abc');
    });

    test('Playmate posts the code', () async {
      final ex = PlaymateExtractor(
        fetch: (request) async {
          expect(request.url, 'https://playmate.to/api/s');
          expect(request.body, '{"c":"CODE","d":"web"}');
          return ExtractorResponse.ok(
            '{"sx":"https://cdn.test/pm.m3u8"}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://playmate.to/e/CODE');
      expect(links.single.url, 'https://cdn.test/pm.m3u8');
      expect(links.single.isM3u8, isTrue);
    });

    test('Rabbitstream decrypts the sources', () async {
      final rawKeys = List<int>.generate(48, (i) => i + 1);
      final secret = bytesToBase64(rawKeys);
      final salt = List<int>.generate(8, (i) => i + 10);
      var current = md5Bytes([...utf8.encode(secret), ...salt]);
      final generated = <int>[...current];
      while (generated.length < 48) {
        current = md5Bytes([...current, ...utf8.encode(secret), ...salt]);
        generated.addAll(current);
      }
      const sourcesJson =
          '[{"file":"https://cdn.test/rabbit/master.m3u8","type":"hls"}]';
      final cipher = await aesCbcEncrypt(
        utf8.encode(sourcesJson),
        generated.sublist(0, 32),
        generated.sublist(32, 48),
      );
      final encrypted = bytesToBase64([
        ...List<int>.filled(8, 0),
        ...salt,
        ...cipher,
      ]);
      final ex = RabbitstreamExtractor(
        fetch: (request) async {
          if (request.url.startsWith(
            'https://rabbitstream.net/ajax/embed-4/',
          )) {
            return ExtractorResponse.ok(
              '{"sources":"$encrypted","encrypted":true,"tracks":'
              '[{"file":"https://cdn.test/en.vtt","label":"English"}]}',
              url: request.url,
            );
          }
          if (request.url.contains('key.txt')) {
            return ExtractorResponse.ok(
              '[${rawKeys.join(',')}]',
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720\n720/index.m3u8\n',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final result = await ex.extract('https://rabbitstream.net/e/abc');
      expect(result.links.single.url, 'https://cdn.test/rabbit/720/index.m3u8');
      expect(result.links.single.quality, 720);
      expect(result.subtitles.single.url, 'https://cdn.test/en.vtt');
      expect(result.subtitles.single.label, 'English');
    });

    test('RapidVid decodes the hex file', () async {
      const target = 'https://cdn.test/rapid/master.m3u8';
      final encoded = target.codeUnits
          .map((c) => '\\x${c.toRadixString(16).padLeft(2, '0')}')
          .join();
      final ex = RapidVidExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          'var cfg = { "captions","file":"https://cdn.test/en.vtt",'
          '"label":"English", "file": "$encoded", }',
          url: request.url,
        ),
      );
      final result = await ex.extract('https://rapidvid.net/e/abc');
      expect(result.links.single.url, target);
      expect(result.links.single.isM3u8, isTrue);
      expect(result.subtitles.single.url, 'https://cdn.test/en.vtt');
    });

    test('SBPlay resolves the table download buttons', () async {
      final pages = <String, String>{
        'https://sbplay.one/e/abc':
            '<table><tbody><tr><td>'
            "<a onclick=\"download_video('ID','MODE','HASH')\">720p</a>"
            '</td></tr></tbody></table>',
        'https://sbplay.one/dl?op=download_orig&id=ID&mode=MODE&hash=HASH':
            '<span><a href="https://cdn.test/sb.mp4">download</a></span>',
      };
      final ex = SBPlayExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok(pages[request.url] ?? '', url: request.url),
      );
      final links = await ex.getUrl('https://sbplay.one/e/abc');
      expect(links.single.url, 'https://cdn.test/sb.mp4');
      expect(links.single.name, 'SBPlay - 720p');
    });

    test('Secvideo lists files and subtitles', () async {
      final ex = SecvideoOnlineExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>var cfg = { file: "[720p]https://cdn.test/s.mp4" };</script>'
          '<script>var subs = { subtitle: "[English]https://cdn.test/en.vtt" };</script>',
          url: request.url,
        ),
      );
      final result = await ex.extract('https://secvideo1.online/e/abc');
      expect(result.links.single.url, 'https://cdn.test/s.mp4');
      expect(result.links.single.quality, 720);
      expect(result.subtitles.single.url, 'https://cdn.test/en.vtt');
      expect(result.subtitles.single.language, 'English');
    });

    test('Seen reads the config script', () async {
      final ex = SeenStExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script id="pl-cfg">{"id":"1","src":"https://cdn.test/seen.mp4"}'
          '</script>',
          url: request.url,
        ),
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://seen.st/e/abc');
      expect(links.single.url, 'https://cdn.test/seen.mp4');
    });

    test('SibNet prefixes the video host', () async {
      final ex = SibNetExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          'player.src([{src: "/v/123.mp4", type: "video/mp4"}]);',
          url: request.url,
        ),
      );
      final links = await ex.getUrl(
        'https://video.sibnet.ru/shell.php?videoid=1',
      );
      expect(links.single.url, 'https://video.sibnet.ru/v/123.mp4');
    });

    test('Sobreatsesuyp posts the playlist entries', () async {
      final requested = <ExtractorRequest>[];
      final ex = SobreatsesuypExtractor(
        fetch: (request) async {
          requested.add(request);
          if (request.method == 'GET') {
            return ExtractorResponse.ok(
              'var cfg = {"file":"path/abc"};',
              url: request.url,
            );
          }
          if (request.url == 'https://sobreatsesuyp.com/path/abc') {
            return ExtractorResponse.ok(
              '[0,{"title":"720p","file":"/v/1.mp4"}]',
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            '#EXTM3U\n#EXTINF:4,\nseg.ts\n',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://sobreatsesuyp.com/e/abc');
      expect(requested.map((r) => '${r.method} ${r.url}').toList(), [
        'GET https://sobreatsesuyp.com/e/abc',
        'POST https://sobreatsesuyp.com/path/abc',
        'POST https://sobreatsesuyp.com/playlist/v/1.mp4.txt',
      ]);
      expect(links.single.url, '#EXTM3U\n#EXTINF:4,\nseg.ts\n');
      expect(links.single.name, 'Sobreatsesuyp - 720p');
    });

    test('Streamcash builds the CDN playlist', () async {
      final ex = StreamcashExtractor(
        fetch: (_) async => throw StateError('no fetch expected'),
      );
      final links = await ex.getUrl('https://streamcash.to/e/abc/');
      expect(
        links.single.url,
        'https://cdn.streamcash.to/videos/abc/index.m3u8',
      );
      expect(links.single.isM3u8, isTrue);
    });

    test('the registry routes batch 5 hosts', () {
      expect(
        extractorFor('https://play.playlt.xyz/e/x'),
        isA<PlayLtExtractor>(),
      );
      expect(extractorFor('https://playmate.to/e/x'), isA<PlaymateExtractor>());
      expect(
        extractorFor('https://rabbitstream.net/e/x'),
        isA<RabbitstreamExtractor>(),
      );
      expect(extractorFor('https://megacloud.tv/x'), isA<MegacloudExtractor>());
      expect(
        extractorFor('https://rapidvid.net/e/x'),
        isA<RapidVidExtractor>(),
      );
      expect(extractorFor('https://sbplay.one/e/x'), isA<SBPlayExtractor>());
      expect(
        extractorFor('https://fsst.online/e/x'),
        isA<SecvideoOnlineExtractor>(),
      );
      expect(extractorFor('https://seen.st/e/x'), isA<SeenStExtractor>());
      expect(extractorFor('https://video.sibnet.ru/x'), isA<SibNetExtractor>());
      expect(
        extractorFor('https://sobreatsesuyp.com/e/x'),
        isA<SobreatsesuypExtractor>(),
      );
      expect(
        extractorFor('https://streamcash.to/e/x'),
        isA<StreamcashExtractor>(),
      );
    });
  });
  group('batch 6 extractors', () {
    String packedSetup(String setup) =>
        "eval(function(p,a,c,k,e,d){return p}"
        "('0',10,1,'$setup'.split('|'),0,{}))";

    test('StreamoUpload unpacks every script', () async {
      const setup =
          'jwplayer("v").setup({sources:[{file:"https://cdn.test/so.mp4",'
          'label:"720p"}]})';
      final ex = StreamoUploadExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>var a = 1;</script><script>${packedSetup(setup)}</script>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://streamoupload.xyz/e/abc');
      expect(links.single.url, 'https://cdn.test/so.mp4');
      expect(links.single.quality, 720);
    });

    test('StreamSB resolves the encoded id', () async {
      final pages = <String, String>{
        'https://cdn.test/sb/master.m3u8': '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080\n1080/index.m3u8\n',
      };
      final ex = StreamSBExtractor(
        fetch: (request) async {
          if (request.url.contains(
            '375664356a494546326c4b797c7c6e756577776778623171737',
          )) {
            expect(request.headers['watchsb'], 'sbstream');
            return ExtractorResponse.ok(
              '{"stream_data":{"file":"https://cdn.test/sb/master.m3u8",'
              '"subs":[{"file":"https://cdn.test/en.vtt","label":"English"}]}}',
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            pages[request.url] ?? '',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final result = await ex.extract('https://watchsb.com/e/abc123');
      expect(result.links.single.quality, 1080);
      expect(result.subtitles.single.url, 'https://cdn.test/en.vtt');
      expect(result.subtitles.single.label, 'English');
    });

    test('StreamSilk dehunts the script', () async {
      const target = 'var urlPlay = "https://cdn.test/silk/master.m3u8";';
      const n =
          '0123456789abcdefghijklmnopqrstuvwxyz'
          'ABCDEFGHIJKLMNOPQRSTUVWXYZ+/';
      final h = target.codeUnits.map((c) => '${c.toRadixString(16)}g').join();
      final hunted =
          'eval(function(h,u,n,t,e,r){return h}'
          '("$h",64,"$n",0,16))';
      final ex = StreamSilkExtractor(
        fetch: (request) async {
          if (request.url == 'https://streamsilk.com/e/abc') {
            return ExtractorResponse.ok(
              '<script>$hunted</script>',
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720\n720/index.m3u8\n',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://streamsilk.com/e/abc');
      expect(links.single.url, 'https://cdn.test/silk/720/index.m3u8');
    });

    test('Supervideo unpacks the setup', () async {
      const setup =
          'jwplayer("v").setup({sources:[{file:"https://cdn.test/sv.mp4",'
          'label:"480p"}]})';
      final ex = SupervideoExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>${packedSetup(setup)}</script>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://supervideo.cc/e/abc');
      expect(links.single.url, 'https://cdn.test/sv.mp4');
      expect(links.single.quality, 480);
    });

    test('Tantifilm reads the source API', () async {
      final ex = TantifilmExtractor(
        fetch: (request) async {
          expect(request.url, 'https://cercafilm.net/api/source/abc');
          expect(request.method, 'POST');
          return ExtractorResponse.ok(
            '{\\"success\\":true,\\"data\\":[{\\"file\\":'
            '\\"https://cdn.test/t.mp4\\",\\"label\\":\\"720p\\",'
            '\\"type\\":\\"mp4\\"}]}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://cercafilm.net/embed/abc');
      expect(links.single.url, 'https://cdn.test/t.mp4.mp4');
      expect(links.single.quality, 720);
      expect(links.single.referer, 'https://cercafilm.net');
    });

    test('TauVideo lists the API urls', () async {
      final ex = TauVideoExtractor(
        fetch: (request) async {
          expect(request.url, 'https://tau-video.xyz/api/video/KEY');
          return ExtractorResponse.ok(
            '{"urls":[{"url":"https://cdn.test/a.mp4","label":"1080p"},'
            '{"url":"https://cdn.test/b.mp4","label":"720p"}]}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl(
        'https://tau-video.xyz/v/KEY',
        referer: 'https://ref.test/',
      );
      expect(links.map((l) => l.quality).toList(), [1080, 720]);
      expect(links.first.referer, 'https://ref.test/');
    });

    test('TRsTX posts the playlists once each', () async {
      final ex = TRsTXExtractor(
        fetch: (request) async {
          if (request.method == 'GET') {
            return ExtractorResponse.ok(
              'var cfg = {"file":"path/abc"};',
              url: request.url,
            );
          }
          if (request.url == 'https://trstx.org/path/abc') {
            return ExtractorResponse.ok(
              '[0,{"title":"720p","file":"/v/1.mp4"},'
              '{"title":"720p copy","file":"/v/2.mp4"}]',
              url: request.url,
            );
          }
          return ExtractorResponse.ok('#EXTM3U same', url: request.url);
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://trstx.org/e/abc');
      expect(links.single.name, 'TRsTX - 720p');
      expect(links.single.url, '#EXTM3U same');
    });

    test('Up4Stream posts the wait form and unpacks', () async {
      const setup =
          'jwplayer("v").setup({sources:[{file:"https://cdn.test/u4.mp4",'
          'label:"360p"}]})';
      final requested = <ExtractorRequest>[];
      final ex = Up4StreamExtractor(
        fetch: (request) async {
          requested.add(request);
          if (request.method == 'GET') {
            return ExtractorResponse.ok(
              '<form method="POST" action="/go"><input type="hidden" name="k" '
              'value="v"></form>',
              url: request.url,
            );
          }
          expect(request.body, 'k=v');
          return ExtractorResponse.ok(
            '<script>eval(function(p,a,c,k,e,d){return p})'
            "('0',10,1,'$setup'.split('|'),0,{}))</script>",
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://up4stream.com/e/abc.html');
      expect(requested.first.headers['Cookie'], 'id=abc');
      expect(requested.last.url, 'https://up4stream.com/go');
      expect(links.single.url, 'https://cdn.test/u4.mp4');
    });

    test('Upstream builds the domain and splits the paths', () async {
      final ex = UpstreamExtractor(
        fetch: (request) async {
          if (request.url == 'https://upstream.to/e/abc') {
            return ExtractorResponse.ok(
              'var x = "|file|co|upstreamcdn|s96|remove|";\n'
              'var y = "master|xyz|hls";',
              url: request.url,
            );
          }
          expect(request.url, 'https://s96.upstreamcdn.co/hls/xyz/master.m3u8');
          return ExtractorResponse.ok(
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=640x360\n360/index.m3u8\n',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://upstream.to/e/abc');
      expect(
        links.single.url,
        'https://s96.upstreamcdn.co/hls/xyz/360/index.m3u8',
      );
      expect(links.single.quality, 360);
    });

    test('the registry routes batch 6 hosts', () {
      expect(
        extractorFor('https://streamoupload.xyz/e/x'),
        isA<StreamoUploadExtractor>(),
      );
      expect(extractorFor('https://sbplay2.com/e/x'), isA<StreamSBExtractor>());
      expect(
        extractorFor('https://streamsilk.com/e/x'),
        isA<StreamSilkExtractor>(),
      );
      expect(
        extractorFor('https://supervideo.cc/e/x'),
        isA<SupervideoExtractor>(),
      );
      expect(
        extractorFor('https://cercafilm.net/x'),
        isA<TantifilmExtractor>(),
      );
      expect(
        extractorFor('https://tau-video.xyz/v/x'),
        isA<TauVideoExtractor>(),
      );
      expect(extractorFor('https://trstx.org/e/x'), isA<TRsTXExtractor>());
      expect(extractorFor('https://up4fun.top/e/x'), isA<Up4StreamExtractor>());
      expect(extractorFor('https://upstream.to/e/x'), isA<UpstreamExtractor>());
    });
  });
  group('batch 7 extractors', () {
    String b64Url(List<int> bytes) =>
        base64UrlEncode(bytes).replaceAll('=', '');

    test('Byse decrypts the GCM playback', () async {
      final key = List<int>.generate(16, (i) => i + 1);
      final iv = List<int>.generate(12, (i) => i + 20);
      const sourcesJson =
          '{"sources":[{"url":"https://cdn.test/byse/master.m3u8"}]}';
      final payload = b64Url(
        await aesGcmEncrypt(utf8.encode(sourcesJson), key, iv),
      );
      final ex = ByseSXExtractor(
        fetch: (request) async {
          if (request.url == 'https://byse.sx/api/videos/CODE/embed/details') {
            return ExtractorResponse.ok(
              '{"embed_frame_url":"https://embed.test/frame/CODE2"}',
              url: request.url,
            );
          }
          if (request.url ==
              'https://embed.test/api/videos/CODE2/embed/playback') {
            expect(request.headers['x-embed-parent'], 'https://byse.sx/e/CODE');
            return ExtractorResponse.ok(
              '{"playback":{"algorithm":"aes-gcm",'
              '"iv":"${b64Url(iv)}","payload":"$payload",'
              '"key_parts":["${b64Url(key.sublist(0, 5))}",'
              '"${b64Url(key.sublist(5))}"]}}',
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080\n1080/index.m3u8\n',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://byse.sx/e/CODE');
      expect(links.single.url, 'https://cdn.test/byse/1080/index.m3u8');
      expect(links.single.quality, 1080);
    });

    test('Cda reads the player data', () async {
      final ex = CdaExtractor(
        fetch: (request) async {
          expect(request.url, 'https://ebd.cda.pl/647x500/abc');
          expect(request.headers['Cookie'], 'cda.player=html5');
          return ExtractorResponse.ok(
            '<div player_data=\'{"video":{"file":"https://cdn.test/cda.mp4"}}\'>'
            '</div>',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://ebd.cda.pl/647x500/abc');
      expect(links.single.url, 'https://cdn.test/cda.mp4');
      expect(links.single.referer, 'https://ebd.cda.pl/647x500/abc');
    });

    test('CineMM redirects to a VidHide mirror', () async {
      final ex = CineMMRedirectExtractor(
        fetch: (request) async {
          final uri = Uri.parse(request.url);
          expect(CineMMRedirectExtractor.mirrors, contains(uri.host));
          expect(uri.path, '/video/VID');
          return ExtractorResponse.ok(
            '<script>jwplayer("v").setup({ sources: '
            '[{ file: "https://cdn.test/cm.mp4", label: "720p" }] });</script>',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://hglink.to/video/VID');
      expect(links.single.url, 'https://cdn.test/cm.mp4');
    });

    test('CloudMailRu builds the public HLS url', () async {
      final ex = CloudMailRuExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '{"videowl_view":{"count":"1","url":"https://cdn.mail.test"}}',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://cloud.mail.ru/public/abc/xyz');
      expect(
        links.single.url,
        'https://cdn.mail.test/0p/YWJjL3h5eg==.m3u8?double_encode=1',
      );
      expect(links.single.referer, 'https://cloud.mail.ru/');
    });

    test('ContentX reads the main and dubbed sources', () async {
      final pages = <String, String>{
        'https://contentx.me/e/abc':
            "<script>window.openPlayer('VID1')</script>"
            '"file":"https://cdn.test/en.vtt","label":"English"'
            ',"DUB1","Türkçe"',
        'https://contentx.me/source2.php?v=VID1':
            'var x = {"file":"https://cdn.test/v1.m3u8"};',
        'https://contentx.me/source2.php?v=DUB1':
            'var x = {"file":"https://cdn.test/v2.m3u8"};',
      };
      final ex = ContentXExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok(pages[request.url] ?? '', url: request.url),
      );
      final result = await ex.extract(
        'https://contentx.me/e/abc',
        referer: 'https://ref.test/',
      );
      expect(result.links.map((l) => l.url).toList(), [
        'https://cdn.test/v1.m3u8',
        'https://cdn.test/v2.m3u8',
      ]);
      expect(result.links.last.source, 'ContentX Türkçe Dublaj');
      expect(result.subtitles.single.url, 'https://cdn.test/en.vtt');
    });

    test('Emturbovid reads urlPlay', () async {
      final ex = EmturbovidExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          "<script>var urlPlay = 'https://cdn.test/emt.m3u8';</script>",
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://emturbovid.com/t/1');
      expect(links.single.url, 'https://cdn.test/emt.m3u8');
      expect(links.single.isM3u8, isTrue);
    });

    test('Goodstream reads the file entry', () async {
      final ex = GoodstreamExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>var cfg = { file: '
          '"https://cdn.example.test/a/b.mp4?x=1&y=2", };</script>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://goodstream.uno/e/abc');
      expect(links.single.url, 'https://cdn.example.test/a/b.mp4?x=1&y=2');
      expect(links.single.referer, 'https://goodstream.uno');
    });

    test('HDMomPlayer reads the plain file and tracks', () async {
      final ex = HDMomPlayerExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>var cfg = { file:"https://cdn.test/hdm.mp4", '
          'tracks:[{"file":"/sub.vtt","label":"English"},'
          '{"file":"/forced.vtt","label":"Forced"}] }</script>',
          url: request.url,
        ),
        decode: (source) => jsonDecode(source),
      );
      final result = await ex.extract('https://hdmomplayer.com/e/abc');
      expect(result.links.single.url, 'https://cdn.test/hdm.mp4');
      expect(result.subtitles.single.url, 'https://hdmomplayer.com/sub.vtt');
      expect(result.subtitles.single.label, 'English');
    });

    test('HDPlayerSystem posts the hash', () async {
      final ex = HDPlayerSystemExtractor(
        fetch: (request) async {
          expect(
            request.url,
            'https://hdplayersystem.live/player/index.php?data=VID&do=getVideo',
          );
          expect(request.body, 'hash=VID&r=https%3A%2F%2Fref.test%2F');
          return ExtractorResponse.ok(
            '{"hls":"https://cdn.test/hls.m3u8",'
            '"videoSource":"https://cdn.test/src.m3u8",'
            '"securedLink":"https://cdn.test/sec.m3u8"}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl(
        'https://hdplayersystem.live/video/VID',
        referer: 'https://ref.test/',
      );
      expect(links.single.url, 'https://cdn.test/sec.m3u8');
      expect(links.single.referer, 'https://ref.test/');
    });

    test('the registry routes batch 7 hosts', () {
      expect(extractorFor('https://byse.sx/e/x'), isA<ByseSXExtractor>());
      expect(extractorFor('https://ebd.cda.pl/x'), isA<CdaExtractor>());
      expect(
        extractorFor('https://hglink.to/x'),
        isA<CineMMRedirectExtractor>(),
      );
      expect(
        extractorFor('https://habetar.com/e/x'),
        isA<VidHideProExtractor>(),
      );
      expect(
        extractorFor('https://cloud.mail.ru/public/x'),
        isA<CloudMailRuExtractor>(),
      );
      expect(
        extractorFor('https://hotlinger.com/e/x'),
        isA<ContentXExtractor>(),
      );
      expect(
        extractorFor('https://emturbovid.com/t/x'),
        isA<EmturbovidExtractor>(),
      );
      expect(
        extractorFor('https://goodstream.uno/e/x'),
        isA<GoodstreamExtractor>(),
      );
      expect(
        extractorFor('https://hdmomplayer.com/e/x'),
        isA<HDMomPlayerExtractor>(),
      );
      expect(
        extractorFor('https://hdplayersystem.live/video/x'),
        isA<HDPlayerSystemExtractor>(),
      );
    });
  });
  group('batch 8 extractors', () {
    test('StreamEmbed builds the master URL', () async {
      final ex = StreamEmbedExtractor(
        fetch: (request) async {
          if (request.url == 'https://watch.gxplayer.xyz/e/abc') {
            return ExtractorResponse.ok(
              'var video = {"id":"1","uid":"U","slug":"s","title":"t",'
              '"quality":"720p","type":"mp4","status":"ok","md5":"M"};',
              url: request.url,
            );
          }
          expect(
            request.url,
            'https://watch.gxplayer.xyz/m3u8/U/M/master.txt?s=1&id=1&cache=ok',
          );
          return ExtractorResponse.ok(
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720\n720/index.m3u8\n',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://watch.gxplayer.xyz/e/abc');
      expect(links.single.quality, 720);
    });

    test('Userscloud reads the video source', () async {
      final ex = UserscloudExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<div class="innerTB"><h2><b>1080p</b></h2></div>'
          '<video id="vjsplayer"><source src="https://cdn.test/uc.mp4">'
          '</video>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://userscloud.com/abc');
      expect(links.single.url, 'https://cdn.test/uc.mp4');
      expect(links.single.quality, 1080);
    });

    test('Uservideo resolves the host and servers', () async {
      final ex = UservideoExtractor(
        fetch: (request) async {
          if (request.url == 'https://uservideo.xyz/e/abc720p') {
            return ExtractorResponse.ok(
              '<script>var hosts = ["https://cdn.user.test"]; '
              'var servers = "s1";</script>',
              url: request.url,
            );
          }
          expect(request.url, 'https://cdn.user.test/s/s1');
          return ExtractorResponse.ok(
            '{"sources":[{"src":"https://cdn.test/u1.mp4","type":"mp4",'
            '"label":"720p"}],"other":1}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://uservideo.xyz/e/abc720p');
      expect(links.single.url, 'https://cdn.test/u1.mp4');
      expect(links.single.quality, 720);
    });

    test('Vicloud queries the sources API', () async {
      final ex = VicloudExtractor(
        fetch: (request) async {
          if (request.url == 'https://vicloud.sbs/e/abc') {
            return ExtractorResponse.ok(
              '{"apiQuery":"file=abc"}',
              url: request.url,
            );
          }
          expect(
            request.url,
            startsWith('https://vicloud.sbs/api/?file=abc=&_='),
          );
          expect(request.headers['X-Requested-With'], 'XMLHttpRequest');
          return ExtractorResponse.ok(
            '{"sources":[{"file":"https://cdn.test/vc.mp4","label":"1080p"}]}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://vicloud.sbs/e/abc');
      expect(links.single.url, 'https://cdn.test/vc.mp4');
      expect(links.single.quality, 1080);
    });

    test('Vidara posts the file code', () async {
      final ex = VidaraExtractor(
        fetch: (request) async {
          expect(request.url, 'https://vidara.to/api/stream');
          expect(request.body, '{"filecode":"CODE","device":"web"}');
          return ExtractorResponse.ok(
            '{"title":"t","streaming_url":"https://cdn.test/vd.m3u8",'
            '"subtitles":[{"file_path":"https://cdn.test/en.vtt",'
            '"language":"English"}]}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final result = await ex.extract('https://vidara.to/CODE?24');
      expect(result.links.single.url, 'https://cdn.test/vd.m3u8');
      expect(result.links.single.isM3u8, isTrue);
      expect(result.subtitles.single.url, 'https://cdn.test/en.vtt');
      expect(result.subtitles.single.label, 'English');
    });

    test('Videa builds the token URL and parses the XML', () async {
      const secret =
          'xHb0ZvME5q8CBcoQi6AngerDu3FGO9fkUlwPmLVY_RTzj2hJIS4NasXWKy1td7p';
      final nonce = '${secret.substring(0, 32)}${'a' * 64}';
      final ex = VideaExtractor(
        fetch: (request) async {
          if (request.url == 'https://videa.hu/videok/film') {
            return ExtractorResponse.ok(
              '<iframe src="/player?v=ABC123"></iframe>',
              url: request.url,
            );
          }
          if (request.url == 'https://videa.hu/player?v=ABC123') {
            return ExtractorResponse.ok('_xt = "$nonce";', url: request.url);
          }
          expect(
            request.url,
            startsWith(
              'https://videa.hu/player/xml?platform=desktop&v=ABC123&_s=',
            ),
          );
          expect(request.url, contains('&_t='));
          return ExtractorResponse.ok(
            '<?xml version="1.0"?><video_source name="720p" exp="123">'
            '//cdn.test/v.mp4</video_source>'
            '<hash_value_720p>HASH</hash_value_720p>',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://videa.hu/videok/film');
      expect(links.single.url, 'https://cdn.test/v.mp4?md5=HASH&expires=123');
      expect(links.single.name, '720p - Videa');
      expect(links.single.referer, 'https://videa.hu');
    });

    test('VideoSeyred reads the playlist JSON', () async {
      final ex = VideoSeyredExtractor(
        fetch: (request) async {
          expect(request.url, 'https://videoseyred.in/playlist/abc.json');
          return ExtractorResponse.ok(
            '[{"image":"i","title":"t","sources":['
            '{"file":"https://cdn.test/vs.mp4","type":"mp4",'
            '"default":"true"}],"tracks":[{"file":"/sub.vtt",'
            '"kind":"captions","label":"English"},{"file":"/x.vtt",'
            '"kind":"thumbnails","label":"Thumb"}]}]',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final result = await ex.extract('https://videoseyred.in/embed/abc?x=1');
      expect(result.links.single.url, 'https://cdn.test/vs.mp4');
      expect(result.subtitles.single.url, 'https://videoseyred.in/sub.vtt');
      expect(result.subtitles.single.label, 'English');
    });

    test('Vidmoly rewrites the embed path', () async {
      final ex = VidmolyExtractor(
        fetch: (request) async {
          expect(request.url, 'https://vidmoly.net/embed-abc.html');
          return ExtractorResponse.ok(
            '<script>jwplayer("v").setup({ sources: '
            '[{ file: "https://cdn.test/vm.m3u8", label: "720p" }] });</script>',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://vidmoly.net/w/abc');
      expect(links.single.url, 'https://cdn.test/vm.m3u8');
    });

    test('VidMoxy decodes the hex file', () async {
      const target = 'https://cdn.test/vmoxy/master.m3u8';
      final encoded = target.codeUnits
          .map((c) => '\\x${c.toRadixString(16).padLeft(2, '0')}')
          .join();
      final ex = VidMoxyExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          'var cfg = { "file": "$encoded", }',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://vidmoxy.com/e/abc');
      expect(links.single.url, target);
    });

    test('the registry routes batch 8 hosts', () {
      expect(
        extractorFor('https://watch.gxplayer.xyz/e/x'),
        isA<StreamEmbedExtractor>(),
      );
      expect(
        extractorFor('https://userscloud.com/x'),
        isA<UserscloudExtractor>(),
      );
      expect(
        extractorFor('https://uservideo.xyz/e/x'),
        isA<UservideoExtractor>(),
      );
      expect(extractorFor('https://vicloud.sbs/e/x'), isA<VicloudExtractor>());
      expect(extractorFor('https://vidara.so/x'), isA<VidaraExtractor>());
      expect(extractorFor('https://videa.hu/x'), isA<VideaExtractor>());
      expect(
        extractorFor('https://videoseyred.in/embed/x'),
        isA<VideoSeyredExtractor>(),
      );
      expect(extractorFor('https://vidmoly.to/w/x'), isA<VidmolyExtractor>());
      expect(extractorFor('https://vidmoxy.com/e/x'), isA<VidMoxyExtractor>());
    });
  });
  group('batch 9 extractors', () {
    test('Vido reads the sources line', () async {
      final ex = VidoExtractor(
        fetch: (request) async {
          expect(request.url, 'https://vido.lol/embed-abc');
          return ExtractorResponse.ok(
            'var p = { sources: ["https://cdn.test/vido.m3u8"] };',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://vido.lol/e/abc');
      expect(links.single.url, 'https://cdn.test/vido.m3u8');
      expect(links.single.isM3u8, isTrue);
    });

    test('Vidoza reads the sourcesCode array', () async {
      final ex = VidozaExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<script>var cfg = {\n'
          'sourcesCode: [{ src: "https://cdn.test/vz.mp4", type: "video/mp4", '
          'label: "SD", res: "720"}],\n'
          '};\n</script>',
          url: request.url,
        ),
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://vidoza.net/e/abc');
      expect(links.single.url, 'https://cdn.test/vz.mp4');
      expect(links.single.quality, 720);
    });

    test('Vids reads the constant', () async {
      final ex = VidsExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          r'const url = "https:\/\/cdn.test\/vids.mp4";',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://vids.st/e/abc');
      expect(links.single.url, 'https://cdn.test/vids.mp4');
    });

    test('Vidsonic decodes the reversed hex URL', () async {
      const target = 'https://cdn.test/vs/master.m3u8';
      final encoded = target
          .split('')
          .reversed
          .map((c) => c.codeUnitAt(0).toRadixString(16).padLeft(2, '0'))
          .join('|');
      final ex = VidsonicExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok("const _0x1 = '$encoded';", url: request.url),
      );
      final links = await ex.getUrl('https://vidsonic.net/e/abc');
      expect(links.single.url, target);
    });

    test('Vixeo reads the base64 config', () async {
      const json = '{"source":"https://cdn.test/vix.m3u8"}';
      final config = base64Encode(utf8.encode(json));
      final ex = VixeoExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          '<div id="streamsonic-player-root" data-config="$config"></div>',
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://vixeo.io/e/abc');
      expect(links.single.url, 'https://cdn.test/vix.m3u8');
    });

    test('Vidstack decrypts the API answer', () async {
      const key = 'kiemtienmua911ca';
      const iv = '1234567890oiuytr';
      const decrypted =
          '{"source":"https://cdn.test/vs.m3u8","subtitle":{"English":"/sub.vtt#x"}}';
      final encrypted = bytesToHex(
        await aesCbcEncrypt(
          utf8.encode(decrypted),
          utf8.encode(key),
          utf8.encode(iv),
        ),
      );
      final ex = VidStackExtractor(
        fetch: (request) async {
          expect(request.url, 'https://vidstack.io/api/v1/video?id=HASH');
          return ExtractorResponse.ok(encrypted, url: request.url);
        },
      );
      final result = await ex.extract('https://vidstack.io/#/HASH');
      expect(result.links.single.url, 'https://cdn.test/vs.m3u8');
      expect(result.subtitles.single.url, 'https://vidstack.io/sub.vtt');
      expect(result.subtitles.single.label, 'English');
    });

    test('Vk reads the renditions and manifests', () async {
      final ex = VkExtractor(
        fetch: (request) async {
          if (!request.headers.containsKey('Cookie')) {
            return ExtractorResponse(
              url: request.url,
              statusCode: 302,
              body: '',
              cookies: {'sid': 'abc'},
            );
          }
          expect(request.headers['Cookie'], 'sid=abc');
          return ExtractorResponse.ok(
            'var opts = {"url720":"https:\\/\\/cdn.test\\/vk720.mp4",'
            '"hls":"https:\\/\\/cdn.test\\/vk.m3u8"};',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://vkvideo.ru/video1');
      expect(links.map((l) => l.url).toList(), [
        'https://cdn.test/vk720.mp4',
        'https://cdn.test/vk.m3u8',
      ]);
      expect(links.first.quality, 720);
      expect(links.last.isM3u8, isTrue);
      expect(links.last.source, 'Vk HLS');
    });

    test('Vtbe unpacks the setup', () async {
      const setup =
          'jwplayer("v").setup({sources:[{file:"https://cdn.test/vt.mp4",'
          'label:"480p"}]})';
      final page =
          "eval(function(p,a,c,k,e,d){return p}"
          "('0',10,1,'$setup'.split('|'),0,{}))";
      final ex = VtbeExtractor(
        fetch: (request) async =>
            ExtractorResponse.ok('<script>$page</script>', url: request.url),
      );
      final links = await ex.getUrl('https://vtbe.to/e/abc');
      expect(links.single.url, 'https://cdn.test/vt.mp4');
      expect(links.single.quality, 480);
    });

    test('Wibufile reads the src entry', () async {
      final ex = WibufileExtractor(
        fetch: (request) async => ExtractorResponse.ok(
          "var cfg = { src: 'https://cdn.test/wb.mp4' };",
          url: request.url,
        ),
      );
      final links = await ex.getUrl('https://wibufile.com/e/abc');
      expect(links.single.url, 'https://cdn.test/wb.mp4');
      expect(links.single.referer, 'https://wibufile.com/');
    });

    test('the registry routes batch 9 hosts', () {
      expect(extractorFor('https://vido.lol/e/x'), isA<VidoExtractor>());
      expect(extractorFor('https://vidoza.net/e/x'), isA<VidozaExtractor>());
      expect(extractorFor('https://vids.st/e/x'), isA<VidsExtractor>());
      expect(
        extractorFor('https://vidsonic.net/e/x'),
        isA<VidsonicExtractor>(),
      );
      expect(extractorFor('https://vixeo.io/e/x'), isA<VixeoExtractor>());
      expect(extractorFor('https://vidstack.io/x'), isA<VidStackExtractor>());
      expect(extractorFor('https://vkvideo.ru/video1'), isA<VkExtractor>());
      expect(extractorFor('https://vtbe.to/e/x'), isA<VtbeExtractor>());
      expect(
        extractorFor('https://wibufile.com/e/x'),
        isA<WibufileExtractor>(),
      );
    });
  });
  group('batch 10 extractors', () {
    test('XStreamCdn reads the sources and captions', () async {
      final ex = XStreamCdnExtractor(
        fetch: (request) async {
          expect(request.url, 'https://embedsito.com/api/source/abc');
          expect(request.method, 'POST');
          expect(request.headers['Referer'], 'https://embedsito.com/v/abc');
          return ExtractorResponse.ok(
            '{"success":true,"player":{"poster_file":'
            '"https://1/poster.jpg"},"data":['
            '{"file":"https://cdn.test/x1.mp4","label":"720p"}],'
            '"captions":[{"id":"9","hash":"h","language":"English",'
            '"extension":"vtt"}]}',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final result = await ex.extract('https://embedsito.com/v/abc');
      expect(result.links.single.url, 'https://cdn.test/x1.mp4');
      expect(result.links.single.quality, 720);
      expect(
        result.subtitles.single.url,
        'https://embedsito.com/asset/userdata/1/caption/h/9.vtt',
      );
      expect(result.subtitles.single.language, 'English');
    });

    test('Zplayer checks and splits every m3u8 in the packed scripts', () async {
      const payload = 'var file = "https://cdn.test/z/master.m3u8";';
      final page =
          "<script>eval(function(p,a,c,k,e,d){return p}"
          "('0',10,1,'$payload'.split('|'),0,{}))</script>";
      final ex = ZplayerExtractor(
        fetch: (request) async {
          if (request.url == 'https://v2.zplayer.live/e/abc') {
            return ExtractorResponse.ok(page, url: request.url);
          }
          expect(request.url, 'https://cdn.test/z/master.m3u8');
          return ExtractorResponse.ok(
            '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720\n720/index.m3u8\n',
            url: request.url,
          );
        },
      );
      final links = await ex.getUrl('https://v2.zplayer.live/e/abc');
      expect(links.single.url, 'https://cdn.test/z/720/index.m3u8');
      expect(links.single.quality, 720);
    });

    test('GDMirrorbot resolves every site of the embed helper', () async {
      final pages = <String, String>{
        'https://gdmirrorbot.nl/embed/abc': '<html><body>embed</body></html>',
        'https://vidhide.test/embed/abc':
            '<script>jwplayer("v").setup({ sources: '
            '[{ file: "https://cdn.test/gd1.mp4", label: "720p" }] });</script>',
        'https://other.test/xyz':
            '<script>var hls = "https://cdn.test/nested/master.m3u8";</script>',
        'https://cdn.test/nested/master.m3u8':
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:RESOLUTION=640x360\n360/index.m3u8\n',
      };
      final ex = GDMirrorbotExtractor(
        fetch: (request) async {
          if (request.url == 'https://gdmirrorbot.nl/embedhelper.php') {
            expect(request.method, 'POST');
            expect(request.body, 'sid=abc');
            return ExtractorResponse.ok(
              '{"siteUrls":{"k1":"https://vidhide.test/embed/",'
              '"k2":"https://other.test/"},"siteFriendlyNames":'
              '{"k1":"StreamHG","k2":"Other"},"mresult":'
              '{"k1":"abc","k2":"xyz"}}',
              url: request.url,
            );
          }
          return ExtractorResponse.ok(
            pages[request.url] ?? '',
            url: request.url,
          );
        },
        decode: (source) => jsonDecode(source),
      );
      final links = await ex.getUrl('https://gdmirrorbot.nl/embed/abc');
      expect(links.map((l) => l.url).toList(), [
        'https://cdn.test/gd1.mp4',
        'https://cdn.test/nested/360/index.m3u8',
      ]);
    });

    test('the registry routes batch 10 hosts', () {
      expect(
        extractorFor('https://embedsito.com/v/x'),
        isA<XStreamCdnExtractor>(),
      );
      expect(
        extractorFor('https://fembed.net/v/x'),
        isA<XStreamCdnExtractor>(),
      );
      expect(
        extractorFor('https://v2.zplayer.live/e/x'),
        isA<ZplayerExtractor>(),
      );
      expect(
        extractorFor('https://gdmirrorbot.nl/embed/x'),
        isA<GDMirrorbotExtractor>(),
      );
      expect(
        extractorFor('https://stream.techinmind.space/embed/x'),
        isA<GDMirrorbotExtractor>(),
      );
    });
  });
  group('YouTube extractor', () {
    test('returns the muxed formats and the HLS manifest', () async {
      final ex = YoutubeExtractor(fetch: (request) async {
        expect(request.url,
            'https://www.youtube.com/youtubei/v1/player?prettyPrint=false');
        expect(request.method, 'POST');
        expect(request.headers['X-YouTube-Client-Name'], '5');
        expect(request.body, contains('"videoId":"jNQXAC9IVRw"'));
        expect(request.body, contains('"clientName":"IOS"'));
        return ExtractorResponse.ok(
            '{"playabilityStatus":{"status":"OK"},"streamingData":{'
            '"formats":[{"url":"https://cdn.test/360.mp4","height":360,'
            '"mimeType":"video/mp4"},{"url":"https://cdn.test/720.mp4",'
            '"height":720,"mimeType":"video/mp4"}],'
            '"hlsManifestUrl":"https://cdn.test/hls/master.m3u8"}}',
            url: request.url);
      });
      final links =
          await ex.getUrl('https://www.youtube.com/watch?v=jNQXAC9IVRw');
      expect(links.map((l) => l.url).toList(),
          ['https://cdn.test/360.mp4', 'https://cdn.test/720.mp4',
           'https://cdn.test/hls/master.m3u8']);
      expect(links.map((l) => l.quality).toList(), [360, 720, null]);
      expect(links.last.isM3u8, isTrue);
    });

    test('falls back to the video-only renditions', () async {
      final ex = YoutubeExtractor(
          fetch: (request) async => ExtractorResponse.ok(
              '{"playabilityStatus":{"status":"OK"},"streamingData":{'
              '"adaptiveFormats":['
              '{"url":"https://cdn.test/v720.mp4","height":720,'
              '"mimeType":"video/mp4"},'
              '{"url":"https://cdn.test/v720b.mp4","height":720,'
              '"mimeType":"video/mp4"},'
              '{"url":"https://cdn.test/a.m4a",'
              '"mimeType":"audio/mp4"}]}}',
              url: request.url));
      final links = await ex.getUrl('https://youtu.be/jNQXAC9IVRw');
      expect(links.single.url, 'https://cdn.test/v720.mp4');
      expect(links.single.name, 'YouTube 720p (video only)');
    });

    test('skips a login-required client answer', () async {
      final ex = YoutubeExtractor(
          fetch: (request) async => ExtractorResponse.ok(
              '{"playabilityStatus":{"status":"LOGIN_REQUIRED"}}',
              url: request.url));
      expect(await ex.getUrl('https://www.youtube.com/watch?v=jNQXAC9IVRw'),
          isEmpty);
    });

    test('the registry routes YouTube hosts', () {
      expect(extractorFor('https://www.youtube.com/watch?v=x'),
          isA<YoutubeExtractor>());
      expect(extractorFor('https://youtu.be/x'), isA<YoutubeExtractor>());
      expect(extractorFor('https://m.youtube.com/watch?v=x'),
          isA<YoutubeExtractor>());
      expect(extractorFor('https://www.youtube-nocookie.com/embed/x'),
          isA<YoutubeExtractor>());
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
