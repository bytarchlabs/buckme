// HTTP primitives for the native extractors: one request/response shape with
// headers, POST bodies, manual https-only redirects and a cookie jar.
//
// The fetcher is injected: ExtensionHostApi passes a client built on its
// permission-checked http client factory, and tests pass fixture clients.

import 'dart:async';

import 'package:http/http.dart' as http;

/// One outbound request from an extractor.
class ExtractorRequest {
  const ExtractorRequest({
    required this.url,
    this.method = 'GET',
    this.headers = const {},
    this.body = '',
    this.followRedirects = true,
    this.timeout = const Duration(seconds: 15),
    this.maxBodyLength = 200000,
  });

  final String url;
  final String method;
  final Map<String, String> headers;
  final String body;
  final bool followRedirects;
  final Duration timeout;
  final int maxBodyLength;
}

/// One response from a host. [url] is the last URL after redirects and
/// [headers] keys are lowercased. [cookies] are the cookies this response set.
class ExtractorResponse {
  const ExtractorResponse({
    required this.url,
    required this.statusCode,
    required this.body,
    this.headers = const {},
    this.cookies = const {},
  });

  /// A successful response body for fixture fetchers.
  factory ExtractorResponse.ok(String body,
          {String url = 'https://fixture.test/'}) =>
      ExtractorResponse(url: url, statusCode: 200, body: body);

  final String url;
  final int statusCode;
  final String body;
  final Map<String, String> headers;
  final Map<String, String> cookies;

  bool get isOk => statusCode >= 200 && statusCode < 300;

  /// A response header by [name], case-insensitive.
  String header(String name) => headers[name.toLowerCase()] ?? '';
}

/// Performs [request] and returns the final response.
typedef ExtractorFetch = Future<ExtractorResponse> Function(
    ExtractorRequest request);

/// A cookie jar plus the manual redirect loop used by the native extractors.
/// One instance lives for one extraction; [close] releases the underlying
/// [http.Client].
class ExtractorHttpClient {
  ExtractorHttpClient({
    http.Client? Function()? clientFactory,
    this.maxRedirects = 5,
  }) : _clientFactory = clientFactory;

  final http.Client? Function()? _clientFactory;
  final int maxRedirects;
  final Map<String, Map<String, String>> _cookiesByHost = {};
  http.Client? _client;
  bool _closed = false;

  http.Client _http() {
    if (_closed) throw StateError('extractor HTTP client is closed');
    return _client ??= _clientFactory?.call() ?? http.Client();
  }

  /// Follows at most [maxRedirects]. Every request URL must stay https.
  void close() {
    _closed = true;
    _client?.close();
    _client = null;
  }

  static Uri _checkedUri(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.fragment.isNotEmpty) {
      throw ArgumentError('only https:// URLs are allowed');
    }
    return uri;
  }

  /// The Cookie header for [uri], or '' when the jar has none.
  String cookieHeaderFor(Uri uri) {
    final host = uri.host.toLowerCase();
    final pairs = <String, String>{};
    for (final entry in _cookiesByHost.entries) {
      final domain = entry.key;
      if (host == domain || host.endsWith('.$domain')) {
        pairs.addAll(entry.value);
      }
    }
    return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  /// Stores the Set-Cookie values from [headers] for [uri] and returns the
  /// cookies that were set (name -> value, expired ones removed).
  Map<String, String> storeCookies(Uri uri, Map<String, String> headers) {
    final set = <String, String>{};
    final raw = headers['set-cookie'];
    if (raw == null || raw.isEmpty) return set;
    final host = uri.host.toLowerCase();
    for (final piece in raw.split(',')) {
      final m = RegExp(r'^\s*([^=;\s]+)=([^;,\s]*)').firstMatch(piece);
      if (m == null) continue;
      final name = m.group(1)!;
      final lower = name.toLowerCase();
      if (lower == 'expires' ||
          lower == 'path' ||
          lower == 'domain' ||
          lower == 'max-age' ||
          lower == 'samesite' ||
          lower == 'secure' ||
          lower == 'httponly' ||
          lower == 'priority') {
        continue;
      }
      final value = m.group(2)!;
      var domain = host;
      final domainMatch =
          RegExp(r';\s*domain=([^;,\s]+)', caseSensitive: false)
              .firstMatch(piece);
      if (domainMatch != null) {
        domain = domainMatch
            .group(1)!
            .toLowerCase()
            .replaceFirst(RegExp(r'^\.'), '');
      }
      final deleted =
          RegExp(r';\s*max-age=0\b', caseSensitive: false).hasMatch(piece);
      final bucket = _cookiesByHost.putIfAbsent(domain, () => {});
      if (deleted) {
        bucket.remove(name);
      } else {
        bucket[name] = value;
        set[name] = value;
      }
    }
    return set;
  }

  /// Sends [request]. Redirects are followed manually, at most [maxRedirects]
  /// hops, and every hop must stay https. The jar's Cookie header is added
  /// unless the request already sets one.
  Future<ExtractorResponse> send(ExtractorRequest request) async {
    var uri = _checkedUri(request.url);
    final originalHost = uri.host.toLowerCase();
    var method = request.method.toUpperCase();
    var body = request.body;
    final headers = <String, String>{
      for (final e in request.headers.entries) e.key: e.value,
    };
    final hasExplicitCookie =
        headers.keys.any((k) => k.toLowerCase() == 'cookie');
    for (var hop = 0; hop <= maxRedirects; hop++) {
      if (uri.host.toLowerCase() != originalHost) {
        headers.removeWhere((k, _) {
          final lower = k.toLowerCase();
          return lower == 'cookie' || lower == 'authorization';
        });
      }
      final req = http.Request(method, uri);
      req.headers.addAll(headers);
      if (!hasExplicitCookie) {
        final cookie = cookieHeaderFor(uri);
        if (cookie.isNotEmpty) req.headers['Cookie'] = cookie;
      }
      if (body.isNotEmpty) req.body = body;

      final streamed = await _http().send(req).timeout(request.timeout);
      final response =
          await http.Response.fromStream(streamed).timeout(request.timeout);
      final responseHeaders = <String, String>{
        for (final e in response.headers.entries) e.key.toLowerCase(): e.value,
      };
      final setCookies = storeCookies(uri, responseHeaders);
      final location = responseHeaders['location'];
      final isRedirect =
          const [301, 302, 303, 307, 308].contains(response.statusCode);
      if (request.followRedirects &&
          isRedirect &&
          location != null &&
          location.isNotEmpty &&
          hop < maxRedirects) {
        final next = _checkedUri(uri.resolve(location).toString());
        if (response.statusCode == 303 ||
            ((response.statusCode == 301 || response.statusCode == 302) &&
                method == 'POST')) {
          method = 'GET';
          body = '';
          headers.removeWhere((k, _) {
            final lower = k.toLowerCase();
            return lower == 'content-type' || lower == 'content-length';
          });
        }
        uri = next;
        continue;
      }
      var text = response.body;
      if (text.length > request.maxBodyLength) {
        text = text.substring(0, request.maxBodyLength);
      }
      return ExtractorResponse(
        url: uri.toString(),
        statusCode: response.statusCode,
        body: text,
        headers: responseHeaders,
        cookies: setCookies,
      );
    }
    throw StateError('too many redirects');
  }
}

/// The default fetcher: one temporary client per request, for standalone
/// calls and tests. The host passes a shared client for a whole extraction.
Future<ExtractorResponse> defaultExtractorFetch(
    ExtractorRequest request) async {
  final client = ExtractorHttpClient();
  try {
    return await client.send(request);
  } finally {
    client.close();
  }
}
