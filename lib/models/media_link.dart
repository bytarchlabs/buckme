// Deep links into the native media center.
//
// The same request travels two ways: as a `buckme://media?...` link (shared
// by the title page, an extension or another app) and as the map handed to
// the `/extension` route once the link is opened inside BuckMe.

class MediaOpenRequest {
  const MediaOpenRequest({
    required this.extensionId,
    required this.providerId,
    required this.url,
    this.name = '',
    this.poster = '',
    this.type = '',
    this.score = '',
    this.play = false,
  });

  /// The installed extension that owns the media center screen.
  final String extensionId;

  /// The provider inside that extension (e.g. `youtube`).
  final String providerId;

  /// The provider's title/page URL.
  final String url;

  final String name;
  final String poster;
  final String type;
  final String score;

  /// Open the first playable entry straight away instead of the title page.
  final bool play;

  bool get isValid => extensionId.trim().isNotEmpty && url.trim().isNotEmpty;

  Map<String, Object?> toMap() => {
        'extension': extensionId,
        'provider': providerId,
        'url': url,
        'name': name,
        'poster': poster,
        'type': type,
        'score': score,
        'play': play,
      };

  factory MediaOpenRequest.fromMap(Map<dynamic, dynamic> map) {
    String str(String key) => (map[key] ?? '').toString();
    final playRaw = map['play'];
    final play = playRaw == true ||
        playRaw == 1 ||
        playRaw?.toString().toLowerCase() == 'true' ||
        playRaw?.toString() == '1';
    return MediaOpenRequest(
      extensionId: str('extension').isEmpty
          ? str('extensionId')
          : str('extension'),
      providerId: str('provider').isEmpty ? str('providerId') : str('provider'),
      url: str('url'),
      name: str('name'),
      poster: str('poster'),
      type: str('type'),
      score: str('score'),
      play: play,
    );
  }

  /// Parses a `buckme://media?...` link. Returns null for any other link.
  static MediaOpenRequest? fromUri(Uri uri) {
    if (uri.scheme != 'buckme' || uri.host != 'media') return null;
    return MediaOpenRequest.fromMap(uri.queryParameters);
  }

  /// The shareable in-app link for this request.
  String toLink() => Uri(
        scheme: 'buckme',
        host: 'media',
        queryParameters: {
          'extension': extensionId,
          if (providerId.isNotEmpty) 'provider': providerId,
          'url': url,
          if (name.isNotEmpty) 'name': name,
          if (poster.isNotEmpty) 'poster': poster,
          if (type.isNotEmpty) 'type': type,
          if (score.isNotEmpty) 'score': score,
          if (play) 'play': '1',
        },
      ).toString();
}
