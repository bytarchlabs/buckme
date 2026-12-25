import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/models/media_link.dart';

void main() {
  group('media deep links', () {
    test('round-trips through a buckme://media link', () {
      const request = MediaOpenRequest(
        extensionId: 'com.example.video_providers',
        providerId: 'youtube',
        url: 'https://www.youtube.com/watch?v=abc',
        name: 'A video',
        poster: 'https://img.example/p.jpg',
        type: 'Movie',
        score: '8.1',
        play: true,
      );
      final link = request.toLink();
      expect(link, startsWith('buckme://media?'));
      final parsed = MediaOpenRequest.fromUri(Uri.parse(link));
      expect(parsed, isNotNull);
      expect(parsed!.extensionId, request.extensionId);
      expect(parsed.providerId, request.providerId);
      expect(parsed.url, request.url);
      expect(parsed.name, request.name);
      expect(parsed.poster, request.poster);
      expect(parsed.type, request.type);
      expect(parsed.score, request.score);
      expect(parsed.play, isTrue);
      expect(parsed.isValid, isTrue);
    });

    test('a map argument opens the same request', () {
      final request = MediaOpenRequest.fromMap({
        'extension': 'com.example.video_providers',
        'provider': 'dailymotion',
        'url': 'https://www.dailymotion.com/video/x1',
      });
      expect(request.extensionId, 'com.example.video_providers');
      expect(request.providerId, 'dailymotion');
      expect(request.url, 'https://www.dailymotion.com/video/x1');
      expect(request.play, isFalse);
    });

    test('other links are not media requests', () {
      expect(MediaOpenRequest.fromUri(Uri.parse('buckme://post?id=1')), isNull);
      expect(
          MediaOpenRequest.fromUri(Uri.parse('https://example.com/media')), isNull);
      expect(
          MediaOpenRequest.fromUri(Uri.parse('buckme://media?url=x'))!.isValid,
          isFalse);
    });
  });
}
