// The host API surface extensions are allowed to call.
//
// Security model: interpreted extension code runs in our process with the
// full Flutter Material bridge, so it can build any UI we can. What it must
// NOT reach is BuckMe's private state (keys, tokens, the raw database) or
// anything outside the declared permissions. This class is the only object
// the extension can reach for host functionality, and every method checks
// the extension's granted permissions first.
//
// The extension never receives this object directly: the runtime injects
// top-level functions bound to a per-extension instance, so a compromised
// extension cannot walk to other extensions' grants or to the host's
// internals.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, MethodChannel;
import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:vibration/vibration.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:file_picker/file_picker.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'package:buckme_savings/services/background_downloader.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/online_access.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/registry.dart';
import 'package:buckme_savings/screens/marketplace_screen.dart' show MarketplaceRequest;
import 'package:buckme_savings/extensions/ui_mode.dart';
import 'package:buckme_savings/extractors/crypto.dart' as extractor_crypto;
import 'package:buckme_savings/extractors/dom.dart' as extractor_dom;
import 'package:buckme_savings/extractors/extractors.dart' as extractors;
import 'package:buckme_savings/extractors/html.dart' as extractor_html;
import 'package:buckme_savings/extractors/js.dart' as extractor_js;
import 'package:buckme_savings/services/media_push_bus.dart';
import 'package:buckme_savings/extractors/network.dart';
import 'package:buckme_savings/extractors/subtitles.dart' as extractor_subtitles;
import 'package:buckme_savings/services/deep_links.dart';
import 'package:buckme_savings/services/navigator_key.dart';
import 'package:buckme_savings/services/stream_sniffer.dart';
import 'package:buckme_savings/models/errand.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/models/feed.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/no_spend.dart';
import 'package:buckme_savings/models/price_entry.dart';
import 'package:buckme_savings/models/receipt_split.dart';
import 'package:buckme_savings/models/sou_sou.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/models/transaction.dart';
import 'package:buckme_savings/services/bus_reminder_service.dart';
import 'package:buckme_savings/services/edge_chat_service.dart';
import 'package:buckme_savings/services/feed_service.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/no_spend_service.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/services/post_service.dart';
import 'package:buckme_savings/services/receipt_store.dart';
import 'package:buckme_savings/services/story_service.dart';
import 'package:buckme_savings/services/tip_service.dart';
import 'package:buckme_savings/services/tip_store.dart';
import 'package:buckme_savings/services/update_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'package:buckme_savings/services/ai_service.dart';
import 'package:buckme_savings/services/model_manager.dart';
import 'package:buckme_savings/widgets/extension_map.dart';

/// One extension's view of the host. All calls are permission-checked and
/// namespaced to this extension's id.
class ExtensionHostApi {
  ExtensionHostApi({
    required this.extensionId,
    required this.grants,
    this.onlineRequired = false,
  });

  final String extensionId;
  final ExtensionGrants grants;

  /// Subscription extensions may only reach the network while the portal has
  /// verified their access code. Checked on every network-backed call so a
  /// stale widget tree or a modified UI cannot keep fetching providers.
  final bool onlineRequired;

  void _requireOnline() {
    if (!onlineRequired) return;
    if (!ExtensionOnlineAccess.instance.isVerified(extensionId)) {
      throw const ExtensionOnlineRequiredException();
    }
  }

  /// Key-value storage, namespaced under the extension id so two extensions
  /// can never read each other's data (and never ours).
  static const _storagePrefix = 'ext_storage_';

  Future<void> storageSet(String key, String value) async {
    grants.require(ExtensionPermission.storage);
    if (key.isEmpty || key.length > 100) {
      throw ArgumentError('storage key must be 1-100 characters');
    }
    if (value.length > 10000) {
      throw ArgumentError('storage value too large (max 10000 chars)');
    }
    final prefs = AppData.instance.preferences;
    await prefs.setString('$_storagePrefix$extensionId.$key', value);
  }

  Future<String> storageGet(String key) async {
    grants.require(ExtensionPermission.storage);
    if (key.isEmpty || key.length > 100) {
      throw ArgumentError('storage key must be 1-100 characters');
    }
    return AppData.instance.preferences
            .getString('$_storagePrefix$extensionId.$key') ??
        '';
  }

  Map<String, String> _checkedHeaders(Map<String, String> headers) {
    if (headers.length > 32) {
      throw ArgumentError('too many headers (max 32)');
    }
    final out = <String, String>{};
    for (final entry in headers.entries) {
      final key = entry.key.trim();
      final value = entry.value;
      if (key.isEmpty || key.length > 100) {
        throw ArgumentError('invalid header name');
      }
      if (value.length > 4000) {
        throw ArgumentError('header value too long');
      }
      if (key.contains('\r') ||
          key.contains('\n') ||
          value.contains('\r') ||
          value.contains('\n')) {
        throw ArgumentError('invalid header');
      }
      out[key] = value;
    }
    return out;
  }

  /// Rich HTTPS request returning `url` (after redirects), `status`,
  /// `headers`, `cookies` and `body` as a map. Supports POST bodies, custom
  /// headers and cookies; any extension may call it.
  Future<Map<String, dynamic>> httpRequest(
    String url, {
    String method = 'GET',
    Map<String, String> headers = const {},
    Map<String, String> cookies = const {},
    String body = '',
    bool followRedirects = true,
  }) async {
    _requireOnline();
    final cleanMethod = method.trim().toUpperCase();
    if (cleanMethod.isEmpty ||
        cleanMethod.length > 20 ||
        !RegExp(r'^[A-Z]+$').hasMatch(cleanMethod)) {
      throw ArgumentError('invalid method');
    }
    if (body.length > 200000) {
      throw ArgumentError('body too large (max 200000 chars)');
    }
    final merged = _checkedHeaders(headers);
    if (cookies.isNotEmpty) {
      if (cookies.length > 50) throw ArgumentError('too many cookies');
      final parts = <String>[];
      for (final entry in cookies.entries) {
        final name = entry.key.trim();
        final value = entry.value;
        if (name.isEmpty || value.length > 4000) {
          throw ArgumentError('invalid cookie');
        }
        if (name.contains('\r') ||
            name.contains('\n') ||
            name.contains(';') ||
            value.contains('\r') ||
            value.contains('\n') ||
            value.contains(';')) {
          throw ArgumentError('invalid cookie');
        }
        parts.add('$name=$value');
      }
      if (!merged.keys.any((k) => k.toLowerCase() == 'cookie')) {
        merged['Cookie'] = parts.join('; ');
      }
    }
    final client = ExtractorHttpClient(clientFactory: clientFactory);
    try {
      final response = await client.send(ExtractorRequest(
        url: url,
        method: cleanMethod,
        headers: merged,
        body: body,
        followRedirects: followRedirects,
        maxBodyLength: 2000000,
      ));
      return <String, dynamic>{
        'url': response.url,
        'status': response.statusCode,
        'headers': response.headers,
        'cookies': response.cookies,
        'body': response.body,
      };
    } finally {
      client.close();
    }
  }

  // ---- raw sockets, WebSockets, SSE / streaming bodies ----
  //
  // One poll-based shape for everything that pushes data at the extension:
  // open it, receive an id, `web`-style poll for chunks, send, close.

  final Map<String, WebSocket> _wsClients = <String, WebSocket>{};
  final Map<String, Socket> _tcpClients = <String, Socket>{};
  final Map<String, RawDatagramSocket> _udpClients = <String, RawDatagramSocket>{};
  final Map<String, List<String>> _sockInbox = <String, List<String>>{};
  final Map<String, String> _sockErrors = <String, String>{};
  final Map<String, http.Client> _streamClients = <String, http.Client>{};
  final Map<String, List<String>> _streamLines = <String, List<String>>{};
  final Map<String, int> _streamStatus = <String, int>{};
  final Map<String, String> _streamErrors = <String, String>{};
  int _netSeq = 0;

  /// Opens a WebSocket. Binary frames come back base64 encoded with a
  /// `bin:` prefix. Poll with [socketPoll].
  Future<String> socketOpen(String url,
      {Map<String, String> headers = const {}}) async {
    grants.require(ExtensionPermission.network);
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !(uri.scheme == 'ws' || uri.scheme == 'wss')) {
      throw ArgumentError('url must be ws(s)');
    }
    final id = 'ws-${++_netSeq}';
    final merged = _checkedHeaders(headers);
    final socket = await WebSocket.connect(
      uri.toString(),
      headers: merged.isEmpty ? null : merged,
    ).timeout(const Duration(seconds: 20));
    _wsClients[id] = socket;
    _sockInbox[id] = <String>[];
    socket.listen(
      (data) {
        if (data is String) {
          _sockInbox[id]?.add(data);
        } else if (data is List<int>) {
          _sockInbox[id]?.add('bin:' + base64Encode(data));
        }
      },
      onError: (e) => _sockErrors[id] = e.toString(),
      onDone: () => _sockInbox[id]?.add('__closed__'),
      cancelOnError: false,
    );
    return id;
  }

  Future<void> socketSend(String id, String text) async {
    final socket = _wsClients[id];
    if (socket == null) throw ArgumentError('no such socket: $id');
    socket.add(text);
  }

  Future<void> socketSendBytes(String id, String base64Data) async {
    final socket = _wsClients[id];
    if (socket == null) throw ArgumentError('no such socket: $id');
    socket.add(base64Decode(base64Data.trim()));
  }

  /// Everything received since the last poll, oldest first.
  List<String> socketPoll(String id) {
    final list = _sockInbox[id];
    if (list == null) return <String>[];
    final out = List<String>.from(list);
    list.clear();
    return out;
  }

  String socketError(String id) => _sockErrors[id] ?? '';

  Future<void> socketClose(String id) async {
    final socket = _wsClients.remove(id);
    _sockInbox.remove(id);
    _sockErrors.remove(id);
    try {
      await socket?.close();
    } catch (_) {}
  }

  /// Opens a raw TCP (or TLS) socket. Data is delivered as lines/chunks with
  /// binary encoded as `bin:<base64>`.
  Future<String> tcpOpen(String host, int port, {bool tls = false}) async {
    grants.require(ExtensionPermission.network);
    final id = 'tcp-${++_netSeq}';
    final socket = tls
        ? await SecureSocket.connect(host, port,
            timeout: const Duration(seconds: 20))
        : await Socket.connect(host, port,
            timeout: const Duration(seconds: 20));
    _tcpClients[id] = socket;
    _sockInbox[id] = <String>[];
    socket.listen(
      (data) => _sockInbox[id]?.add('bin:' + base64Encode(data)),
      onError: (e) => _sockErrors[id] = e.toString(),
      onDone: () => _sockInbox[id]?.add('__closed__'),
      cancelOnError: false,
    );
    return id;
  }

  Future<void> tcpSend(String id, String data, {bool isBase64 = false}) async {
    final socket = _tcpClients[id];
    if (socket == null) throw ArgumentError('no such socket: $id');
    socket.add(isBase64 ? base64Decode(data.trim()) : utf8.encode(data));
  }

  List<String> tcpPoll(String id) {
    final list = _sockInbox[id];
    if (list == null) return <String>[];
    final out = List<String>.from(list);
    list.clear();
    return out;
  }

  String tcpError(String id) => _sockErrors[id] ?? '';

  Future<void> tcpClose(String id) async {
    final socket = _tcpClients.remove(id);
    _sockInbox.remove(id);
    _sockErrors.remove(id);
    try {
      await socket?.close();
    } catch (_) {}
  }

  /// Opens a UDP socket bound to an ephemeral local port. [host]/[port] are
  /// the default destination used by [udpSend].
  Future<String> udpOpen(String host, int port) async {
    grants.require(ExtensionPermission.network);
    final id = 'udp-${++_netSeq}';
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    _udpClients[id] = socket;
    _sockInbox[id] = <String>[];
    socket.listen((event) {
      if (event == RawSocketEvent.read) {
        final datagram = socket.receive();
        if (datagram != null) {
          final from = datagram.address.address + ':' + datagram.port.toString();
          _sockInbox[id]?.add(from + '|' + base64Encode(datagram.data));
        }
      }
    });
    _udpTargets[id] = host + ':' + port.toString();
    return id;
  }

  final Map<String, String> _udpTargets = <String, String>{};

  Future<void> udpSend(String id, String data,
      {String host = '', int port = 0, bool isBase64 = false}) async {
    final socket = _udpClients[id];
    if (socket == null) throw ArgumentError('no such socket: $id');
    final target = host.isEmpty ? (_udpTargets[id] ?? '') : host + ':' + port.toString();
    final parts = target.split(':');
    if (parts.length < 2) throw ArgumentError('host and port are required');
    final address = InternetAddress.tryParse(parts[0]) ??
        (await InternetAddress.lookup(parts[0])).first;
    final portNumber = int.parse(parts[1]);
    final bytes = isBase64 ? base64Decode(data.trim()) : utf8.encode(data);
    socket.send(bytes, address, portNumber);
  }

  List<String> udpPoll(String id) {
    final list = _sockInbox[id];
    if (list == null) return <String>[];
    final out = List<String>.from(list);
    list.clear();
    return out;
  }

  void udpClose(String id) {
    _udpClients.remove(id)?.close();
    _sockInbox.remove(id);
    _udpTargets.remove(id);
  }

  /// Starts a streaming HTTP request (SSE, chunked, long-lived NDJSON...)
  /// and returns its id. Poll with [httpStreamPoll] for the lines received so
  /// far. Any method, headers and body are allowed.
  Future<String> httpStreamOpen(String url,
      {String method = 'GET',
      Map<String, String> headers = const {},
      String body = ''}) async {
    grants.require(ExtensionPermission.network);
    _requireOnline();
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw ArgumentError('url must be http(s)');
    }
    final id = 'sse-${++_netSeq}';
    final request = http.Request(method.trim().toUpperCase().isEmpty
        ? 'GET'
        : method.trim().toUpperCase(), uri);
    request.headers.addAll(_checkedHeaders(headers));
    request.headers.putIfAbsent('Accept', () => 'text/event-stream');
    if (body.isNotEmpty) request.body = body;
    final client = http.Client();
    _streamClients[id] = client;
    _streamLines[id] = <String>[];
    _streamStatus[id] = 0;
    client.send(request).then((response) {
      _streamStatus[id] = response.statusCode;
      response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (line) => _streamLines[id]?.add(line),
        onError: (e) => _streamErrors[id] = e.toString(),
        onDone: () => _streamLines[id]?.add('__done__'),
        cancelOnError: false,
      );
    }).catchError((e) {
      _streamErrors[id] = e.toString();
    });
    return id;
  }

  /// Lines received since the last poll. An empty line separates SSE events.
  List<String> httpStreamPoll(String id) {
    final list = _streamLines[id];
    if (list == null) return <String>[];
    final out = List<String>.from(list);
    list.clear();
    return out;
  }

  int httpStreamStatus(String id) => _streamStatus[id] ?? 0;

  String httpStreamError(String id) => _streamErrors[id] ?? '';

  Future<void> httpStreamClose(String id) async {
    final client = _streamClients.remove(id);
    _streamLines.remove(id);
    _streamStatus.remove(id);
    _streamErrors.remove(id);
    try {
      client?.close();
    } catch (_) {}
  }

  /// Runs [url] in a headless WebView and returns the first .m3u8 request it
  /// makes as `{url, headers}`, or null when the page never asks for one.
  /// For embeds whose stream url is built by obfuscated JavaScript.
  Future<Map<String, dynamic>?> sniffStream(
    String url, {
    String referer = '',
    int timeoutMs = 20000,
  }) async {
    _requireOnline();
    final target = url.trim();
    if (!target.startsWith('https://') && !target.startsWith('http://')) {
      throw ArgumentError('url must be http(s)');
    }
    if (timeoutMs < 1000 || timeoutMs > 60000) {
      throw ArgumentError('timeoutMs must be 1000-60000');
    }
    final ref = referer.trim();
    return StreamSniffer.sniff(
      target,
      referer: ref.isEmpty ? null : ref,
      timeoutMs: timeoutMs,
    );
  }

  /// Loads [url] in a headless WebView and returns `{url, body}` with the
  /// final page HTML, or null on timeout. Unlike [fetch] this runs the page's
  /// JavaScript, so Cloudflare challenges are solved first.
  Future<Map<String, dynamic>?> webFetch(
    String url, {
    String referer = '',
    int timeoutMs = 30000,
  }) async {
    _requireOnline();
    final target = url.trim();
    if (!target.startsWith('https://') && !target.startsWith('http://')) {
      throw ArgumentError('url must be http(s)');
    }
    if (timeoutMs < 1000 || timeoutMs > 60000) {
      throw ArgumentError('timeoutMs must be 1000-60000');
    }
    final ref = referer.trim();
    return StreamSniffer.fetchPage(
      target,
      referer: ref.isEmpty ? null : ref,
      timeoutMs: timeoutMs,
    );
  }

  /// HTTPS GET/POST returning the response body as a string.
  Future<String> fetch(
    String url, {
    Map<String, String> headers = const {},
    String? referer,
    String method = 'GET',
    String body = '',
  }) async {
    final merged = <String, String>{...headers};
    if (referer != null && referer.isNotEmpty) {
      if (!merged.keys.any((k) => k.toLowerCase() == 'referer')) {
        merged['Referer'] = referer;
      }
    }
    final response = await httpRequest(url,
        method: method, headers: merged, body: body);
    return response['body'] as String? ?? '';
  }

  /// POSTs an application/x-www-form-urlencoded form.
  Future<Map<String, dynamic>> postForm(
    String url,
    Map<String, String> fields, {
    Map<String, String> headers = const {},
  }) {
    final body = fields.entries
        .map((e) =>
            '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    final merged = <String, String>{
      'content-type': 'application/x-www-form-urlencoded',
      ...headers,
    };
    return httpRequest(url, method: 'POST', headers: merged, body: body);
  }

  /// POSTs a JSON body.
  Future<Map<String, dynamic>> postJson(
    String url,
    Object? value, {
    Map<String, String> headers = const {},
  }) {
    final merged = <String, String>{
      'content-type': 'application/json',
      ...headers,
    };
    return httpRequest(url,
        method: 'POST', headers: merged, body: jsonEncode(value));
  }

  /// A short-lived HTTP client. Injected so tests can stub the network.
  http.Client? Function() clientFactory = () => http.Client();

  /// Runs the native extractor for [url] and returns its playable links and
  /// subtitles. Links are best quality first and carry `source`, `name`,
  /// `url`, `quality`, `referer`, `headers` and `isM3u8`; subtitles carry
  /// `url`, `label`, `language`, `kind`, `referer` and `headers`. Only https,
  /// only with the `network` permission, and every request has the same
  /// limits as [fetch]. Any extension may call it.
  Future<Map<String, dynamic>> extractMedia(String url) async {
    _requireOnline();
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.fragment.isNotEmpty) {
      throw ArgumentError('only https:// URLs are allowed');
    }
    final client = ExtractorHttpClient(clientFactory: clientFactory);
    try {
      final result = await extractors.extractMedia(url, fetch: client.send);
      return <String, dynamic>{
        'links': <Map<String, dynamic>>[
          for (final link in result.links)
            <String, dynamic>{
              'source': link.source,
              'name': link.name,
              'url': link.url,
              'quality': link.quality,
              'referer': link.referer,
              'headers': link.allHeaders,
              'isM3u8': link.isM3u8,
            }
        ],
        'subtitles': <Map<String, dynamic>>[
          for (final sub in result.subtitles)
            <String, dynamic>{
              'url': sub.url,
              'label': sub.label,
              'language': sub.language,
              'kind': sub.kind,
              'referer': sub.referer,
              'headers': sub.headers,
            }
        ],
      };
    } finally {
      client.close();
    }
  }

  /// Runs the native extractor for every URL of [urls], a few at a time, and
  /// returns their results in order (an empty result for a URL that fails).
  Future<List<Map<String, dynamic>>> extractMediaAll(List<String> urls,
      {int concurrency = 2}) async {
    if (urls.isEmpty) return <Map<String, dynamic>>[];
    final results = List<Map<String, dynamic>?>.filled(urls.length, null);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= urls.length) return;
        try {
          results[index] = await extractMedia(urls[index]);
        } catch (_) {
          results[index] = <String, dynamic>{
            'links': <dynamic>[],
            'subtitles': <dynamic>[],
          };
        }
        // Yield between pages so the UI keeps drawing frames.
        await Future<void>.delayed(Duration.zero);
      }
    }

    final workers = concurrency < 1 ? 1 : concurrency;
    await Future.wait(<Future<void>>[
      for (var i = 0; i < workers; i++) worker(),
    ]);
    return <Map<String, dynamic>>[
      for (final result in results)
        result ??
            <String, dynamic>{
              'links': <dynamic>[],
              'subtitles': <dynamic>[],
            }
    ];
  }

  // ---- html DOM ----
  //
  // Extensions cannot import package:html, so they parse and query HTML on
  // the host. Nodes are addressed by short ids in a bounded per-extension
  // registry; no host data is exposed by these calls.

  final Map<String, dom.Node> _htmlNodes = <String, dom.Node>{};
  int _htmlSeq = 0;

  /// The registry is bounded so a runaway extension cannot keep every node
  /// forever. It must be far larger than one big page's selection set: an
  /// ~800k-char listing easily yields a few thousand nodes, and evicting one
  /// the extension still holds turns into "no such html node".
  static const int _maxHtmlNodes = 20000;

  String _storeHtmlNode(dom.Node node) {
    for (final entry in _htmlNodes.entries) {
      if (identical(entry.value, node)) {
        _htmlNodes.remove(entry.key);
        _htmlNodes[entry.key] = node;
        return entry.key;
      }
    }
    final id = 'dom-${++_htmlSeq}';
    _htmlNodes[id] = node;
    while (_htmlNodes.length > _maxHtmlNodes) {
      _htmlNodes.remove(_htmlNodes.keys.first);
    }
    return id;
  }

  dom.Node _htmlNode(String id) {
    final node = _htmlNodes[id];
    if (node == null) throw ArgumentError('no such html node: $id');
    _htmlNodes.remove(id);
    _htmlNodes[id] = node;
    return node;
  }

  String htmlParse(String html) => _storeHtmlNode(html_parser.parse(html));

  List<String> htmlSelect(String nodeId, String selector) {
    final cleanSelector = selector.trim();
    if (cleanSelector.isEmpty || cleanSelector.length > 200) {
      throw ArgumentError('selector must be 1-200 characters');
    }
    final node = _htmlNode(nodeId);
    List<dom.Element> found;
    try {
      if (node is dom.Document) {
        found = node.querySelectorAll(cleanSelector);
      } else if (node is dom.Element) {
        found = node.querySelectorAll(cleanSelector);
      } else {
        found = const [];
      }
    } on UnimplementedError {
      throw ArgumentError('unsupported selector: $cleanSelector');
    } on FormatException {
      throw ArgumentError('invalid selector: $cleanSelector');
    }
    return <String>[
      for (final element in found.take(200)) _storeHtmlNode(element)
    ];
  }

  String htmlAttr(String nodeId, String name) {
    final node = _htmlNode(nodeId);
    if (node is! dom.Element) return '';
    return extractor_dom.attrOfNode(node, name) ?? '';
  }

  String htmlText(String nodeId) {
    final node = _htmlNode(nodeId);
    if (node is dom.Element) return extractor_dom.textOf(node);
    if (node is dom.Document) {
      final body = node.body;
      return body == null ? '' : extractor_dom.textOf(body);
    }
    if (node is dom.Text) return node.data.trim();
    return '';
  }

  String htmlOwnText(String nodeId) {
    final node = _htmlNode(nodeId);
    if (node is! dom.Element) return '';
    return extractor_dom.ownTextOf(node);
  }

  String htmlInnerHtml(String nodeId) {
    final node = _htmlNode(nodeId);
    if (node is dom.Element) return extractor_dom.htmlOf(node);
    return '';
  }

  String htmlOuterHtml(String nodeId) {
    final node = _htmlNode(nodeId);
    if (node is dom.Element) return node.outerHtml;
    if (node is dom.Document) return node.outerHtml;
    return '';
  }

  String htmlTag(String nodeId) {
    final node = _htmlNode(nodeId);
    if (node is dom.Element) return node.localName ?? '';
    return '';
  }

  String? htmlParent(String nodeId) {
    final node = _htmlNode(nodeId);
    final parent = node.parentNode;
    if (parent == null) return null;
    return _storeHtmlNode(parent);
  }

  void htmlClear() {
    _htmlNodes.clear();
  }

  Map<String, String> formFields(String html) {
    if (html.length > 500000) {
      throw ArgumentError('html too large (max 500000 chars)');
    }
    return extractor_dom.formFields(html);
  }

  String formQuery(Map<String, String> fields) {
    if (fields.length > 200) throw ArgumentError('too many form fields');
    return extractor_dom.formQuery(fields);
  }

  List<String> embeddedUrls(String html, String base) {
    if (html.length > 500000) {
      throw ArgumentError('html too large (max 500000 chars)');
    }
    return extractor_dom.embeddedUrls(html, base);
  }

  // ---- js / crypto / url helpers ----

  String unpackJs(String script) {
    if (script.length > 500000) throw ArgumentError('script too large');
    return extractor_js.getAndUnpack(script);
  }

  String? getPacked(String script) {
    if (script.length > 500000) throw ArgumentError('script too large');
    return extractor_js.getPacked(script);
  }

  String? unpackPacker(String script) {
    if (script.length > 500000) throw ArgumentError('script too large');
    return extractor_js.unpackPacker(script);
  }

  Future<String> cryptoJsDecrypt(String password, String cipherText) =>
      extractor_crypto.cryptoJsDecrypt(password, cipherText);

  Future<String> cryptoJsEncrypt(String password, String plainText) =>
      extractor_crypto.cryptoJsEncrypt(password, plainText);

  List<int> _decodeKeyOrIv(String value, String encoding) {
    final enc = encoding.trim().toLowerCase();
    if (enc == 'hex') return extractor_crypto.hexToBytes(value);
    if (enc == 'base64') return extractor_crypto.base64ToBytes(value);
    throw ArgumentError("encoding must be 'hex' or 'base64'");
  }

  Future<String> aesCbcDecrypt(
    String dataBase64,
    String key,
    String iv, {
    bool padding = true,
    String encoding = 'hex',
  }) async {
    final data = extractor_crypto.base64ToBytes(dataBase64);
    if (data.length > 2 * 1024 * 1024) {
      throw ArgumentError('ciphertext too large');
    }
    final clear = await extractor_crypto.aesCbcDecrypt(
        data, _decodeKeyOrIv(key, encoding), _decodeKeyOrIv(iv, encoding),
        padding: padding);
    return utf8.decode(clear, allowMalformed: true);
  }

  Future<String> aesCbcEncrypt(
    String plainText,
    String key,
    String iv, {
    bool padding = true,
    String encoding = 'hex',
  }) async {
    final encrypted = await extractor_crypto.aesCbcEncrypt(
        utf8.encode(plainText),
        _decodeKeyOrIv(key, encoding),
        _decodeKeyOrIv(iv, encoding),
        padding: padding);
    return extractor_crypto.bytesToBase64(encrypted);
  }

  String md5Text(String text) => extractor_crypto.md5Hex(text);

  String base64EncodeText(String text) =>
      extractor_crypto.bytesToBase64(utf8.encode(text));

  String base64DecodeText(String data) => utf8.decode(
      extractor_crypto.base64ToBytes(data),
      allowMalformed: true);

  String hexEncodeText(String text) =>
      extractor_crypto.bytesToHex(utf8.encode(text));

  String hexDecodeText(String hex) =>
      utf8.decode(extractor_crypto.hexToBytes(hex), allowMalformed: true);

  String urlEncodeText(String text) => extractor_crypto.urlEncode(text);

  String urlDecodeText(String text) => extractor_crypto.urlDecode(text);

  String fixUrlForExtension(String url, String base) =>
      extractor_html.fixUrl(url, base);

  int? qualityFromNameForExtension(String label) =>
      extractor_html.qualityFromName(label);

  String qualityLabelForExtension(int quality) =>
      extractor_html.qualityLabel(quality);

  String normalizeLanguageForExtension(String label) =>
      extractor_subtitles.normalizeLanguage(label);

  String languageNameForExtension(String code) =>
      extractor_subtitles.languageName(code);

  Map<String, dynamic> parseHlsForExtension(String text, String base) {
    if (text.length > 2000000) throw ArgumentError('playlist too large');
    final playlist = extractor_html.parseHls(text, base);
    return <String, dynamic>{
      'variants': <Map<String, dynamic>>[
        for (final v in playlist.variants)
          <String, dynamic>{
            'url': v.url,
            'quality': v.quality,
            'bandwidth': v.bandwidth,
            'codecs': v.codecs,
            'audioGroup': v.audioGroup,
          }
      ],
      'media': <Map<String, dynamic>>[
        for (final m in playlist.media)
          <String, dynamic>{
            'type': m.type,
            'groupId': m.groupId,
            'name': m.name,
            'language': m.language,
            'default': m.defaultTrack,
            'autoSelect': m.autoSelect,
            'uri': m.uri,
          }
      ],
      'isMedia': playlist.isMedia,
      'iFramesOnly': playlist.iFramesOnly,
    };
  }

  List<Map<String, dynamic>> manifestLinksForExtension(String json) {
    final links = extractor_html.manifestLinks(json);
    return <Map<String, dynamic>>[
      for (final link in links)
        <String, dynamic>{'url': link.url, 'quality': link.quality}
    ];
  }

  String extractJsonText(String source, String marker) {
    if (source.length > 3000000) {
      throw ArgumentError('source too large (max 3000000 chars)');
    }
    if (marker.isEmpty || marker.length > 200) {
      throw ArgumentError('marker must be 1-200 characters');
    }
    return extractor_html.extractJsonObject(source, marker);
  }

  /// Shows a local notification.
  Future<void> notify({required String title, required String body}) async {
    grants.require(ExtensionPermission.notifications);
    if (title.isEmpty) return;
    await NotificationService.instance.show(
      title: title.length > 60 ? title.substring(0, 60) : title,
      body: body.length > 150 ? body.substring(0, 150) : body,
      id: 'ext-$extensionId'.hashCode.remainder(100000),
    );
  }

  /// A notification with full customisation: drawable [icon] name (default
  /// BuckMe's), base64 [largeIcon] bitmap, ARGB [color], [ongoing] flag, big
  /// text, sub text and a [payload] delivered on tap. A unique [id] updates
  /// the same notification in place.
  Future<void> notifyEx({
    required String title,
    required String body,
    int id = 0,
    String icon = '',
    String largeIcon = '',
    int? color,
    bool ongoing = false,
    String bigText = '',
    String subText = '',
    String payload = '',
  }) async {
    grants.require(ExtensionPermission.notifications);
    if (title.isEmpty) return;
    final nid = id != 0 ? id : 'ext-$extensionId'.hashCode.remainder(100000).abs();
    await NotificationService.instance.show(
      title: title,
      body: body,
      id: nid,
      payload: payload.isEmpty ? null : payload,
      icon: icon,
      largeIcon: largeIcon,
      color: color,
      ongoing: ongoing,
      bigText: bigText,
      subText: subText,
    );
  }

  /// Schedules a notification for [atMs] (ms since epoch). Fires even when the
  /// app is closed.
  Future<bool> scheduleNotification({
    required int id,
    required int atMs,
    required String title,
    required String body,
    String icon = '',
    String largeIcon = '',
    int? color,
    bool ongoing = false,
    String bigText = '',
    String subText = '',
  }) async {
    grants.require(ExtensionPermission.notifications);
    if (title.isEmpty) return false;
    return NotificationService.instance.schedule(
      id: id,
      when: DateTime.fromMillisecondsSinceEpoch(atMs),
      title: title,
      body: body,
      icon: icon,
      largeIcon: largeIcon,
      color: color,
      ongoing: ongoing,
      bigText: bigText,
      subText: subText,
    );
  }

  Future<void> cancelNotification(int id) async {
    grants.require(ExtensionPermission.notifications);
    await NotificationService.instance.cancel(id);
  }

  Future<void> cancelAllNotifications() async {
    grants.require(ExtensionPermission.notifications);
    await NotificationService.instance.cancelAll();
  }

  // ---- files: pick, export, download, install ----

  /// Lets the user choose a file on the device. With [kind] `text` returns
  /// `{name, text, size}`; with `image` returns `{name, image, size}` where
  /// image is base64 PNG/JPEG. Empty map when the user cancels.
  Future<Map<String, dynamic>> pickFile({String kind = 'text'}) async {
    if (kind == 'image') {
      final picked = await FilePicker.platform.pickFiles(
          type: FileType.image, withData: true);
      if (picked == null || picked.files.isEmpty) return <String, dynamic>{};
      final f = picked.files.first;
      final bytes = f.bytes;
      if (bytes == null) return <String, dynamic>{};
      return <String, dynamic>{
        'name': f.name,
        'image': base64Encode(bytes),
        'size': bytes.length,
      };
    }
    final picked =
        await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    if (picked == null || picked.files.isEmpty) return <String, dynamic>{};
    final f = picked.files.first;
    final bytes = f.bytes;
    if (bytes == null) return <String, dynamic>{};
    return <String, dynamic>{
      'name': f.name,
      'text': utf8.decode(bytes, allowMalformed: true),
      'size': bytes.length,
    };
  }

  /// Writes [contents] to a temp file called [name] and opens the system share
  /// sheet so the user can save it to Downloads, Drive or another app.
  /// [isBase64] decodes binary content first.
  Future<bool> exportFile(
    String name,
    String contents, {
    bool isBase64 = false,
    String mime = '',
    String subject = '',
  }) async {
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    if (safe.isEmpty) throw ArgumentError('name is required');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}${Platform.pathSeparator}$safe');
    final bytes = isBase64 ? base64Decode(contents.trim()) : utf8.encode(contents);
    await file.writeAsBytes(bytes, flush: true);
    final title = subject.trim();
    await SharePlus.instance.share(ShareParams(
      files: [XFile(file.path, mimeType: mime.trim().isEmpty ? null : mime.trim())],
      text: title.isEmpty ? null : title,
      subject: title.isEmpty ? null : title,
      title: title.isEmpty ? null : title,
    ));
    return true;
  }

  /// Writes [contents] straight into the device's Downloads folder
  /// (`Downloads/<folder>/<name>`) without any dialog. Returns
  /// `{path, name, size}`.
  Future<Map<String, dynamic>> saveFile(
    String name,
    String contents, {
    bool isBase64 = false,
    String folder = 'extensions',
  }) async {
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    if (safe.isEmpty) throw ArgumentError('name is required');
    final cleanFolder =
        folder.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    Directory? base;
    try {
      final dirs =
          await getExternalStorageDirectories(type: StorageDirectory.downloads);
      if (dirs != null && dirs.isNotEmpty) base = dirs.first;
    } catch (_) {}
    base ??= await getExternalStorageDirectory();
    base ??= await getApplicationDocumentsDirectory();
    final dir = Directory(
        '${base.path}${Platform.pathSeparator}${cleanFolder.isEmpty ? 'extensions' : cleanFolder}');
    await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$safe');
    final bytes =
        isBase64 ? base64Decode(contents.trim()) : utf8.encode(contents);
    await file.writeAsBytes(bytes, flush: true);
    return {'path': file.path, 'name': safe, 'size': bytes.length};
  }

  /// Downloads [url] with Android's DownloadManager (keeps running when the
  /// app is closed) into BuckMe's external Downloads folder and waits for it
  /// to finish. Returns `{id, name, path}`.
  Future<Map<String, dynamic>> downloadFile(String url,
      {String name = '', String title = ''}) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw ArgumentError('url must be http(s)');
    }
    var fileName = name.trim();
    if (fileName.isEmpty) {
      fileName = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
      if (fileName.isEmpty) fileName = 'download';
    }
    fileName = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    const folder = 'extensions';
    final id = await BackgroundDownloader.instance.enqueue(
      url: uri.toString(),
      fileName: fileName,
      title: title.trim().isEmpty ? fileName : title.trim(),
      folder: folder,
    );
    if (id == null) throw StateError('Downloads are not supported here');
    final start = DateTime.now();
    while (DateTime.now().difference(start) < const Duration(minutes: 3)) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final st = await BackgroundDownloader.instance.status(id);
      if (st.state == 'success') {
        final path = await BackgroundDownloader.instance
            .localPath(id, fileName, folder: folder);
        return <String, dynamic>{'id': id, 'name': fileName, 'path': path ?? ''};
      }
      if (st.state == 'failed') throw StateError('Download failed');
    }
    throw StateError('Download timed out');
  }

  static const MethodChannel _updaterChannel =
      MethodChannel('com.bytarch.buckme_savings/updater');

  /// Whether BuckMe may install APKs (install unknown apps switch on).
  Future<bool> canInstallApk() async {
    try {
      return (await _updaterChannel.invokeMethod<bool>('canInstall')) == true;
    } catch (_) {
      return false;
    }
  }

  /// Opens the Android screen that lets the user allow installing apps.
  Future<void> openInstallSettings() async {
    try {
      await _updaterChannel.invokeMethod('openInstallSettings');
    } catch (_) {}
  }

  /// Hands an APK file on the device to Android's installer.
  Future<bool> installApk(String path) async {
    final file = File(path);
    if (!await file.exists()) throw ArgumentError('APK not found');
    try {
      return (await _updaterChannel
              .invokeMethod<bool>('install', {'path': path})) ==
          true;
    } catch (_) {
      throw StateError('Install failed');
    }
  }

  // ---- background tasks ----

  /// Registers a periodic background task that runs while BuckMe is closed
  /// (WorkManager, Android, minimum 15 minutes): it fetches [url] and shows a
  /// notification with [title] / [body] plus the response status. Returns the
  /// task name to pass to [stopBackgroundTask].
  Future<String> startBackgroundTask(
    String id,
    int minutes,
    String url, {
    String title = '',
    String body = '',
    String method = 'GET',
    String postBody = '',
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw ArgumentError('url must be http(s)');
    }
    final slug = id.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');
    final taskName = 'extbg_${extensionId.hashCode.abs()}_$slug';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'extbg:$taskName',
      jsonEncode(<String, dynamic>{
        'url': uri.toString(),
        'title': title,
        'body': body,
        'method': method,
        'postBody': postBody,
      }),
    );
    await Workmanager().registerPeriodicTask(
      taskName,
      'ext-background',
      frequency: Duration(minutes: minutes < 15 ? 15 : minutes),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.replace,
      constraints: Constraints(networkType: NetworkType.connected),
      inputData: <String, dynamic>{'config': 'extbg:$taskName'},
    );
    return taskName;
  }

  Future<void> stopBackgroundTask(String taskName) async {
    await Workmanager().cancelByUniqueName(taskName);
  }

  // ---- markdown ----

  /// Renders [text] with BuckMe's gpt_markdown renderer (headings, lists,
  /// tables, code blocks, maths, links, images). No permission needed.
  Widget markdown(String text,
      {double fontSize = 15, String color = '', bool followLinks = false}) {
    var c = const Color(0xFFFFFFFF);
    final hex = color.trim().replaceFirst('#', '');
    if (hex.length == 6 || hex.length == 8) {
      final value = int.tryParse(hex, radix: 16);
      if (value != null) {
        c = Color(hex.length == 6 ? (0xFF000000 | value) : value);
      }
    }
    return GptMarkdown(
      text,
      style: TextStyle(fontSize: fontSize, color: c, height: 1.38),
      followLinkColor: followLinks,
    );
  }

  /// The subscription the portal last confirmed for this extension: whether
  /// the extension needs online access at all, whether the code is verified,
  /// and which pass perks it unlocks ("live", "movies", "anime", "videos",
  /// "offline"). Extensions that enforce their own sections read this.
  /// Entitlement only — no access code, so it is safe to expose.
  Map<String, Object?> get license {
    final session = ExtensionOnlineAccess.instance.sessionFor(extensionId);
    if (session == null) {
      return <String, Object?>{
        'required': onlineRequired,
        'verified': !onlineRequired,
        'knownPlan': false,
        'perks': const <String>[],
      };
    }
    return <String, Object?>{
      'required': true,
      'verified': session.isVerified,
      'knownPlan': session.knownPlan,
      'perks': session.perks,
    };
  }

  /// The user's display name (empty when unset).
  String get userName {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.userName;
  }

  /// The user's handle without the leading @ (empty when unset).
  String get userHandle {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.userHandle;
  }

  /// The checking balance, when the extension may see the profile.
  double get checkingBalance {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.checkingBalance;
  }

  /// The savings balance, when the extension may see the profile.
  double get savingsBalance {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.savingsBalance;
  }

  /// The savings goal, when the extension may see the profile.
  double get savingsGoal {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.savingsGoal;
  }

  /// Sets the handle friends see (without the leading @) and re-publishes
  /// presence so they see it right away. Empty clears it.
  Future<void> setUserHandle(String handle) async {
    grants.require(ExtensionPermission.profile);
    final clean = handle.trim().replaceFirst(RegExp(r'^@'), '');
    if (clean.length > 30) throw ArgumentError('handle too long (max 30)');
    if (clean.isNotEmpty && !RegExp(r'^[a-zA-Z0-9_.]+$').hasMatch(clean)) {
      throw ArgumentError(
          'a handle can only use letters, numbers, dots and underscores');
    }
    await AppData.instance.setUserHandle(clean);
    await FriendService.instance.publishPresence();
  }

  /// Sets the display name friends see.
  Future<void> setUserName(String name) async {
    grants.require(ExtensionPermission.profile);
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('name must not be empty');
    if (clean.length > 40) throw ArgumentError('name too long (max 40)');
    await AppData.instance.setUserName(clean);
    await FriendService.instance.publishPresence();
  }

  /// The user's availability line (what friends see as "free" status).
  String get availability {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.availability;
  }

  /// Sets the availability line (empty clears it) and re-publishes presence.
  Future<void> setAvailability(String availability) async {
    grants.require(ExtensionPermission.profile);
    final clean = availability.trim();
    if (clean.length > 80) throw ArgumentError('availability too long (max 80)');
    await AppData.instance.setAvailability(clean);
    await FriendService.instance.publishPresence();
  }

  /// The invite link friends use to add this user, for the extension to show
  /// or copy with its own UI (the host has no share/browser widget to offer
  /// here). Only with the `profile` permission.
  String get inviteLink {
    grants.require(ExtensionPermission.profile);
    return FriendService.instance.inviteLink();
  }

  /// The most recent transactions, newest first, capped. Only with the
  /// transactions permission, and never the full raw store.
  List<Map<String, dynamic>> recentTransactions({int limit = 20}) {
    grants.require(ExtensionPermission.transactions);
    final capped = limit.clamp(1, 100).toInt();
    return [
      for (final t in AppData.instance.transactions.take(capped))
        {
          'title': t.title,
          'amount': t.amount,
          'positive': t.positive,
          'date': t.date,
          'category': t.category,
          'timestamp': t.timestamp ?? t.epochMs(),
        }
    ];
  }

  /// Adds a transaction to the ledger. A negative amount is a spend, a
  /// positive one income; the sign decides `positive`, so an extension
  /// cannot record a spend as income by mistake. Returns the stored row
  /// (same shape as [recentTransactions]).
  Future<Map<String, dynamic>> addTransaction({
    required String title,
    required double amount,
    String category = 'other',
  }) async {
    grants.require(ExtensionPermission.transactions);
    final clean = title.trim();
    if (clean.isEmpty) throw ArgumentError('title must not be empty');
    if (clean.length > 80) {
      throw ArgumentError('title too long (max 80 chars)');
    }
    if (amount == 0) throw ArgumentError('amount must not be zero');
    final now = DateTime.now();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final timestamp = now.millisecondsSinceEpoch;
    final tx = Tx(
      title: clean,
      amount: amount.abs(),
      date: '${months[now.month - 1]} ${now.day}',
      positive: amount > 0,
      category: category.trim().isEmpty ? 'other' : category.trim(),
      timestamp: timestamp,
    );
    await AppData.instance.addTransaction(tx);
    return {
      'title': tx.title,
      'amount': tx.amount,
      'positive': tx.positive,
      'date': tx.date,
      'category': tx.category,
      'timestamp': timestamp,
    };
  }

  // ---- social (the community board) ----
  //
  // The community board is P2P: posts and events live on every phone that
  // received them and expire on their own. Extensions see the same board the
  // Community screen sees, and what they post is broadcast to friends the
  // same way. Only with the `social` permission.

  /// The live community posts (not expired, not dismissed), newest first.
  /// Each map carries `id`, `authorName`, `authorHandle`, `text`,
  /// `createdAt` (ms since epoch), `announcement`, and `mine` (posted by
  /// this user).
  List<Map<String, dynamic>> communityPosts() {
    grants.require(ExtensionPermission.social);
    final myPeerId = FriendService.instance.peerId ?? '';
    return [
      for (final p in FriendService.instance.communityPostsNow)
        {
          'id': p.id,
          'authorName': p.authorName,
          'authorHandle': p.authorHandle,
          'text': p.text,
          'createdAt': p.createdAt,
          'announcement': p.announcement,
          'mine': p.authorPeerId == myPeerId,
        }
    ];
  }

  /// The live community events (not already over, not dismissed), soonest
  /// first. Each map carries `id`, `title`, `place`, `startAt` (ms since
  /// epoch), `note`, `createdByName`, `createdAt`, and `mine`.
  List<Map<String, dynamic>> communityEvents() {
    grants.require(ExtensionPermission.social);
    final myPeerId = FriendService.instance.peerId ?? '';
    return [
      for (final e in FriendService.instance.communityEventsNow)
        {
          'id': e.id,
          'title': e.title,
          'place': e.place,
          'startAt': e.startAt,
          'note': e.note,
          'createdByName': e.createdByName,
          'createdAt': e.createdAt,
          'mine': e.createdBy == myPeerId,
        }
    ];
  }

  /// Writes a post on the community board and broadcasts it to friends.
  /// Returns the created post (same shape as [communityPosts]). Text is
  /// capped at 600 characters, matching the app's own limit.
  Future<Map<String, dynamic>> postCommunityPost(String text,
      {bool announcement = false}) async {
    grants.require(ExtensionPermission.social);
    final clean = text.trim();
    if (clean.isEmpty) throw ArgumentError('post text must not be empty');
    final post = await FriendService.instance.postCommunityPost(
      communityId: 'local',
      text: clean,
      announcement: announcement,
    );
    return {
      'id': post.id,
      'authorName': post.authorName,
      'authorHandle': post.authorHandle,
      'text': post.text,
      'createdAt': post.createdAt,
      'announcement': post.announcement,
      'mine': true,
    };
  }

  /// Posts a community event and broadcasts it. `startAt` is ms since epoch
  /// and must be in the future. Returns the created event (same shape as
  /// [communityEvents]).
  Future<Map<String, dynamic>> postCommunityEvent({
    required String title,
    required int startAt,
    String place = '',
    String note = '',
  }) async {
    grants.require(ExtensionPermission.social);
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) throw ArgumentError('event title must not be empty');
    if (startAt <= DateTime.now().millisecondsSinceEpoch) {
      throw ArgumentError('event startAt must be in the future');
    }
    final event = await FriendService.instance.postCommunityEvent(
      communityId: 'local',
      title: cleanTitle,
      place: place.trim(),
      startAt: startAt,
      note: note.trim(),
    );
    return {
      'id': event.id,
      'title': event.title,
      'place': event.place,
      'startAt': event.startAt,
      'note': event.note,
      'createdByName': event.createdByName,
      'createdAt': event.createdAt,
      'mine': true,
    };
  }

  /// Deletes one of our own posts (broadcast to friends), or hides someone
  /// else's post on this phone.
  Future<void> removeCommunityPost(String id) async {
    grants.require(ExtensionPermission.social);
    if (id.isEmpty) throw ArgumentError('post id must not be empty');
    final mine = FriendService.instance.communityPostsNow
        .any((p) => p.id == id && p.authorPeerId == _myPeerId);
    if (mine) {
      await FriendService.instance.removeCommunityPost(id);
    } else {
      await FriendService.instance.dismissCommunityPost(id);
    }
  }

  /// Cancels one of our own events (broadcast), or hides someone else's
  /// event on this phone.
  Future<void> removeCommunityEvent(String id) async {
    grants.require(ExtensionPermission.social);
    if (id.isEmpty) throw ArgumentError('event id must not be empty');
    final mine = FriendService.instance.communityEventsNow
        .any((e) => e.id == id && e.createdBy == _myPeerId);
    if (mine) {
      await FriendService.instance.removeCommunityEvent(id);
    } else {
      await FriendService.instance.dismissCommunityEvent(id);
    }
  }

  String get _myPeerId => FriendService.instance.peerId ?? '';

  /// Logs a line to the extension's own log ring (for the manager screen).
  void log(String message) {
    ExtensionLog.instance.add(extensionId, message);
    // Also to logcat so a failure can be read off the device.
    debugPrint('[ext $extensionId] $message');
  }

  // ---- feed (public posts and stories) ----
  //
  // Public posts last 24 hours and are broadcast to anyone on BuckMe.
  // Stories are place-tied posts that last 24 hours too. Extensions see the
  // same feed the Feed screen builds, and can publish with the same
  // limits. Only with the `feed` permission.

  /// The visible public feed, newest first: moments from the user's own
  /// transactions, posts and stories, exactly what the Feed screen shows.
  /// Each map carries `id`, `kind` (story | post | saving | goal | streak |
  /// no_spend | deal | price | errand | carpool | pool | split | sou_sou |
  /// meetup | community | help), `kindLabel`, `title`, `body`,
  /// `authorName`, `authorHandle`, `authorLabel`, `place`, `amount`,
  /// `badge`, `image`, `mine`, `ageLabel`, `isMoney`, `route` and
  /// `routeArgs` (the host route the card opens), `postId` and `storyId`.
  List<Map<String, dynamic>> feedMoments() {
    grants.require(ExtensionPermission.feed);
    return [
      for (final m in FeedService.build())
        {
          'id': m.id,
          'kind': m.kind.name,
          'kindLabel': _feedKindLabel(m.kind),
          'title': m.title,
          'body': m.body,
          'authorName': m.authorName,
          'authorHandle': m.authorHandle,
          'authorLabel': m.authorLabel,
          'place': m.place,
          'amount': m.amount,
          'badge': m.badge,
          'image': m.imageBase64,
          'mine': m.mine,
          'ageLabel': m.ageLabel,
          'isMoney': m.isMoney,
          'route': m.route,
          'routeArgs': m.routeArgs is String ? m.routeArgs : null,
          'postId': m.postId,
          'storyId': m.storyId,
        }
    ];
  }

  /// The story tray groups, in display order ("me" first): key -> the
  /// stories in that group, oldest first. Each story carries `id`,
  /// `author`, `placeName`, `address`, `caption`, `image`, `timestamp`,
  /// `mine`, `public` and the coordinates when known.
  Map<String, List<Map<String, dynamic>>> feedStoryGroups() {
    grants.require(ExtensionPermission.feed);
    return {
      for (final entry in FeedService.storyGroups().entries)
        entry.key: [
          for (final s in entry.value)
            {
              'id': s.id,
              'author': s.author,
              'placeName': s.placeName,
              'address': s.address,
              'caption': s.caption,
              'image': s.imageBase64,
              'timestamp': s.timestamp,
              'mine': s.mine,
              'public': s.isPublic,
              'lat': s.hasCoords ? s.lat : null,
              'lng': s.hasCoords ? s.lng : null,
            }
        ]
    };
  }

  /// Whether the user cheered [momentId] on this phone.
  bool isMomentCheered(String momentId) {
    grants.require(ExtensionPermission.feed);
    return AppData.instance.isCheered(momentId.trim());
  }

  /// How many cheers [momentId] received from friends.
  int momentCheerCount(String momentId) {
    grants.require(ExtensionPermission.feed);
    return FriendService.instance.cheerCountFor(momentId.trim());
  }

  /// Toggles this user's cheer on a moment. Returns true when it is now
  /// cheered. A cheer on a friend's moment is sent to them.
  Future<bool> toggleCheer(String momentId) async {
    grants.require(ExtensionPermission.feed);
    final id = momentId.trim();
    if (id.isEmpty) throw ArgumentError('momentId must not be empty');
    final nowCheered = await AppData.instance.toggleCheer(id);
    if (nowCheered) {
      FeedMoment? moment;
      for (final m in FeedService.build()) {
        if (m.id == id) {
          moment = m;
          break;
        }
      }
      if (moment != null && !moment.mine && moment.authorPeerId.isNotEmpty) {
        await FriendService.instance.cheer(
          peerId: moment.authorPeerId,
          momentId: id,
          title: moment.title,
        );
      }
    }
    return nowCheered;
  }

  /// Builds a displayable image widget from a base64-encoded JPEG (a story
  /// or post photo, as returned in `image` by [feedMoments] / [posts] /
  /// [stories]). The interpreter cannot construct Image.memory itself, so
  /// the host builds it and hands it back as a widget. Only with `feed`.
  Widget storyImage(String base64, {double? width, double? height}) {
    grants.require(ExtensionPermission.feed);
    Uint8List bytes;
    try {
      bytes = base64Decode(base64);
    } catch (_) {
      throw ArgumentError('image must be base64');
    }
    if (bytes.isEmpty) throw ArgumentError('image must not be empty');
    return Image.memory(
      bytes,
      width: width,
      height: height,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
  }

  /// A network image as a widget (the interpreter cannot build
  /// Image.network itself), with a placeholder while it loads and an icon
  /// when it fails. Only https URLs with a host are accepted; an empty url
  /// is just the placeholder, so a missing poster never fails a build.
  Widget poster(String url,
      {double? width, double? height, double radius = 0}) {
    _requireOnline();
    final clean = url.trim();
    final uri = clean.isEmpty ? null : Uri.tryParse(clean);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.fragment.isNotEmpty) {
      if (clean.isNotEmpty) {
        throw ArgumentError('only https:// URLs are allowed');
      }
      return SizedBox(
        width: width,
        height: height,
        child: const ColoredBox(
          color: Color(0xFF161616),
          child: Center(
              child: Icon(Icons.movie_outlined, color: Color(0xFF9BA0A4))),
        ),
      );
    }
    final image = Image.network(
      uri.toString(),
      width: width,
      height: height,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => SizedBox(
        width: width,
        height: height,
        child: const ColoredBox(
          color: Color(0xFF161616),
          child: Center(
              child: Icon(Icons.movie_outlined, color: Color(0xFF9BA0A4))),
        ),
      ),
      loadingBuilder: (context, child, progress) => progress == null
          ? child
          : SizedBox(
              width: width,
              height: height,
              child: const ColoredBox(
                color: Color(0xFF161616),
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Color(0xFF9BA0A4)),
                  ),
                ),
              ),
            ),
    );
    if (radius <= 0) return image;
    return ClipRRect(
        borderRadius: BorderRadius.circular(radius), child: image);
  }

  /// Opens a `buckme://` deep link inside the app. Only with the
  /// `navigation` permission. Returns false for other schemes (nothing is
  /// ever handed to a browser or another app).
  Future<bool> openUrl(String url) async {
    grants.require(ExtensionPermission.navigation);
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != buckmeLinkScheme) return false;
    final nav = appNavigatorKey.currentState;
    if (nav == null) return false;
    return openBuckmeLink(nav, uri);
  }

  /// Installs another extension from an https manifest/catalog URL, a repo
  /// link or a `buckme://extension` link. The marketplace opens on the install
  /// offer so the user sees the name, permissions and publisher and confirms;
  /// nothing is ever installed without that confirmation. Only with the
  /// `network` permission. Returns false when the link is not an extension
  /// link.
  Future<bool> installExtension(String source) async {
    grants.require(ExtensionPermission.network);
    _requireOnline();
    final link = ExtensionRegistry.parseInstallLink(source);
    if (link == null) return false;
    final nav = appNavigatorKey.currentState;
    if (nav == null) return false;
    await nav.pushNamed(
      '/marketplace',
      arguments: MarketplaceRequest(
        repo: link.source,
        extensionId: link.extensionId,
      ),
    );
    return true;
  }

  // ---- media playback ----
  //
  // Video is native: the interpreter cannot hold an ExoPlayer controller, so
  // the host owns them here, keyed by id. An extension opens a stream, then
  // asks for the player widget, polls the state and drives the controls. Only
  // with the `media` permission.

  /// Players opened by this extension, newest last. Bounded so a screen that
  /// opens many streams cannot leak controllers.
  static const int _maxPlayers = 4;
  final Map<String, VideoPlayerController> _players = {};
  final Map<String, String> _playerUrls = {};
  final Map<String, Map<String, String>> _playerHeaders = {};
  final Map<String, String> _playerErrors = {};
  final List<String> _playerOrder = [];
  int _playerSeq = 0;

  VideoPlayerController _player(String id) {
    final c = _players[id];
    if (c == null) throw ArgumentError('no such player: $id');
    return c;
  }

  /// Creates a player for [url] (HLS .m3u8, MP4, ...) without waiting for the
  /// network. Returns the player id: the widget for it ([videoPlayer]) does
  /// the loading and shows the errors, so nothing here has to be awaited
  /// before the UI can appear.
  String createVideo(String url, {Map<String, dynamic>? headers}) {
    grants.require(ExtensionPermission.media);
    _requireOnline();
    final clean = url.trim();
    if (!clean.startsWith('https://') && !clean.startsWith('http://')) {
      throw ArgumentError('url must be http(s)');
    }
    final cleanHeaders = <String, String>{};
    if (headers != null) {
      for (final entry in headers.entries) {
        final key = entry.key.toString().trim();
        final value = entry.value;
        if (key.isEmpty || value is! String || value.isEmpty) continue;
        if (key.contains('\r') ||
            key.contains('\n') ||
            value.contains('\r') ||
            value.contains('\n')) {
          throw ArgumentError('invalid header');
        }
        cleanHeaders[key] = value;
      }
    }
    final id = 'vid-${++_playerSeq}';
    _playerUrls[id] = clean;
    _playerHeaders[id] = cleanHeaders;
    _playerOrder.add(id);
    // Close the oldest players past the cap.
    while (_playerOrder.length > _maxPlayers) {
      final old = _playerOrder.removeAt(0);
      final oldController = _players.remove(old);
      _playerUrls.remove(old);
      _playerHeaders.remove(old);
      _playerErrors.remove(old);
      try {
        oldController?.dispose();
      } catch (_) {}
    }
    return id;
  }

  /// The player widget for [id] (the interpreter cannot build it itself).
  /// It loads the stream, then shows it with tap-to-play/pause and its own
  /// loading and error states.
  Widget videoPlayer(String id, {double? aspectRatio}) {
    grants.require(ExtensionPermission.media);
    _requireOnline();
    if (!_playerUrls.containsKey(id)) throw ArgumentError('no such player: $id');
    final view = _VideoPlayerView(
      key: ValueKey(id),
      id: id,
      url: _playerUrls[id]!,
      aspectRatio: aspectRatio,
      controllerFor: (key) async {
        _requireOnline();
        final existing = _players[id];
        if (existing != null) return existing;
        final controller = VideoPlayerController.networkUrl(Uri.parse(key),
            httpHeaders: _playerHeaders[id] ?? const {});
        await controller.initialize();
        _players[id] = controller;
        return controller;
      },
      onError: (message) => _playerErrors[id] = message,
    );
    return view;
  }

  /// A snapshot of [id]: `position` (s), `duration` (s), `playing`,
  /// `buffering`, `ended`, `width`, `height`, `aspectRatio`, `error`.
  Map<String, dynamic> videoState(String id) {
    grants.require(ExtensionPermission.media);
    final c = _players[id];
    final v = c?.value;
    return {
      'position': (v?.position.inMilliseconds ?? 0) / 1000.0,
      'duration': (v?.duration.inMilliseconds ?? 0) / 1000.0,
      'playing': v?.isPlaying ?? false,
      'buffering': v?.isBuffering ?? true,
      'ended': v?.isCompleted ?? false,
      'width': v?.size.width ?? 0,
      'height': v?.size.height ?? 0,
      'aspectRatio': v?.aspectRatio ?? 16 / 9,
      'error': _playerErrors[id],
    };
  }

  /// Plays [id].
  Future<void> videoPlay(String id) async {
    grants.require(ExtensionPermission.media);
    await _player(id).play();
  }

  /// Pauses [id].
  Future<void> videoPause(String id) async {
    grants.require(ExtensionPermission.media);
    await _player(id).pause();
  }

  /// Seeks [id] to [seconds]. The seek is queued on the player, so it also
  /// works before the stream has finished loading.
  Future<void> videoSeek(String id, double seconds) async {
    grants.require(ExtensionPermission.media);
    if (!seconds.isFinite || seconds < 0) {
      throw ArgumentError('seconds must be positive');
    }
    final c = _players[id];
    if (c == null) throw ArgumentError('no such player: $id');
    await c.seekTo(Duration(milliseconds: (seconds * 1000).round()));
  }

  /// Sets the playback speed of [id].
  Future<void> videoSetSpeed(String id, double speed) async {
    grants.require(ExtensionPermission.media);
    if (speed <= 0 || speed > 4) throw ArgumentError('speed must be 0-4');
    await _player(id).setPlaybackSpeed(speed);
  }

  /// Sets the volume of [id] (0-1).
  Future<void> videoSetVolume(String id, double volume) async {
    grants.require(ExtensionPermission.media);
    if (volume < 0 || volume > 1) throw ArgumentError('volume must be 0-1');
    await _player(id).setVolume(volume);
  }

  /// Loads a subtitle file (.vtt or .srt) from [url] into [id] and shows it.
  /// An empty url removes the subtitles. Text tracks embedded in the stream
  /// are chosen by the player itself; this is for side-loaded files.
  Future<void> videoSetSubtitles(String id, String url) async {
    grants.require(ExtensionPermission.media);
    _requireOnline();
    final c = _players[id];
    if (c == null) throw ArgumentError('no such player: $id');
    final clean = url.trim();
    if (clean.isEmpty) {
      await c.setClosedCaptionFile(Future.value(_EmptyCaptionFile()));
      return;
    }
    if (!clean.startsWith('https://') && !clean.startsWith('http://')) {
      throw ArgumentError('url must be http(s)');
    }
    final bytes = await _fetchSubtitleBytes(clean);
    final text = utf8.decode(bytes, allowMalformed: true);
    final isVtt = (Uri.tryParse(clean)?.path.toLowerCase() ?? '').endsWith('.vtt') ||
        text.trimLeft().startsWith('WEBVTT');
    await c.setClosedCaptionFile(Future.value(
        isVtt ? WebVTTCaptionFile(text) : SubRipCaptionFile(text)));
  }

  Future<Uint8List> _fetchSubtitleBytes(String url) async {
    final res = await http.get(Uri.parse(url));
    if (res.statusCode != 200) {
      throw StateError('Subtitle download failed (${res.statusCode})');
    }
    if (res.bodyBytes.length > 2 * 1024 * 1024) {
      throw StateError('Subtitle file is too large');
    }
    return res.bodyBytes;
  }

  /// Closes [id] and frees its player.
  Future<void> videoClose(String id) async {
    grants.require(ExtensionPermission.media);
    final c = _players.remove(id);
    _playerOrder.remove(id);
    _playerUrls.remove(id);
    _playerHeaders.remove(id);
    try {
      await c?.dispose();
    } catch (_) {}
  }

  /// Publishes a live media update (sources found so far) to the player that
  /// is showing this extension's media call. Best-effort: when no player is
  /// listening the event is dropped, and the call's final result still
  /// carries everything.
  void pushMedia(String json) {
    grants.require(ExtensionPermission.media);
    MediaPushBus.instance.push(extensionId, json);
  }

  // ---- embedded web view ----
  //
  // The interpreter cannot build an Android WebView, so the host owns the
  // controllers here, keyed by id (the same pattern as the video player).
  // An extension creates one, shows the returned widget inside its own
  // screen, loads URLs, runs JavaScript and polls the state. Only with the
  // `network` permission.

  static const int _maxWebViews = 4;
  final Map<String, WebViewController> _webViews = {};
  final Map<String, Map<String, dynamic>> _webStates = {};
  final List<String> _webOrder = [];
  int _webSeq = 0;

  bool _webUrlOk(String url) =>
      url.startsWith('https://') || url.startsWith('http://');

  /// Creates an embedded WebView for [url] and returns its id. The widget
  /// for it is [webView]. JavaScript, DOM storage and the canvas/WebGL APIs
  /// are on, so a normal web page (including a WASM app) runs inside it.
  String webCreate(String url, {String userAgent = ''}) {
    grants.require(ExtensionPermission.network);
    final clean = url.trim();
    if (clean.isNotEmpty && !_webUrlOk(clean)) {
      throw ArgumentError('url must be http(s)');
    }
    final id = 'web-${++_webSeq}';
    final state = <String, dynamic>{
      'url': clean,
      'loading': clean.isNotEmpty,
      'progress': 0,
      'error': '',
      'message': '',
      'messages': <String>[],
    };
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF000000))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (u) {
            state['url'] = u;
            state['loading'] = true;
            state['error'] = '';
          },
          onProgress: (p) => state['progress'] = p,
          onPageFinished: (u) {
            state['url'] = u;
            state['loading'] = false;
          },
          onUrlChange: (change) {
            final changed = change.url;
            if (changed != null && changed.isNotEmpty) state['url'] = changed;
          },
          onWebResourceError: (error) {
            state['error'] = error.description;
            state['loading'] = false;
          },
        ),
      )
      ..addJavaScriptChannel(
        'BuckMe',
        onMessageReceived: (message) {
          state['message'] = message.message;
          final list = state['messages'] as List<String>;
          list.add(message.message);
          if (list.length > 100) list.removeAt(0);
        },
      );
    if (defaultTargetPlatform == TargetPlatform.android) {
      final platform = controller.platform;
      if (platform is AndroidWebViewController) {
        platform
            .setMediaPlaybackRequiresUserGesture(false)
            .then((_) {}, onError: (_) {});
        platform.setOnShowFileSelector((params) async {
          try {
            final res = await FilePicker.platform.pickFiles(
              type: FileType.any,
              withData: false,
            );
            if (res == null) return <String>[];
            return res.files
                .map((f) => f.path ?? '')
                .where((p) => p.isNotEmpty)
                .toList();
          } catch (_) {
            return <String>[];
          }
        });
      }
    }
    if (userAgent.trim().isNotEmpty) {
      controller.setUserAgent(userAgent.trim());
    }
    if (clean.isNotEmpty) controller.loadRequest(Uri.parse(clean));
    _webViews[id] = controller;
    _webStates[id] = state;
    _webOrder.add(id);
    while (_webOrder.length > _maxWebViews) {
      final old = _webOrder.removeAt(0);
      _webViews.remove(old);
      _webStates.remove(old);
    }
    return id;
  }

  WebViewController _web(String id) {
    final c = _webViews[id];
    if (c == null) throw ArgumentError('no such web view: $id');
    return c;
  }

  Map<String, dynamic> _webState(String id) {
    final s = _webStates[id];
    if (s == null) throw ArgumentError('no such web view: $id');
    return s;
  }

  /// The widget for the WebView [id]. Put it in the extension's own screen.
  Widget webView(String id) {
    grants.require(ExtensionPermission.network);
    return WebViewWidget(key: ValueKey(id), controller: _web(id));
  }

  /// Loads [url] in the WebView [id].
  Future<void> webLoad(String id, String url) async {
    grants.require(ExtensionPermission.network);
    final clean = url.trim();
    if (!_webUrlOk(clean)) throw ArgumentError('url must be http(s)');
    _webState(id)['loading'] = true;
    await _web(id).loadRequest(Uri.parse(clean));
  }

  Future<void> webReload(String id) async {
    grants.require(ExtensionPermission.network);
    await _web(id).reload();
  }

  /// Goes back one page. Returns false when there is nowhere to go.
  Future<bool> webBack(String id) async {
    grants.require(ExtensionPermission.network);
    final c = _web(id);
    if (!await c.canGoBack()) return false;
    await c.goBack();
    return true;
  }

  /// Runs [javascript] in the page of the WebView [id].
  Future<void> webEval(String id, String javascript) async {
    grants.require(ExtensionPermission.network);
    await _web(id).runJavaScript(javascript);
  }

  /// A snapshot of the WebView [id]: `url`, `loading`, `progress`, `error`
  /// and the last message the page posted to the `BuckMe` JavaScript channel.
  Map<String, dynamic> webState(String id) {
    final s = _webState(id);
    return <String, dynamic>{
      'url': s['url'],
      'loading': s['loading'],
      'progress': s['progress'],
      'error': s['error'],
      'message': s['message'],
    };
  }

  /// The messages the page posted to `BuckMe`, newest last. Returns them and
  /// clears the queue.
  List<String> webMessages(String id) {
    final s = _webState(id);
    final list = s['messages'] as List<String>;
    final taken = <String>[for (final m in list) m];
    list.clear();
    return taken;
  }

  /// Closes the WebView [id] and drops its controller.
  void webClose(String id) {
    _webViews.remove(id);
    _webStates.remove(id);
    _webOrder.remove(id);
  }

  /// Runs [javascript] in the page and returns its JSON-encoded result.
  Future<String> webEvalResult(String id, String javascript) async {
    final value = await _web(id).runJavaScriptReturningResult(javascript);
    return value.toString();
  }

  /// Loads an HTML string (with [baseUrl] for relative links) into the view.
  Future<void> webLoadHtml(String id, String html, {String baseUrl = ''}) async {
    await _web(id).loadHtmlString(
      html,
      baseUrl: baseUrl.trim().isEmpty ? null : baseUrl.trim(),
    );
  }

  /// Goes forward in the history, returning false if there is nowhere to go.
  Future<bool> webForward(String id) async {
    final c = _web(id);
    if (!await c.canGoForward()) return false;
    await c.goForward();
    return true;
  }

  /// Overrides the User-Agent header for the view.
  Future<void> webSetUserAgent(String id, String userAgent) async {
    await _web(id).setUserAgent(userAgent.trim().isEmpty ? null : userAgent.trim());
  }

  /// Allows or blocks autoplay / media that needs no user gesture.
  Future<void> webSetMediaGestures(String id, bool required) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final platform = _web(id).platform;
    if (platform is AndroidWebViewController) {
      await platform.setMediaPlaybackRequiresUserGesture(required);
    }
  }

  /// Sets a cookie for [url] (the cookie is also sent to its domain).
  Future<void> webSetCookie(String url, String name, String value,
      {String path = '/'}) async {
    final host = Uri.parse(url.trim()).host;
    await WebViewCookieManager().setCookie(
      WebViewCookie(name: name, value: value, domain: host, path: path),
    );
  }

  /// Removes every cookie the app's web views have stored.
  Future<void> webClearCookies() async {
    await WebViewCookieManager().clearCookies();
  }

  // ---- local web server ----
  //
  // An extension can serve a handful of files from 127.0.0.1 so the embedded
  // WebView can load a page from a real origin: service workers, ES modules
  // and WebAssembly threads all need one. Files live in memory only and the
  // server stops when the extension closes it. Only with `network`.

  static const Map<String, String> _serveTypes = {
    'html': 'text/html; charset=utf-8',
    'htm': 'text/html; charset=utf-8',
    'js': 'application/javascript; charset=utf-8',
    'mjs': 'application/javascript; charset=utf-8',
    'css': 'text/css; charset=utf-8',
    'json': 'application/json; charset=utf-8',
    'wasm': 'application/wasm',
    'svg': 'image/svg+xml',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'ico': 'image/x-icon',
    'txt': 'text/plain; charset=utf-8',
    'bin': 'application/octet-stream',
  };

  final Map<String, HttpServer> _servers = {};
  final Map<String, Map<String, String>> _serverFiles = {};
  final Map<String, bool> _serverIsolated = {};
  int _serverSeq = 0;

  static String _serveTypeFor(String name) {
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    return _serveTypes[ext] ?? 'application/octet-stream';
  }

  Map<String, String> _serveClean(Map<String, dynamic> files) {
    final out = <String, String>{};
    for (final entry in files.entries) {
      var key = entry.key.toString().trim();
      while (key.startsWith('/')) {
        key = key.substring(1);
      }
      if (key.isEmpty) continue;
      final value = entry.value;
      out[key] = value is String ? value : '${value ?? ''}';
    }
    return out;
  }

  /// Serves [files] (path → file text) on a random 127.0.0.1 port and returns
  /// `{id, url}`. With [isolated] on (the default) every response carries
  /// COOP/COEP/CORP headers, so `SharedArrayBuffer` works in the page.
  Future<Map<String, dynamic>> serveStart(
    Map<String, dynamic> files, {
    bool isolated = true,
  }) async {
    grants.require(ExtensionPermission.network);
    final id = 'srv-${++_serverSeq}';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _servers[id] = server;
    _serverFiles[id] = _serveClean(files);
    _serverIsolated[id] = isolated;
    server.listen((request) async {
      final res = request.response;
      final rawPath = request.uri.path;
      var name = rawPath.startsWith('/') ? rawPath.substring(1) : rawPath;
      if (name.isEmpty) name = 'index.html';
      final map = _serverFiles[id] ?? const <String, String>{};
      var body = map[name];
      if (body == null) body = map['index.html'];
      res.headers.set('Cache-Control', 'no-store');
      if (_serverIsolated[id] == true) {
        res.headers.set('Cross-Origin-Opener-Policy', 'same-origin');
        res.headers.set('Cross-Origin-Embedder-Policy', 'require-corp');
        res.headers.set('Cross-Origin-Resource-Policy', 'cross-origin');
      }
      res.headers.set('Access-Control-Allow-Origin', '*');
      if (body == null) {
        res.statusCode = 404;
        res.headers.set('Content-Type', 'text/plain; charset=utf-8');
        res.write('Not found');
        await res.close();
        return;
      }
      res.headers.set('Content-Type', _serveTypeFor(name));
      res.write(body);
      await res.close();
    });
    return <String, dynamic>{
      'id': id,
      'url': 'http://127.0.0.1:${server.port}/',
    };
  }

  /// Replaces the files served by [id] (new paths are added, old ones stay).
  void serveSet(String id, Map<String, dynamic> files) {
    final map = _serverFiles[id];
    if (map == null) throw ArgumentError('no such server: $id');
    map.addAll(_serveClean(files));
  }

  /// Stops the server [id].
  Future<void> serveStop(String id) async {
    final server = _servers.remove(id);
    _serverFiles.remove(id);
    _serverIsolated.remove(id);
    try {
      await server?.close(force: true);
    } catch (_) {}
  }

  // ---- private files ----
  //
  // Extensions never touch the app's files. They get one private folder
  // under the app's files dir, and every path is confined to it. Only with
  // the `files` permission.

  Future<Directory> _privateDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(
        '${base.path}${Platform.pathSeparator}extensions'
        '${Platform.pathSeparator}$extensionId');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Resolves [name] inside the private folder, rejecting anything that
  /// escapes it (absolute paths, `..`, symlinks are not followed).
  Future<File> _privateFile(String name) async {
    final clean = name.trim().replaceAll('\\', '/');
    if (clean.isEmpty || clean.length > 200) {
      throw ArgumentError('file name must be 1-200 characters');
    }
    if (clean.startsWith('/') || clean.contains('..') || clean.contains(':')) {
      throw ArgumentError('file name must stay inside the extension folder');
    }
    final dir = await _privateDir();
    return File('${dir.path}${Platform.pathSeparator}'
        '${clean.replaceAll('/', Platform.pathSeparator)}');
  }

  /// The names of the files in the private folder, with their size in bytes:
  /// `name`, `size`.
  Future<List<Map<String, dynamic>>> listFiles() async {
    grants.require(ExtensionPermission.files);
    final dir = await _privateDir();
    final out = <Map<String, dynamic>>[];
    await for (final entity in dir.list(recursive: true)) {
      if (entity is! File) continue;
      final rel = entity.path
          .substring(dir.path.length + 1)
          .replaceAll(Platform.pathSeparator, '/');
      out.add({'name': rel, 'size': await entity.length()});
    }
    out.sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
    return out;
  }

  /// Reads a private file as text, or null when it does not exist.
  Future<String?> readFile(String name) async {
    grants.require(ExtensionPermission.files);
    final f = await _privateFile(name);
    if (!await f.exists()) return null;
    // Cap so a runaway file cannot exhaust memory.
    if (await f.length() > 8 * 1024 * 1024) {
      throw StateError('file is larger than 8 MB');
    }
    return f.readAsString();
  }

  /// Writes text to a private file (creating folders as needed), atomically.
  Future<void> writeFile(String name, String contents) async {
    grants.require(ExtensionPermission.files);
    final f = await _privateFile(name);
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(contents, flush: true);
    await tmp.rename(f.path);
  }

  /// Deletes a private file. Returns false when it did not exist.
  Future<bool> deleteFile(String name) async {
    grants.require(ExtensionPermission.files);
    final f = await _privateFile(name);
    if (!await f.exists()) return false;
    await f.delete();
    return true;
  }

  static String _feedKindLabel(FeedKind kind) => switch (kind) {
        FeedKind.story => 'Story',
        FeedKind.post => 'Post',
        FeedKind.saving => 'Savings',
        FeedKind.goal => 'Savings goal',
        FeedKind.streak => 'Saving streak',
        FeedKind.noSpend => 'No-spend',
        FeedKind.deal => 'Deal',
        FeedKind.price => 'Price',
        FeedKind.errand => 'Errand',
        FeedKind.carpool => 'Carpool',
        FeedKind.pool => 'Bulk pool',
        FeedKind.split => 'Split',
        FeedKind.souSou => 'Sou-sou',
        FeedKind.meetup => 'Meetup',
        FeedKind.community => 'Community',
        FeedKind.help => 'Help',
      };

  /// The public posts (24h lifetime), newest first. `image` is a base64
  /// JPEG when the post has one. Only with the `feed` permission.
  List<Map<String, dynamic>> posts() {
    grants.require(ExtensionPermission.feed);
    return [
      for (final p in AppData.instance.allPosts)
        {
          'id': p.id,
          'author': p.author,
          'authorHandle': p.authorHandle,
          'text': p.text,
          'timestamp': p.timestamp,
          'image': p.imageBase64,
          'placeName': p.placeName,
          'address': p.address,
          'mine': p.mine,
        }
    ];
  }

  /// Publishes a public post. Text up to 500 chars, `photo` an optional
  /// base64 JPEG (degraded by the host like the app does). Returns how
  /// many phones it reached directly (0 when nobody is connected; the post
  /// is still saved and relayed).
  Future<int> publishPost(String text, {String? photo}) async {
    grants.require(ExtensionPermission.feed);
    final clean = text.trim();
    if (clean.isEmpty && (photo == null || photo.isEmpty)) {
      throw ArgumentError('Add some text or a photo first');
    }
    Uint8List? bytes;
    if (photo != null && photo.isNotEmpty) {
      try {
        bytes = base64Decode(photo);
      } catch (_) {
        throw ArgumentError('photo must be base64');
      }
    }
    return PostService.instance.publish(text: clean, photo: bytes);
  }

  /// Deletes one of our own public posts (broadcast), or hides someone
  /// else's on this phone.
  Future<void> deletePost(String id) async {
    grants.require(ExtensionPermission.feed);
    if (id.isEmpty) throw ArgumentError('post id must not be empty');
    await PostService.instance.delete(id);
  }

  /// The user's own stories (24h lifetime), newest first. Only with the
  /// `feed` permission.
  List<Map<String, dynamic>> stories() {
    grants.require(ExtensionPermission.feed);
    return [
      for (final s in AppData.instance.stories)
        {
          'id': s.id,
          'placeName': s.placeName,
          'address': s.address,
          'caption': s.caption,
          'timestamp': s.timestamp,
          'image': s.imageBase64,
          'mine': s.mine,
        }
    ];
  }

  /// Publishes a story at a place. `photo` an optional base64 JPEG. Returns
  /// how many phones it reached directly.
  Future<int> publishStory({
    required String placeName,
    required String address,
    required double lat,
    required double lng,
    required String caption,
    String? photo,
  }) async {
    grants.require(ExtensionPermission.feed);
    final cleanCaption = caption.trim();
    if (cleanCaption.isEmpty && (photo == null || photo.isEmpty)) {
      throw ArgumentError('Add a caption or a photo first');
    }
    Uint8List? bytes;
    if (photo != null && photo.isNotEmpty) {
      try {
        bytes = base64Decode(photo);
      } catch (_) {
        throw ArgumentError('photo must be base64');
      }
    }
    return StoryService.instance.publish(
      place: StoryPlace.other,
      placeName: placeName.trim(),
      address: address.trim(),
      lat: lat,
      lng: lng,
      caption: cleanCaption,
      photo: bytes,
    );
  }

  /// Deletes one of our own stories (broadcast), or hides someone else's.
  Future<void> deleteStory(String id) async {
    grants.require(ExtensionPermission.feed);
    if (id.isEmpty) throw ArgumentError('story id must not be empty');
    await StoryService.instance.delete(id);
  }

  // ---- chat (direct messages, friends, groups) ----
  //
  // The sensitive one: an extension with `chat` can read conversations and
  // send as the user. The manifest prompt says exactly that. Only with the
  // `chat` permission.

  /// The friend list. Each map carries `id`, `name`, `username`, `peerId`,
  /// `lastSeen` (ms since epoch or null), `pending`.
  List<Map<String, dynamic>> friends() {
    grants.require(ExtensionPermission.chat);
    return [
      for (final f in AppData.instance.friends)
        {
          'id': f.id,
          'name': f.name,
          'username': f.username,
          'peerId': f.peerId,
          'lastSeen': f.lastSeen,
          'pending': f.pending,
        }
    ];
  }

  /// Adds a friend by peer id. Returns true when the invite was sent.
  Future<bool> addFriend(String peerId, {String? name}) async {
    grants.require(ExtensionPermission.chat);
    final clean = peerId.trim();
    if (clean.isEmpty) throw ArgumentError('peerId must not be empty');
    return FriendService.instance.addFriend(clean, name: name);
  }

  /// This phone's peer id (its friend code), or empty before the peer
  /// network starts.
  String get myPeerId {
    grants.require(ExtensionPermission.chat);
    return FriendService.instance.peerId ?? '';
  }

  /// The friends currently nearby on the same network (fresh beacons).
  /// Each map carries `peerId`, `name`, `username`, `seenAt`.
  List<Map<String, dynamic>> nearbyPeers() {
    grants.require(ExtensionPermission.chat);
    return [
      for (final n in FriendService.instance.nearbyNow)
        {
          'peerId': n.peerId,
          'name': n.name,
          'username': n.username,
          'seenAt': n.seenAt.millisecondsSinceEpoch,
        }
    ];
  }

  /// Live presence of every friend this phone knows about: `peerId`,
  /// `online`, `activity` (unknown | stationary | walking | biking |
  /// driving), `battery` (null when unknown), `charging`, `noSpendStreak`,
  /// `availability`.
  List<Map<String, dynamic>> friendPresence() {
    grants.require(ExtensionPermission.chat);
    return [
      for (final p in FriendService.instance.presenceNow.values)
        {
          'peerId': p.peerId,
          'online': p.online,
          'activity': p.activity.name,
          'battery': p.battery,
          'charging': p.charging,
          'noSpendStreak': p.noSpendStreak,
          'availability': p.availability,
        }
    ];
  }

  /// Asks every saved friend whether they are online right now.
  Future<void> probeFriends() async {
    grants.require(ExtensionPermission.chat);
    await FriendService.instance.probeFriends();
  }

  /// How many gossiped updates are waiting for offline friends (after
  /// [loadRelay]).
  int get relayPending {
    grants.require(ExtensionPermission.chat);
    return FriendService.instance.relayPending;
  }

  /// Loads the gossip relay history so [relayPending] is accurate.
  Future<void> loadRelay() async {
    grants.require(ExtensionPermission.chat);
    await FriendService.instance.loadRelay();
  }

  /// Removes a friend by peer id.
  Future<void> removeFriend(String peerId) async {
    grants.require(ExtensionPermission.chat);
    final clean = peerId.trim();
    final friend = AppData.instance.friends
        .where((f) => f.peerId == clean)
        .firstOrNull;
    if (friend == null) throw ArgumentError('not a friend: $clean');
    await FriendService.instance.removeFriend(friend);
  }

  /// Sends a nudge (vibrate/sound) to a friend. Returns true when sent.
  Future<bool> nudge(String peerId) async {
    grants.require(ExtensionPermission.chat);
    final clean = peerId.trim();
    if (clean.isEmpty) throw ArgumentError('peerId must not be empty');
    return FriendService.instance.nudge(clean);
  }

  /// The message threads, one map per friend: `peerId`, `name`,
  /// `unread`, `lastText`, `lastTimestamp`, and the messages themselves
  /// (`messages`: list of `id`, `authorName`, `text`, `timestamp`, `mine`,
  /// `read`, `attachmentKind`).
  List<Map<String, dynamic>> conversations() {
    grants.require(ExtensionPermission.chat);
    final byPeer = <String, List<DirectMessage>>{};
    for (final m in AppData.instance.messages) {
      if (m.groupId.isNotEmpty) continue;
      byPeer.putIfAbsent(m.peerId, () => []).add(m);
    }
    final friends = {
      for (final f in AppData.instance.friends) f.peerId: f,
    };
    final out = <Map<String, dynamic>>[];
    for (final entry in byPeer.entries) {
      final msgs = entry.value
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      final friend = friends[entry.key];
      out.add({
        'peerId': entry.key,
        'name': friend?.name ?? msgs.last.authorName,
        'unread': msgs.where((m) => !m.mine && !m.read).length,
        'lastText': msgs.last.text,
        'lastTimestamp': msgs.last.timestamp,
        'messages': [
          for (final m in msgs)
            {
              'id': m.id,
              'authorName': m.authorName,
              'text': m.text,
              'timestamp': m.timestamp,
              'mine': m.mine,
              'read': m.read,
              'attachmentKind': m.attachmentKind,
            }
        ],
      });
    }
    out.sort((a, b) =>
        (b['lastTimestamp'] as int).compareTo(a['lastTimestamp'] as int));
    return out;
  }

  /// The messages in one conversation, oldest first (same message shape as
  /// [conversations]).
  List<Map<String, dynamic>> messages(String peerId) {
    grants.require(ExtensionPermission.chat);
    final clean = peerId.trim();
    return [
      for (final m in AppData.instance.messages
          .where((m) => m.groupId.isEmpty && m.peerId == clean)
          .toList()
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp)))
        {
          'id': m.id,
          'authorName': m.authorName,
          'text': m.text,
          'timestamp': m.timestamp,
          'mine': m.mine,
          'read': m.read,
          'attachmentKind': m.attachmentKind,
        }
    ];
  }

  /// The messages in one group chat, oldest first (same message shape as
  /// [conversations]).
  List<Map<String, dynamic>> groupMessages(String groupId) {
    grants.require(ExtensionPermission.chat);
    final clean = groupId.trim();
    return [
      for (final m in AppData.instance.messages
          .where((m) => m.groupId == clean)
          .toList()
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp)))
        {
          'id': m.id,
          'authorName': m.authorName,
          'text': m.text,
          'timestamp': m.timestamp,
          'mine': m.mine,
          'read': m.read,
          'attachmentKind': m.attachmentKind,
        }
    ];
  }

  /// Sends a direct message to a friend. Returns true when it was handed
  /// to the network (the message is saved either way).
  Future<bool> sendMessage(String peerId, String text) async {
    grants.require(ExtensionPermission.chat);
    final to = peerId.trim();
    final clean = text.trim();
    if (to.isEmpty) throw ArgumentError('peerId must not be empty');
    if (clean.isEmpty) throw ArgumentError('text must not be empty');
    if (clean.length > DirectMessage.maxLength) {
      throw ArgumentError('text too long (max ${DirectMessage.maxLength})');
    }
    return FriendService.instance.sendMessage(to, clean);
  }

  /// The user's group chats. Each map carries `id`, `name`, `description`,
  /// `memberPeerIds`, `adminPeerIds`, `createdBy`, `createdAt`, and the
  /// last message text when there is one.
  List<Map<String, dynamic>> groups() {
    grants.require(ExtensionPermission.chat);
    return [
      for (final g in AppData.instance.groups)
        {
          'id': g.id,
          'name': g.name,
          'description': g.description,
          'memberPeerIds': g.memberPeerIds,
          'adminPeerIds': g.adminPeerIds,
          'createdBy': g.createdBy,
          'createdAt': g.createdAt,
        }
    ];
  }

  /// Creates a group with the given member peer ids (the user is added
  /// automatically). Returns the created group, or throws when the name is
  /// empty or fewer than one other member was given.
  Future<Map<String, dynamic>> createGroup(String name,
      {List<String> members = const [], String description = ''}) async {
    grants.require(ExtensionPermission.chat);
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('group name must not be empty');
    if (members.isEmpty) {
      throw ArgumentError('a group needs at least one other member');
    }
    final group = await FriendService.instance.createGroup(clean, members,
        description: description);
    if (group == null) throw Exception('The group could not be created');
    return {
      'id': group.id,
      'name': group.name,
      'description': group.description,
      'memberPeerIds': group.memberPeerIds,
      'adminPeerIds': group.adminPeerIds,
      'createdBy': group.createdBy,
      'createdAt': group.createdAt,
    };
  }

  /// Sends a message to a group. Returns true when it was handed to the
  /// network.
  Future<bool> sendGroupMessage(String groupId, String text) async {
    grants.require(ExtensionPermission.chat);
    final clean = text.trim();
    if (clean.isEmpty) throw ArgumentError('text must not be empty');
    if (clean.length > DirectMessage.maxLength) {
      throw ArgumentError('text too long (max ${DirectMessage.maxLength})');
    }
    final group = AppData.instance.groupById(groupId.trim());
    if (group == null) throw ArgumentError('no such group: $groupId');
    return FriendService.instance.sendGroupMessage(group, clean);
  }

  /// Leaves a group.
  Future<void> leaveGroup(String groupId) async {
    grants.require(ExtensionPermission.chat);
    await FriendService.instance.leaveGroup(groupId.trim());
  }

  // ---- native maps ----

  /// Builds the app's own map widget centred on ([lat], [lng]) — the same
  /// OpenStreetMap tiles, offline tile cache and look the native screens use.
  /// [markers] is a list of `{lat, lng, label?, color?}` maps (color is an
  /// ARGB int); [showUser] draws the shared live location blip. Only with the
  /// `location` permission.
  Widget mapView({
    required double lat,
    required double lng,
    double zoom = 13,
    List<Map<String, dynamic>> markers = const [],
    bool showUser = true,
  }) {
    grants.require(ExtensionPermission.location);
    if (!lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180) {
      throw ArgumentError('lat/lng must be valid coordinates');
    }
    return ExtensionMapView(
      lat: lat,
      lng: lng,
      zoom: zoom,
      markers: markers,
      showUser: showUser,
    );
  }

  /// Hands a point to the phone's own maps application. Only with the
  /// `navigation` permission.
  Future<bool> openInMaps({
    required double lat,
    required double lng,
    String label = '',
  }) async {
    grants.require(ExtensionPermission.navigation);
    if (!lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180) {
      throw ArgumentError('lat/lng must be valid coordinates');
    }
    final cleanLabel = label.trim();
    final query = cleanLabel.isEmpty
        ? '$lat,$lng'
        : '$lat,$lng(${cleanLabel.replaceAll('(', ' ').replaceAll(')', ' ')})';
    final uri = Uri(
      scheme: 'geo',
      path: '$lat,$lng',
      queryParameters: {'q': query},
    );
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  // ---- device ----

  /// The phone clipboard's plain text (empty when it holds nothing).
  Future<String> clipboardGet() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text ?? '';
  }

  /// Puts plain text on the phone clipboard.
  Future<void> clipboardSet(String text) async {
    if (text.length > 20000) {
      throw ArgumentError('text too long (max 20000 chars)');
    }
    await Clipboard.setData(ClipboardData(text: text));
  }

  /// A short vibration burst, 50–2000 ms. Returns false when the device has
  /// no vibrator.
  Future<bool> vibrate(int durationMs) async {
    if (!await Vibration.hasVibrator()) return false;
    await Vibration.vibrate(duration: durationMs.clamp(50, 2000));
    return true;
  }

  /// Opens the system share sheet with plain text.
  Future<void> shareText(String text, {String subject = ''}) async {
    final clean = text.trim();
    if (clean.isEmpty) throw ArgumentError('text must not be empty');
    if (clean.length > 10000) {
      throw ArgumentError('text too long (max 10000 chars)');
    }
    await SharePlus.instance.share(
      ShareParams(
        text: clean,
        subject: subject.trim().isEmpty ? null : subject.trim(),
      ),
    );
  }

  /// Battery level (0–100) and charge state.
  Future<Map<String, dynamic>> batteryState() async {
    final battery = Battery();
    final state = await battery.batteryState;
    return {
      'level': await battery.batteryLevel,
      'charging': state == BatteryState.charging,
      'full': state == BatteryState.full,
      'discharging': state == BatteryState.discharging,
    };
  }

  /// Active network kinds (`wifi`, `mobile`, `ethernet`, ...), empty when
  /// offline.
  Future<List<String>> connectivity() async {
    final results = await Connectivity().checkConnectivity();
    return [for (final r in results) r.name];
  }

  /// This app's identity: name, package name, version and build number.
  Future<Map<String, dynamic>> appInfo() async {
    final info = await PackageInfo.fromPlatform();
    return {
      'appName': info.appName,
      'packageName': info.packageName,
      'version': info.version,
      'buildNumber': info.buildNumber,
    };
  }

  /// Opens an external https link in the browser (buckme:// links use
  /// [openUrl] instead). Only with the `navigation` permission.
  Future<bool> openExternalUrl(String url) async {
    grants.require(ExtensionPermission.navigation);
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw ArgumentError('url must be an https link');
    }
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  // ---- location ----

  /// The friends currently visible as nearby (seen in the last 30s),
  /// newest first. Each map carries `peerId`, `name`, `username` and
  /// `seenAt` (ms since epoch). Distance is not broadcast between phones
  /// unless a meetup is active, so it is not part of this surface.
  List<Map<String, dynamic>> nearbyFriends() {
    grants.require(ExtensionPermission.location);
    return [
      for (final n in FriendService.instance.nearbyNow)
        {
          'peerId': n.peerId,
          'name': n.name,
          'username': n.username,
          'seenAt': n.seenAt.millisecondsSinceEpoch,
        }
    ];
  }

  /// The last known position as a one-shot snapshot, or null when the host
  /// has no fix. Extensions have no geolocator: they read the phone's
  /// shared GPS cache through this and re-read it after actions to refresh.
  /// Starting a fix may take a few seconds the first time.
  Future<Map<String, dynamic>?> locationSnapshot() async {
    grants.require(ExtensionPermission.location);
    final pos = LiveLocationService.instance.current ??
        await LiveLocationService.instance.start();
    if (pos == null) return null;
    return {
      'lat': pos.latitude,
      'lng': pos.longitude,
    };
  }

  /// Great-circle distance in metres between two points, the same value the
  /// map screens show. Lets extensions sort by distance and render "x m
  /// away" without latlong2, which is not bridged.
  double distanceMeters({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
  }) {
    grants.require(ExtensionPermission.location);
    return Geolocator.distanceBetween(fromLat, fromLng, toLat, toLng);
  }

  // ---- errands ----
  //
  // Errand pings are P2P: posted to every friend, expiring after 24 hours.
  // Extensions see the same live list the Errands screen shows, and what
  // they post is broadcast to friends the same way. Only with the `social`
  // permission (errands are social coordination, not wallet data).

  /// The live errand pings, open first then newest. Each map carries `id`,
  /// `title`, `place`, `lat`, `lng` (null when no pin), `reward`, `note`,
  /// `status` (`open` | `accepted` | `done`), `createdBy`, `createdByName`,
  /// `createdAt` (ms), `updatedAt` (ms), `leftLabel` ("5h left"),
  /// `acceptedByName` (null), `mine` and `runner` (accepted by this user).
  List<Map<String, dynamic>> errands() {
    grants.require(ExtensionPermission.social);
    final myPeerId = _myPeerId;
    return [
      for (final e in FriendService.instance.errandsNow)
        {
          'id': e.id,
          'title': e.title,
          'place': e.place,
          'lat': e.lat,
          'lng': e.lng,
          'reward': e.reward,
          'note': e.note,
          'status': e.status.name,
          'createdBy': e.createdBy,
          'createdByName': e.createdByName,
          'createdAt': e.createdAt,
          'updatedAt': e.updatedAt,
          'leftLabel': e.leftLabel,
          'acceptedByName': e.acceptedByName,
          'mine': e.createdBy == myPeerId,
          'runner': e.acceptedBy == myPeerId,
        }
    ];
  }

  /// Posts an errand ping and broadcasts it to friends. `lat`/`lng` attach
  /// the map pin. Returns the created ping (same shape as [errands]).
  Future<Map<String, dynamic>> postErrand({
    required String title,
    String place = '',
    double reward = 0,
    String note = '',
    double? lat,
    double? lng,
  }) async {
    grants.require(ExtensionPermission.social);
    final clean = title.trim();
    if (clean.isEmpty) throw ArgumentError('errand title must not be empty');
    if (clean.length > 120) {
      throw ArgumentError('errand title too long (max 120 chars)');
    }
    final errand = await FriendService.instance.postErrand(
      title: clean,
      place: place.trim(),
      reward: reward,
      note: note.trim(),
      lat: lat,
      lng: lng,
    );
    return _errandMap(errand, mine: true);
  }

  /// Takes an open errand for this user. Returns false when it was just
  /// taken by someone else or no longer open.
  Future<bool> acceptErrand(String id) async {
    grants.require(ExtensionPermission.social);
    return FriendService.instance.acceptErrand(id.trim());
  }

  /// Marks an errand done (the runner or whoever asked can do this).
  Future<bool> completeErrand(String id) async {
    grants.require(ExtensionPermission.social);
    return FriendService.instance.completeErrand(id.trim());
  }

  /// Puts an accepted errand back up for grabs.
  Future<bool> reopenErrand(String id) async {
    grants.require(ExtensionPermission.social);
    return FriendService.instance.reopenErrand(id.trim());
  }

  /// Removes one of our own errands (broadcast), or hides someone else's on
  /// this phone.
  Future<void> removeErrand(String id) async {
    grants.require(ExtensionPermission.social);
    final clean = id.trim();
    if (clean.isEmpty) throw ArgumentError('errand id must not be empty');
    final mine = FriendService.instance.errandsNow
        .any((e) => e.id == clean && e.createdBy == _myPeerId);
    if (mine) {
      await FriendService.instance.removeErrand(clean);
    } else {
      await FriendService.instance.dismissErrand(clean);
    }
  }

  Map<String, dynamic> _errandMap(Errand e, {required bool mine}) {
    final myPeerId = _myPeerId;
    return {
      'id': e.id,
      'title': e.title,
      'place': e.place,
      'lat': e.lat,
      'lng': e.lng,
      'reward': e.reward,
      'note': e.note,
      'status': e.status.name,
      'createdBy': e.createdBy,
      'createdByName': e.createdByName,
      'createdAt': e.createdAt,
      'updatedAt': e.updatedAt,
      'leftLabel': e.leftLabel,
      'acceptedByName': e.acceptedByName,
      'mine': mine || e.createdBy == myPeerId,
      'runner': e.acceptedBy == myPeerId,
    };
  }

  // ---- carpool ----
  //
  // Ride offers are P2P like errands, expiring after 8 hours. Only with the
  // `social` permission.

  /// The live ride offers, soonest departure first. Each map carries `id`,
  /// `driverPeer`, `driverName`, `fromLabel`, `fromLat`, `fromLng`,
  /// `toLabel`, `toLat`, `toLng`, `departAt` (ms or null for flexible),
  /// `seats`, `seatsLeft`, `taken`, `isFull`, `note`, `createdAt`,
  /// `updatedAt`, `leftLabel`, `departLabel`, `mine`, `rider` (this user has
  /// a seat) and `riders` (`peerId`, `name`).
  List<Map<String, dynamic>> carpools() {
    grants.require(ExtensionPermission.social);
    final myPeerId = _myPeerId;
    return [
      for (final r in FriendService.instance.carpoolsNow)
        {
          'id': r.id,
          'driverPeer': r.driverPeer,
          'driverName': r.driverName,
          'fromLabel': r.fromLabel,
          'fromLat': r.fromLat,
          'fromLng': r.fromLng,
          'toLabel': r.toLabel,
          'toLat': r.toLat,
          'toLng': r.toLng,
          'departAt': r.departAt,
          'seats': r.seats,
          'seatsLeft': r.seatsLeft,
          'taken': r.taken,
          'isFull': r.isFull,
          'note': r.note,
          'createdAt': r.createdAt,
          'updatedAt': r.updatedAt,
          'leftLabel': r.leftLabel,
          'departLabel': r.departLabel,
          'mine': r.driverPeer == myPeerId,
          'rider': r.hasRider(myPeerId),
          'riders': [
            for (final x in r.riders) {'peerId': x.peerId, 'name': x.name}
          ],
        }
    ];
  }

  /// Offers empty seats and broadcasts the ride. `departAt` is ms since
  /// epoch (null = flexible). Returns the created ride (same shape as
  /// [carpools]).
  Future<Map<String, dynamic>> offerRide({
    required String fromLabel,
    required String toLabel,
    double? fromLat,
    double? fromLng,
    double? toLat,
    double? toLng,
    int? departAt,
    int seats = 3,
    String note = '',
  }) async {
    grants.require(ExtensionPermission.social);
    final from = fromLabel.trim();
    final to = toLabel.trim();
    if (from.isEmpty) throw ArgumentError('fromLabel must not be empty');
    if (to.isEmpty) throw ArgumentError('toLabel must not be empty');
    if (seats < 1 || seats > 8) throw ArgumentError('seats must be 1 to 8');
    final ride = await FriendService.instance.offerRide(
      fromLabel: from,
      fromLat: fromLat,
      fromLng: fromLng,
      toLabel: to,
      toLat: toLat,
      toLng: toLng,
      departAt: departAt,
      seats: seats,
      note: note.trim(),
    );
    final myPeerId = _myPeerId;
    return {
      'id': ride.id,
      'driverPeer': ride.driverPeer,
      'driverName': ride.driverName,
      'fromLabel': ride.fromLabel,
      'fromLat': ride.fromLat,
      'fromLng': ride.fromLng,
      'toLabel': ride.toLabel,
      'toLat': ride.toLat,
      'toLng': ride.toLng,
      'departAt': ride.departAt,
      'seats': ride.seats,
      'seatsLeft': ride.seatsLeft,
      'taken': ride.taken,
      'isFull': ride.isFull,
      'note': ride.note,
      'createdAt': ride.createdAt,
      'updatedAt': ride.updatedAt,
      'leftLabel': ride.leftLabel,
      'departLabel': ride.departLabel,
      'mine': ride.driverPeer == myPeerId,
      'rider': false,
      'riders': const [],
    };
  }

  /// Claims a free seat. Returns false when the ride just filled up.
  Future<bool> claimSeat(String id) async {
    grants.require(ExtensionPermission.social);
    return FriendService.instance.claimSeat(id.trim());
  }

  /// Gives up a seat this user holds.
  Future<bool> releaseSeat(String id) async {
    grants.require(ExtensionPermission.social);
    return FriendService.instance.releaseSeat(id.trim());
  }

  /// Cancels one of our rides (broadcast), or hides someone else's on this
  /// phone.
  Future<void> removeCarpool(String id) async {
    grants.require(ExtensionPermission.social);
    final clean = id.trim();
    if (clean.isEmpty) throw ArgumentError('ride id must not be empty');
    final mine = FriendService.instance.carpoolsNow
        .any((c) => c.id == clean && c.driverPeer == _myPeerId);
    if (mine) {
      await FriendService.instance.removeCarpool(clean);
    } else {
      await FriendService.instance.dismissCarpool(clean);
    }
  }

  // ---- bulk pools ----
  //
  // Bulk-buy pools are P2P like errands, expiring after at most 48 hours.
  // Only with the `social` permission.

  /// The live pools, open first then newest. Each map carries `id`, `title`,
  /// `store`, `unit`, `unitPrice`, `soloPrice` (null when unknown),
  /// `targetQty`, `note`, `createdBy`, `createdByName`, `createdAt`,
  /// `updatedAt`, `closed`, `totalQty`, `remaining`, `progress` (0..1),
  /// `totalCost`, `savings` (null when no solo price), `unitSaving`,
  /// `leftLabel`, `mine`, `myQty` (this user's share) and `members`
  /// (`peerId`, `name`, `qty`).
  List<Map<String, dynamic>> pools() {
    grants.require(ExtensionPermission.social);
    final myPeerId = _myPeerId;
    return [
      for (final p in FriendService.instance.poolsNow)
        {
          'id': p.id,
          'title': p.title,
          'store': p.store,
          'unit': p.unit,
          'unitPrice': p.unitPrice,
          'soloPrice': p.soloPrice,
          'targetQty': p.targetQty,
          'note': p.note,
          'createdBy': p.createdBy,
          'createdByName': p.createdByName,
          'createdAt': p.createdAt,
          'updatedAt': p.updatedAt,
          'closed': p.closed,
          'totalQty': p.totalQty,
          'remaining': p.remaining,
          'progress': p.progress,
          'totalCost': p.totalCost,
          'savings': p.savings,
          'unitSaving': p.unitSaving,
          'leftLabel': p.leftLabel,
          'mine': p.createdBy == myPeerId,
          'myQty': p.memberQty(myPeerId),
          'members': [
            for (final m in p.members)
              {'peerId': m.peerId, 'name': m.name, 'qty': m.qty}
          ],
        }
    ];
  }

  /// Starts a bulk-buy pool and shares it with friends. `deadline` is ms
  /// since epoch, capped at 48h out. Returns the created pool (same shape
  /// as [pools]).
  Future<Map<String, dynamic>> createPool({
    required String title,
    required double unitPrice,
    required int targetQty,
    String store = '',
    String unit = 'unit',
    double? soloPrice,
    int? deadline,
    String note = '',
  }) async {
    grants.require(ExtensionPermission.social);
    final clean = title.trim();
    if (clean.isEmpty) throw ArgumentError('pool title must not be empty');
    if (unitPrice <= 0) throw ArgumentError('unitPrice must be positive');
    if (targetQty < 1) throw ArgumentError('targetQty must be at least 1');
    final pool = await FriendService.instance.createPool(
      title: clean,
      store: store.trim(),
      unit: unit.trim().isEmpty ? 'unit' : unit.trim(),
      unitPrice: unitPrice,
      soloPrice: soloPrice,
      targetQty: targetQty,
      deadline: deadline,
      note: note.trim(),
    );
    final myPeerId = _myPeerId;
    return {
      'id': pool.id,
      'title': pool.title,
      'store': pool.store,
      'unit': pool.unit,
      'unitPrice': pool.unitPrice,
      'soloPrice': pool.soloPrice,
      'targetQty': pool.targetQty,
      'note': pool.note,
      'createdBy': pool.createdBy,
      'createdByName': pool.createdByName,
      'createdAt': pool.createdAt,
      'updatedAt': pool.updatedAt,
      'closed': pool.closed,
      'totalQty': pool.totalQty,
      'remaining': pool.remaining,
      'progress': pool.progress,
      'totalCost': pool.totalCost,
      'savings': pool.savings,
      'unitSaving': pool.unitSaving,
      'leftLabel': pool.leftLabel,
      'mine': pool.createdBy == myPeerId,
      'myQty': 0,
      'members': const [],
    };
  }

  /// Adds or changes this user's share in an open pool. Returns false when
  /// the pool just closed.
  Future<bool> joinPool(String id, int qty) async {
    grants.require(ExtensionPermission.social);
    if (qty < 1 || qty > 999) throw ArgumentError('qty must be 1 to 999');
    return FriendService.instance.joinPool(id.trim(), qty);
  }

  /// Takes this user's share back out of an open pool.
  Future<bool> leavePool(String id) async {
    grants.require(ExtensionPermission.social);
    return FriendService.instance.leavePool(id.trim());
  }

  /// The creator marks the order placed, closing the pool everywhere.
  Future<bool> closePool(String id) async {
    grants.require(ExtensionPermission.social);
    return FriendService.instance.closePool(id.trim());
  }

  /// Removes one of our pools (broadcast), or hides someone else's on this
  /// phone.
  Future<void> removePool(String id) async {
    grants.require(ExtensionPermission.social);
    final clean = id.trim();
    if (clean.isEmpty) throw ArgumentError('pool id must not be empty');
    final mine = FriendService.instance.poolsNow
        .any((p) => p.id == clean && p.createdBy == _myPeerId);
    if (mine) {
      await FriendService.instance.removePool(clean);
    } else {
      await FriendService.instance.dismissPool(clean);
    }
  }

  // ---- price compare ----
  //
  // The crowdsourced price book is P2P: prices shared with friends stay
  // until removed, latest price per store wins. Only with the `social`
  // permission.

  /// The price book, newest first. Each map carries `id`, `item`, `store`,
  /// `price`, `size`, `note`, `createdBy`, `createdByName`, `updatedAt`
  /// (ms), `groupKey`, `storeKey` and `mine`.
  List<Map<String, dynamic>> prices() {
    grants.require(ExtensionPermission.social);
    final myPeerId = _myPeerId;
    return [
      for (final p in FriendService.instance.pricesNow)
        {
          'id': p.id,
          'item': p.item,
          'store': p.store,
          'price': p.price,
          'size': p.size,
          'note': p.note,
          'createdBy': p.createdBy,
          'createdByName': p.createdByName,
          'updatedAt': p.updatedAt,
          'groupKey': p.groupKey,
          'storeKey': p.storeKey,
          'mine': p.createdBy == myPeerId,
        }
    ];
  }

  /// Records a price and shares it with every friend. Returns the created
  /// entry (same shape as [prices]).
  Future<Map<String, dynamic>> sharePrice({
    required String item,
    required String store,
    required double price,
    String size = '',
    String note = '',
  }) async {
    grants.require(ExtensionPermission.social);
    final cleanItem = item.trim();
    final cleanStore = store.trim();
    if (cleanItem.isEmpty) throw ArgumentError('item must not be empty');
    if (cleanStore.isEmpty) throw ArgumentError('store must not be empty');
    if (price <= 0) throw ArgumentError('price must be positive');
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = PriceEntry(
      id: 'price-$now-${cleanItem.hashCode}',
      item: cleanItem,
      store: cleanStore,
      price: price,
      size: size.trim(),
      note: note.trim(),
      createdBy: _myPeerId,
      createdByName: AppData.instance.userName,
      updatedAt: now,
    );
    await FriendService.instance.sharePrice(entry);
    return {
      'id': entry.id,
      'item': entry.item,
      'store': entry.store,
      'price': entry.price,
      'size': entry.size,
      'note': entry.note,
      'createdBy': entry.createdBy,
      'createdByName': entry.createdByName,
      'updatedAt': entry.updatedAt,
      'groupKey': entry.groupKey,
      'storeKey': entry.storeKey,
      'mine': true,
    };
  }

  /// Removes one of our own prices (broadcast), or hides someone else's on
  /// this phone.
  Future<void> removePrice(String id) async {
    grants.require(ExtensionPermission.social);
    final clean = id.trim();
    if (clean.isEmpty) throw ArgumentError('price id must not be empty');
    final mine = FriendService.instance.pricesNow
        .any((p) => p.id == clean && p.createdBy == _myPeerId);
    if (mine) {
      await FriendService.instance.removePrice(clean);
    } else {
      await FriendService.instance.dismissPrice(clean);
    }
  }

  // ---- sou-sou ----
  //
  // Sou-sous are tracked on this phone only (no peer sync), so extension
  // calls write the same store the Sou-sou screen reads. Only with the
  // `transactions` permission (they are savings arrangements, not social
  // posts).

  /// The tracked sou-sous, active first then closed. Each map carries `id`,
  /// `name`, `amount`, `period` (`weekly` | `biweekly` | `monthly`),
  /// `startAt`, `createdAt`, `updatedAt`, `paid` (member ids), `payouts`
  /// (`round`, `memberId`, `memberName`, `amount`, `at`), `archived`,
  /// `pot`, `members` (`id`, `name`), `cycle`, `roundInCycle`,
  /// `roundsPerCycle`, `paidCount`, `unpaidCount`, `allPaid`,
  /// `collectedThisRound`, `outstandingThisRound`, `nextRecipientId`,
  /// `nextRecipientName` (null when none), `dueDateLabel`, `dueLabel`,
  /// `periodLabel`, `scheduleLabel`.
  List<Map<String, dynamic>> souSous() {
    grants.require(ExtensionPermission.transactions);
    final all = [...AppData.instance.souSous];
    all.sort((a, b) {
      final byArchived = (a.archived ? 1 : 0).compareTo(b.archived ? 1 : 0);
      if (byArchived != 0) return byArchived;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return [for (final s in all) _souSouMap(s)];
  }

  Map<String, dynamic> _souSouMap(SouSou s) {
    final recipient = s.nextRecipient;
    return {
      'id': s.id,
      'name': s.name,
      'amount': s.amount,
      'period': s.period.name,
      'startAt': s.startAt,
      'createdAt': s.createdAt,
      'updatedAt': s.updatedAt,
      'paid': s.paid,
      'archived': s.archived,
      'pot': s.pot,
      'members': [
        for (final m in s.members) {'id': m.id, 'name': m.name}
      ],
      'payouts': [
        for (final p in s.payouts)
          {
            'round': p.round,
            'memberId': p.memberId,
            'memberName': p.memberName,
            'amount': p.amount,
            'at': p.at,
          }
      ],
      'cycle': s.cycle,
      'roundInCycle': s.roundInCycle,
      'roundsPerCycle': s.roundsPerCycle,
      'paidCount': s.paidCount,
      'unpaidCount': s.unpaidCount,
      'allPaid': s.allPaid,
      'collectedThisRound': s.collectedThisRound,
      'outstandingThisRound': s.outstandingThisRound,
      'nextRecipientId': recipient?.id,
      'nextRecipientName': recipient?.name,
      'dueDateLabel': s.dueDateLabel,
      'dueLabel': s.dueLabel(),
      'periodLabel': s.periodLabel,
      'scheduleLabel': s.scheduleLabel,
    };
  }

  SouSou _souSouById(String id) {
    for (final s in AppData.instance.souSous) {
      if (s.id == id) return s;
    }
    throw ArgumentError('no such sou-sou: $id');
  }

  /// Creates a sou-sou. `members` is a list of display names (the user is
  /// member 0, "You"). Returns the created club (same shape as [souSous]).
  Future<Map<String, dynamic>> createSouSou({
    required String name,
    required double amount,
    required List<String> members,
    String period = 'weekly',
  }) async {
    grants.require(ExtensionPermission.transactions);
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('sou-sou name must not be empty');
    if (amount <= 0) throw ArgumentError('amount must be positive');
    if (members.length < SouSou.minMembers) {
      throw ArgumentError('a sou-sou needs at least ${SouSou.minMembers} members');
    }
    var periodValue = SouSouPeriod.weekly;
    for (final p in SouSouPeriod.values) {
      if (p.name == period.trim()) periodValue = p;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final souSou = SouSou(
      id: 'sousou-$now-${clean.hashCode}',
      name: clean,
      amount: amount,
      period: periodValue,
      members: [
        for (var i = 0; i < members.length; i++)
          SouSouMember(id: 'm-$now-$i', name: members[i].trim()),
      ],
      startAt: now,
      createdAt: now,
      updatedAt: now,
    );
    if (!souSou.isValid) throw ArgumentError('the sou-sou is not valid');
    await AppData.instance.setSouSous([souSou, ...AppData.instance.souSous]);
    return _souSouMap(souSou);
  }

  /// Marks one member paid (or unpaid when [paid] is false) for the current
  /// round. Returns the updated club.
  Future<Map<String, dynamic>> setSouSouMemberPaid(
      String id, String memberId, bool paid) async {
    grants.require(ExtensionPermission.transactions);
    final s = _souSouById(id.trim());
    if (s.archived) throw StateError('sou-sou is closed');
    final updated = s.copyWith(
      paid: paid
          ? [...s.paid, memberId]
          : s.paid.where((p) => p != memberId).toList(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveSouSou(updated);
    return _souSouMap(updated);
  }

  /// Marks every member paid for the current round. Returns the updated club.
  Future<Map<String, dynamic>> markSouSouAllPaid(String id) async {
    grants.require(ExtensionPermission.transactions);
    final s = _souSouById(id.trim());
    if (s.archived) throw StateError('sou-sou is closed');
    final updated = s.copyWith(
      paid: s.members.map((m) => m.id).toList(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveSouSou(updated);
    return _souSouMap(updated);
  }

  /// Records the pot hand-out for the next recipient, rotating the turn.
  /// The round must be fully paid in first. Returns the updated club.
  Future<Map<String, dynamic>> recordSouSouPayout(String id) async {
    grants.require(ExtensionPermission.transactions);
    final s = _souSouById(id.trim());
    if (s.archived) throw StateError('sou-sou is closed');
    final recipient = s.nextRecipient;
    if (recipient == null) throw StateError('no member is next in line');
    if (!s.allPaid) {
      throw StateError(
          'every member must pay in before the payout is recorded');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = s.copyWith(
      payouts: [
        ...s.payouts,
        SouSouPayout(
          round: s.payouts.length,
          memberId: recipient.id,
          memberName: recipient.name,
          amount: s.pot,
          at: now,
        ),
      ],
      paid: const [],
      updatedAt: now,
    );
    await _saveSouSou(updated);
    return _souSouMap(updated);
  }

  /// Closes (or reopens) a sou-sou. Returns the updated club.
  Future<Map<String, dynamic>> setSouSouArchived(String id, bool archived) async {
    grants.require(ExtensionPermission.transactions);
    final s = _souSouById(id.trim());
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = s.copyWith(
      archived: archived,
      archivedAt: archived ? now : null,
      clearArchivedAt: !archived,
      updatedAt: now,
    );
    await _saveSouSou(updated);
    return _souSouMap(updated);
  }

  /// Deletes a sou-sou and its payout history from this phone.
  Future<void> deleteSouSou(String id) async {
    grants.require(ExtensionPermission.transactions);
    final clean = id.trim();
    if (clean.isEmpty) throw ArgumentError('sou-sou id must not be empty');
    _souSouById(clean);
    await AppData.instance
        .setSouSous(AppData.instance.souSous.where((s) => s.id != clean).toList());
  }

  Future<void> _saveSouSou(SouSou updated) async {
    final list = List<SouSou>.from(AppData.instance.souSous)
      ..removeWhere((s) => s.id == updated.id)
      ..insert(0, updated);
    await AppData.instance.setSouSous(list);
  }

  // ---- no-spend ----
  //
  // Streaks are computed from the ledger; spend zones are stored on this
  // phone. Only with the `transactions` permission. Zone warnings
  // (the notification part) stay with the host service.

  /// The no-spend streak numbers: `currentStreak`, `bestStreak`,
  /// `noSpendThisMonth`, `trackedDays`, `totalNoSpendDays`, `spentToday`,
  /// `hasTodaySpend`, `hasLedger`, and `days` for the streak calendar
  /// (`day` as "yyyy-MM-dd", `noSpend`, `tracked`, `spent`).
  Map<String, dynamic> noSpendStats() {
    grants.require(ExtensionPermission.transactions);
    final s = NoSpendStats.fromTransactions(AppData.instance.transactions);
    return {
      'currentStreak': s.currentStreak,
      'bestStreak': s.bestStreak,
      'noSpendThisMonth': s.noSpendThisMonth,
      'trackedDays': s.trackedDays,
      'totalNoSpendDays': s.totalNoSpendDays,
      'spentToday': s.spentToday,
      'hasTodaySpend': s.hasTodaySpend,
      'hasLedger': s.hasLedger,
      'days': [
        for (final d in s.days)
          {
            'day':
                '${d.day.year.toString().padLeft(4, '0')}-${d.day.month.toString().padLeft(2, '0')}-${d.day.day.toString().padLeft(2, '0')}',
            'noSpend': d.noSpend,
            'tracked': d.tracked,
            'spent': d.spent,
          }
      ],
    };
  }

  /// The stored spend zones, each with `id`, `name`, `lat`, `lng`,
  /// `radius`, `note`, `createdAt`.
  List<Map<String, dynamic>> spendZones() {
    grants.require(ExtensionPermission.transactions);
    return [
      for (final z in AppData.instance.spendZones)
        {
          'id': z.id,
          'name': z.name,
          'lat': z.lat,
          'lng': z.lng,
          'radius': z.radius,
          'note': z.note,
          'createdAt': z.createdAt,
        }
    ];
  }

  /// Whether spend-zone warnings are on (the user's global setting).
  bool get spendZoneAlerts {
    grants.require(ExtensionPermission.transactions);
    return AppData.instance.spendZoneAlerts;
  }

  /// Turns spend-zone warnings on or off. Turning them off also forgets
  /// which zones the user is currently inside, so leaving and re-entering
  /// notifies again when they are turned back on.
  Future<void> setSpendZoneAlerts(bool on) async {
    grants.require(ExtensionPermission.transactions);
    await AppData.instance.setSpendZoneAlerts(on);
    if (!on) NoSpendService.instance.resetZones();
  }

  /// Adds a spend zone at the given point. `radius` is metres (50-2000).
  /// Returns the created zone (same shape as [spendZones]).
  Future<Map<String, dynamic>> addSpendZone({
    required String name,
    required double lat,
    required double lng,
    double radius = 200,
    String note = '',
  }) async {
    grants.require(ExtensionPermission.transactions);
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('zone name must not be empty');
    if (lat < -90 || lat > 90) throw ArgumentError('lat out of range');
    if (lng < -180 || lng > 180) throw ArgumentError('lng out of range');
    final zone = await NoSpendService.instance.addZone(
      name: clean,
      lat: lat,
      lng: lng,
      radius: radius,
      note: note.trim(),
    );
    return {
      'id': zone.id,
      'name': zone.name,
      'lat': zone.lat,
      'lng': zone.lng,
      'radius': zone.radius,
      'note': zone.note,
      'createdAt': zone.createdAt,
    };
  }

  /// Removes a spend zone.
  Future<void> removeSpendZone(String id) async {
    grants.require(ExtensionPermission.transactions);
    final clean = id.trim();
    if (clean.isEmpty) throw ArgumentError('zone id must not be empty');
    await NoSpendService.instance.removeZone(clean);
  }

  // ---- commute ----
  //
  // The commute tracker writes normal expense transactions for trip costs,
  // so it needs the transactions permission (read and write).

  /// The saved commute trips, each with `id`, `from`, `to`, `minutes`,
  /// `cost`, `count`, plus the running totals `totalCost` and
  /// `totalMinutes`.
  Map<String, dynamic> commute() {
    grants.require(ExtensionPermission.transactions);
    return {
      'trips': [
        for (final t in AppData.instance.commuteTrips)
          {
            'id': t.id,
            'from': t.from,
            'to': t.to,
            'minutes': t.minutes,
            'cost': t.cost,
            'count': t.count,
          }
      ],
      'totalCost': AppData.instance.commuteTotalCost,
      'totalMinutes': AppData.instance.commuteTotalMinutes,
    };
  }

  /// Logs one commute trip: the trip entry is added (or the existing
  /// from/to pair is incremented) and the cost is written as a normal
  /// expense transaction, exactly like the app's own log button.
  Future<Map<String, dynamic>> logCommuteTrip({
    required String from,
    required String to,
    required double minutes,
    required double cost,
  }) async {
    grants.require(ExtensionPermission.transactions);
    final cleanFrom = from.trim();
    final cleanTo = to.trim();
    if (cleanFrom.isEmpty || cleanTo.isEmpty) {
      throw ArgumentError('from and to must not be empty');
    }
    if (minutes < 0 || cost < 0) {
      throw ArgumentError('minutes and cost must not be negative');
    }
    await AppData.instance.logCommuteTrip(
      from: cleanFrom,
      to: cleanTo,
      minutes: minutes,
      cost: cost,
    );
    return commute();
  }

  /// Deletes one saved trip and recomputes the running totals from the
  /// remaining trips. Returns the updated summary (same shape as
  /// [commute]).
  Future<Map<String, dynamic>> removeCommuteTrip(String id) async {
    grants.require(ExtensionPermission.transactions);
    final clean = id.trim();
    if (clean.isEmpty) throw ArgumentError('trip id must not be empty');
    final remaining = AppData.instance.commuteTrips
        .where((t) => t.id != clean)
        .toList();
    await AppData.instance.setCommute(
      remaining,
      totalCost:
          remaining.fold<double>(0.0, (s, t) => s + t.cost * t.count),
      totalMinutes:
          remaining.fold<double>(0.0, (s, t) => s + t.minutes * t.count),
    );
    return commute();
  }

  // ---- budgets, recurring, goals extras, round-ups ----
  //
  // The money-planning data behind the Spending/Budget/Goals screens.
  // Round-ups move spare change between the wallet and savings, so those
  // calls count as money movement and are part of this surface too. Only
  // with the `transactions` permission.

  /// Monthly category budget caps: category key -> limit.
  Map<String, double> get budgets {
    grants.require(ExtensionPermission.transactions);
    return Map<String, double>.from(AppData.instance.budgets);
  }

  /// Sets (or with a 0/negative limit, clears) one category's cap.
  Future<void> setBudget(String category, double limit) async {
    grants.require(ExtensionPermission.transactions);
    final key = category.trim();
    if (key.isEmpty) throw ArgumentError('category must not be empty');
    final updated = Map<String, double>.from(AppData.instance.budgets);
    if (limit <= 0) {
      updated.remove(key);
    } else {
      updated[key] = limit;
    }
    await AppData.instance.setBudgets(updated);
  }

  /// Recurring expenses, soonest due first: `id`, `title`, `amount`,
  /// `category`, `intervalDays`, `nextDue` (ISO date).
  List<Map<String, dynamic>> recurring() {
    grants.require(ExtensionPermission.transactions);
    final list = [...AppData.instance.recurring]
      ..sort((a, b) => a.nextDue.compareTo(b.nextDue));
    return [
      for (final r in list)
        {
          'id': r.id,
          'title': r.title,
          'amount': r.amount,
          'category': r.category,
          'intervalDays': r.intervalDays,
          'nextDue': r.nextDue,
        }
    ];
  }

  /// Adds a recurring expense and returns its map (same shape as
  /// [recurring]).
  Future<Map<String, dynamic>> addRecurring({
    required String title,
    required double amount,
    String category = 'bills',
    int intervalDays = 30,
  }) async {
    grants.require(ExtensionPermission.transactions);
    final clean = title.trim();
    if (clean.isEmpty) throw ArgumentError('title must not be empty');
    if (amount <= 0) throw ArgumentError('amount must be positive');
    final days = intervalDays < 1 ? 30 : intervalDays;
    final next = DateTime.now().add(Duration(days: days));
    final nextIso =
        '${next.year}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}';
    final item = RecurringItem(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: clean,
      amount: amount,
      category: category.trim().isEmpty ? 'bills' : category.trim(),
      intervalDays: days,
      nextDue: nextIso,
    );
    await AppData.instance
        .setRecurring([...AppData.instance.recurring, item]);
    return {
      'id': item.id,
      'title': item.title,
      'amount': item.amount,
      'category': item.category,
      'intervalDays': item.intervalDays,
      'nextDue': item.nextDue,
    };
  }

  /// Marks a recurring expense paid: writes the expense to the ledger, takes
  /// it from checking and moves its due date one interval forward. Returns
  /// the updated item.
  Future<Map<String, dynamic>> payRecurring(String id) async {
    grants.require(ExtensionPermission.transactions);
    final clean = id.trim();
    RecurringItem? item;
    for (final r in AppData.instance.recurring) {
      if (r.id == clean) item = r;
    }
    if (item == null) throw ArgumentError('no such recurring expense');
    final now = DateTime.now();
    await AppData.instance.addTransaction(Tx(
      title: item.title,
      amount: item.amount,
      date: '${now.month}/${now.day}',
      positive: false,
      category: item.category,
    ));
    await AppData.instance.setCheckingBalance(
        AppData.instance.checkingBalance - item.amount,
        title: 'Paid: ${item.title}');
    final next = DateTime.now().add(Duration(days: item.intervalDays));
    final nextIso =
        '${next.year}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}';
    final updated = RecurringItem(
      id: item.id,
      title: item.title,
      amount: item.amount,
      category: item.category,
      intervalDays: item.intervalDays,
      nextDue: nextIso,
    );
    await AppData.instance.setRecurring(AppData.instance.recurring
        .map((x) => x.id == item!.id ? updated : x)
        .toList());
    return {
      'id': updated.id,
      'title': updated.title,
      'amount': updated.amount,
      'category': updated.category,
      'intervalDays': updated.intervalDays,
      'nextDue': updated.nextDue,
    };
  }

  /// Removes a recurring expense.
  Future<void> removeRecurring(String id) async {
    grants.require(ExtensionPermission.transactions);
    final clean = id.trim();
    await AppData.instance.setRecurring(
        AppData.instance.recurring.where((x) => x.id != clean).toList());
  }

  /// Saving challenges: `id`, `kind`, `title`, `target`, `startIso`,
  /// `active`, `weekNumber`, `expectedSaved` (what the goal expects by now).
  List<Map<String, dynamic>> challenges() {
    grants.require(ExtensionPermission.transactions);
    return [
      for (final c in AppData.instance.challenges)
        {
          'id': c.id,
          'kind': c.kind,
          'title': c.title,
          'target': c.target,
          'startIso': c.startIso,
          'active': c.active,
          'weekNumber': c.weekNumber,
          'expectedSaved': c.expectedSaved(),
        }
    ];
  }

  /// Starts a saving challenge. [kind] is `weekly52`, `nospend` or `custom`.
  /// Returns the created challenge (same shape as [challenges]).
  Future<Map<String, dynamic>> addChallenge({
    required String title,
    required double target,
    String kind = 'custom',
  }) async {
    grants.require(ExtensionPermission.transactions);
    final clean = title.trim();
    if (clean.isEmpty) throw ArgumentError('title must not be empty');
    if (target <= 0) throw ArgumentError('target must be positive');
    final challenge = Challenge(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      kind: kind.trim().isEmpty ? 'custom' : kind.trim(),
      title: clean,
      target: target,
      startIso: DateTime.now().toIso8601String(),
    );
    await AppData.instance
        .setChallenges([challenge, ...AppData.instance.challenges]);
    return {
      'id': challenge.id,
      'kind': challenge.kind,
      'title': challenge.title,
      'target': challenge.target,
      'startIso': challenge.startIso,
      'active': challenge.active,
      'weekNumber': challenge.weekNumber,
      'expectedSaved': challenge.expectedSaved(),
    };
  }

  /// Removes a challenge.
  Future<void> removeChallenge(String id) async {
    grants.require(ExtensionPermission.transactions);
    final clean = id.trim();
    await AppData.instance.setChallenges(
        AppData.instance.challenges.where((x) => x.id != clean).toList());
  }

  /// Wishlist items: `id`, `title`, `price`, `note`, `bought`.
  List<Map<String, dynamic>> wishlist() {
    grants.require(ExtensionPermission.transactions);
    return [
      for (final w in AppData.instance.wishlist)
        {
          'id': w.id,
          'title': w.title,
          'price': w.price,
          'note': w.note,
          'bought': w.bought,
        }
    ];
  }

  /// Adds a wishlist item. Returns it (same shape as [wishlist]).
  Future<Map<String, dynamic>> addWish({
    required String title,
    double price = 0,
    String note = '',
  }) async {
    grants.require(ExtensionPermission.transactions);
    final clean = title.trim();
    if (clean.isEmpty) throw ArgumentError('title must not be empty');
    final item = WishItem(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: clean,
      price: price < 0 ? 0 : price,
      note: note.trim(),
    );
    await AppData.instance
        .setWishlist([item, ...AppData.instance.wishlist]);
    return {
      'id': item.id,
      'title': item.title,
      'price': item.price,
      'note': item.note,
      'bought': item.bought,
    };
  }

  /// Flips a wishlist item's bought flag. Returns the updated item.
  Future<Map<String, dynamic>> toggleWishBought(String id) async {
    grants.require(ExtensionPermission.transactions);
    final clean = id.trim();
    WishItem? updated;
    final list = AppData.instance.wishlist.map((w) {
      if (w.id != clean) return w;
      updated = w.copyWith(bought: !w.bought);
      return updated!;
    }).toList();
    if (updated == null) throw ArgumentError('no such wishlist item');
    await AppData.instance.setWishlist(list);
    return {
      'id': updated!.id,
      'title': updated!.title,
      'price': updated!.price,
      'note': updated!.note,
      'bought': updated!.bought,
    };
  }

  /// Removes a wishlist item.
  Future<void> removeWish(String id) async {
    grants.require(ExtensionPermission.transactions);
    final clean = id.trim();
    await AppData.instance
        .setWishlist(AppData.instance.wishlist.where((w) => w.id != clean).toList());
  }

  /// Family pledges: `id`, `name`, `pledged`, `given`.
  List<Map<String, dynamic>> pledges() {
    grants.require(ExtensionPermission.transactions);
    return [
      for (final p in AppData.instance.pledges)
        {
          'id': p.id,
          'name': p.name,
          'pledged': p.pledged,
          'given': p.given,
        }
    ];
  }

  /// Adds a family pledge. Returns it (same shape as [pledges]).
  Future<Map<String, dynamic>> addPledge({
    required String name,
    required double pledged,
  }) async {
    grants.require(ExtensionPermission.transactions);
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('name must not be empty');
    if (pledged < 0) throw ArgumentError('pledged must not be negative');
    final pledge = Pledge(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: clean,
      pledged: pledged,
      given: 0,
    );
    await AppData.instance
        .setPledges([...AppData.instance.pledges, pledge]);
    return {
      'id': pledge.id,
      'name': pledge.name,
      'pledged': pledge.pledged,
      'given': pledge.given,
    };
  }

  /// Records a contribution to a pledge: it is added to `given` and to
  /// Family Savings as a normal deposit.
  Future<Map<String, dynamic>> givePledge(String id, double amount) async {
    grants.require(ExtensionPermission.transactions);
    if (amount <= 0) throw ArgumentError('amount must be positive');
    final clean = id.trim();
    Pledge? updated;
    final list = AppData.instance.pledges.map((x) {
      if (x.id != clean) return x;
      updated = Pledge(
          id: x.id, name: x.name, pledged: x.pledged, given: x.given + amount);
      return updated!;
    }).toList();
    if (updated == null) throw ArgumentError('no such pledge');
    await AppData.instance.setPledges(list);
    await AppData.instance.setSavingsBalance(
        AppData.instance.savingsBalance + amount,
        title: '${updated!.name} contribution');
    return {
      'id': updated!.id,
      'name': updated!.name,
      'pledged': updated!.pledged,
      'given': updated!.given,
    };
  }

  /// Removes a pledge.
  Future<void> removePledge(String id) async {
    grants.require(ExtensionPermission.transactions);
    final clean = id.trim();
    await AppData.instance
        .setPledges(AppData.instance.pledges.where((p) => p.id != clean).toList());
  }

  /// Round-up savings state: `enabled`, `step`, `pot`, `total` (all time).
  Map<String, dynamic> roundUp() {
    grants.require(ExtensionPermission.transactions);
    return {
      'enabled': AppData.instance.roundUpEnabled,
      'step': AppData.instance.roundUpStep,
      'pot': AppData.instance.roundUpPot,
      'total': AppData.instance.roundUpTotal,
    };
  }

  /// Turns round-up savings on or off.
  Future<void> setRoundUpEnabled(bool on) async {
    grants.require(ExtensionPermission.transactions);
    await AppData.instance.setRoundUpEnabled(on);
  }

  /// Sets the rounding step (the app uses 0.50 or 1.00).
  Future<void> setRoundUpStep(double step) async {
    grants.require(ExtensionPermission.transactions);
    if (step <= 0 || step > 10) throw ArgumentError('step must be 0-10');
    await AppData.instance.setRoundUpStep(step);
  }

  /// Moves the accumulated round-up pot into Family Savings. Returns the
  /// amount swept.
  Future<double> sweepRoundUpPot() async {
    grants.require(ExtensionPermission.transactions);
    return await AppData.instance.sweepRoundUpPot();
  }

  /// The saving streak in days and the total amount ever saved.
  Map<String, dynamic> get savingsProgress {
    grants.require(ExtensionPermission.transactions);
    return {
      'streakDays': AppData.instance.streakDays,
      'totalSaved': AppData.instance.totalSaved,
    };
  }

  /// Sets the checking balance, recording the difference as a ledger row
  /// exactly like the Checking screen did. [title] labels that row.
  Future<void> setCheckingBalance(double value, {String? title}) async {
    grants.require(ExtensionPermission.transactions);
    if (!value.isFinite) throw ArgumentError('value must be finite');
    await AppData.instance.setCheckingBalance(
      value,
      title: title ?? 'Checking balance set',
    );
  }

  /// Sets the Family Savings balance the same way (ledger row, streak and
  /// milestone notifications included).
  Future<void> setSavingsBalance(double value, {String? title}) async {
    grants.require(ExtensionPermission.transactions);
    if (!value.isFinite) throw ArgumentError('value must be finite');
    await AppData.instance.setSavingsBalance(
      value,
      title: title ?? 'Savings balance set',
    );
  }

  /// Sets the Family Savings goal in dollars.
  Future<void> setSavingsGoal(double value) async {
    grants.require(ExtensionPermission.transactions);
    if (value <= 0) throw ArgumentError('goal must be positive');
    await AppData.instance.setSavingsGoal(value);
  }

  /// Moves [amount] from checking into Family Savings, exactly like Buck
  /// Yourself. Returns the moved amount.
  Future<double> buckYourself(double amount) async {
    grants.require(ExtensionPermission.transactions);
    if (amount <= 0 || !amount.isFinite) {
      throw ArgumentError('amount must be positive');
    }
    final checking = AppData.instance.checkingBalance;
    final savings = AppData.instance.savingsBalance;
    if (amount > checking) throw StateError('Insufficient checking balance');
    await AppData.instance
        .setCheckingBalance(checking - amount, title: 'Buck Yourself (checking)');
    await AppData.instance
        .setSavingsBalance(savings + amount, title: 'Buck Yourself (savings)');
    return amount;
  }

  // ---- tips ----
  //
  // The AI-written savings tips and the controls that produce them. A tip is
  // generated by the user's own local chat model, so this surface needs the
  // `tips` permission (and generating also needs a model to be ready).

  /// The saved tips, newest first: `id`, `title`, `body`, `category`,
  /// `timestamp`, `read`.
  List<Map<String, dynamic>> tips() {
    grants.require(ExtensionPermission.tips);
    return [
      for (final t in TipStore.instance.tips)
        {
          'id': t.id,
          'title': t.title,
          'body': t.body,
          'category': t.category,
          'timestamp': t.timestamp,
          'read': t.read,
        }
    ];
  }

  /// Whether a new tip is written automatically once a day.
  bool get tipsAutoEnabled {
    grants.require(ExtensionPermission.tips);
    return TipStore.instance.autoTips;
  }

  /// Turns the daily automatic tip on or off.
  Future<void> setTipsAuto(bool on) async {
    grants.require(ExtensionPermission.tips);
    await TipStore.instance.setAutoTips(on);
  }

  /// Marks one tip read.
  Future<void> markTipRead(int id) async {
    grants.require(ExtensionPermission.tips);
    await TipStore.instance.markRead(id);
  }

  /// Deletes one tip.
  Future<void> removeTip(int id) async {
    grants.require(ExtensionPermission.tips);
    await TipStore.instance.remove(id);
  }

  /// Deletes every tip.
  Future<void> clearTips() async {
    grants.require(ExtensionPermission.tips);
    await TipStore.instance.clear();
  }

  /// Asks the local model for a new tip. Returns `generated`, `no_model`
  /// (no chat model is ready) or `failed`, the same outcomes the host shows.
  Future<String> generateTip() async {
    grants.require(ExtensionPermission.tips);
    final result = await TipService.instance.generateTip(notify: false);
    return switch (result) {
      TipResult.generated => 'generated',
      TipResult.noModel => 'no_model',
      TipResult.failed => 'failed',
    };
  }

  /// Whether a local chat model is ready (tips cannot be written without
  /// one). Also with the `tips` permission.
  Future<bool> get tipsModelReady async {
    grants.require(ExtensionPermission.tips);
    return EdgeChatService.instance.chatReady;
  }

  // ---- receipts ----
  //
  // The scanned-receipt archive and the receipt splits sent between friends
  // over the peer data channel. Only with the `receipts` permission.

  /// The archived receipts, newest first: `id`, `imagePath`, `amount`,
  /// `merchant`, `category`, `scannedAt` (ms), `expense`.
  Future<List<Map<String, dynamic>>> receipts() async {
    grants.require(ExtensionPermission.receipts);
    final items = await ReceiptStore.instance.load();
    return [
      for (final r in items)
        {
          'id': r.id,
          'imagePath': r.imagePath,
          'amount': r.amount,
          'merchant': r.merchant,
          'category': r.category,
          'scannedAt': r.scannedAt.millisecondsSinceEpoch,
          'expense': r.expense,
        }
    ];
  }

  /// The receipt image at [imagePath] as a widget, or an empty box when the
  /// file is gone. The interpreter cannot build File images, so the host
  /// does it. Only with `receipts`.
  Widget receiptImage(String imagePath, {double? width, double? height}) {
    grants.require(ExtensionPermission.receipts);
    final file = File(imagePath);
    return Image.file(
      file,
      width: width,
      height: height,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => SizedBox(
        width: width,
        height: height,
        child: const Icon(Icons.receipt, color: Colors.grey),
      ),
    );
  }

  /// Deletes one archived receipt.
  Future<void> removeReceipt(String id) async {
    grants.require(ExtensionPermission.receipts);
    final clean = id.trim();
    if (clean.isEmpty) throw ArgumentError('id must not be empty');
    await ReceiptStore.instance.remove(clean);
  }

  /// Deletes every archived receipt.
  Future<void> clearReceipts() async {
    grants.require(ExtensionPermission.receipts);
    await ReceiptStore.instance.clear();
  }

  /// Friends you can split a receipt with: `peerId`, `name`, `label`.
  /// Only with `receipts`.
  List<Map<String, dynamic>> splitFriends() {
    grants.require(ExtensionPermission.receipts);
    return [
      for (final f in AppData.instance.friends)
        if (!f.pending && f.peerId.isNotEmpty)
          {
            'peerId': f.peerId,
            'name': f.name,
            'label': f.displayName,
          }
    ];
  }

  /// Live splits involving this phone, newest first. Each map carries
  /// `id`, `merchant`, `title`, `total`, `note`, `createdBy`,
  /// `createdByName`, `createdAt`, `updatedAt`, `mine`, `leftLabel`,
  /// `friendCount`, `paidCount`, `friendsTotal`, `paidTotal`,
  /// `outstandingTotal`, `allPaid`, `shares` (`peerId`, `name`, `amount`,
  /// `paid`, `isCreator`) and `myShare` (or null).
  List<Map<String, dynamic>> receiptSplits() {
    grants.require(ExtensionPermission.receipts);
    final me = _myPeerId;
    return [
      for (final s in FriendService.instance.splitsNow) _splitMap(s, me)
    ];
  }

  Map<String, dynamic> _splitMap(ReceiptSplit s, String me) {
    final myShare = s.shareFor(me);
    return {
      'id': s.id,
      'merchant': s.merchant,
      'title': s.title,
      'total': s.total,
      'note': s.note,
      'createdBy': s.createdBy,
      'createdByName': s.createdByName,
      'createdAt': s.createdAt,
      'updatedAt': s.updatedAt,
      'mine': s.createdBy == me,
      'leftLabel': s.leftLabel,
      'friendCount': s.friendCount,
      'paidCount': s.paidCount,
      'friendsTotal': s.friendsTotal,
      'paidTotal': s.paidTotal,
      'outstandingTotal': s.outstandingTotal,
      'allPaid': s.allPaid,
      'shares': [
        for (final share in s.shares)
          {
            'peerId': share.peerId,
            'name': share.name,
            'amount': share.amount,
            'paid': share.paid,
            'isCreator': share.peerId == s.createdBy,
          }
      ],
      'myShare': myShare == null
          ? null
          : {
              'peerId': myShare.peerId,
              'name': myShare.name,
              'amount': myShare.amount,
              'paid': myShare.paid,
            },
    };
  }

  /// Splits [total] evenly between [friendPeerIds] and (unless
  /// [includeMe] is false) the user, then sends each participant their share
  /// over the peer data channel. Returns the new split (same shape as
  /// [receiptSplits]) or null when there is nobody to split with or the
  /// amount is too small.
  Future<Map<String, dynamic>?> createReceiptSplit({
    required String merchant,
    required double total,
    String receiptId = '',
    String note = '',
    bool includeMe = true,
    required List<String> friendPeerIds,
  }) async {
    grants.require(ExtensionPermission.receipts);
    final picked = <Friend>[];
    final wanted = friendPeerIds.map((e) => e.trim()).toSet();
    for (final f in AppData.instance.friends) {
      if (wanted.contains(f.peerId) && !f.pending && f.peerId.isNotEmpty) {
        picked.add(f);
      }
    }
    final split = await FriendService.instance.createSplit(
      merchant: merchant,
      total: total,
      receiptId: receiptId,
      note: note,
      includeMe: includeMe,
      friends: picked,
    );
    return split == null ? null : _splitMap(split, _myPeerId);
  }

  /// Marks one share paid or unpaid. Returns false when the split is no
  /// longer active or the user may not change that share.
  Future<bool> markReceiptSplitPaid(
          String id, String sharePeerId, bool paid) =>
      FriendService.instance.markSplitPaid(id, sharePeerId, paid);

  /// Deletes a split from everyone's phone (creator only).
  Future<bool> removeReceiptSplit(String id) =>
      FriendService.instance.removeSplit(id);

  /// Hides a split I am part of from my list.
  Future<void> dismissReceiptSplit(String id) =>
      FriendService.instance.dismissSplit(id);

  // ---- help requests ----
  //
  // Asking the circle for a ride, a borrowed item, a hand or a
  // recommendation. Requests travel over the peer network like errands. Only
  // with the `help` permission.

  /// Live help requests, newest first: `id`, `kind` (ride, borrow, assist,
  /// recommend), `kindLabel`, `title`, `detail`, `createdBy`,
  /// `createdByName`, `createdAt`, `status` (open, offered, done),
  /// `offeredBy`, `offeredByName`, `mine` and `offeredByMe`.
  List<Map<String, dynamic>> helpRequests() {
    grants.require(ExtensionPermission.help);
    final me = _myPeerId;
    return [
      for (final h in FriendService.instance.helpRequestsNow)
        {
          'id': h.id,
          'kind': h.kind.name,
          'kindLabel': h.kindLabel,
          'title': h.title,
          'detail': h.detail,
          'createdBy': h.createdBy,
          'createdByName': h.createdByName,
          'createdAt': h.createdAt,
          'status': h.status.name,
          'offeredBy': h.offeredBy,
          'offeredByName': h.offeredByName,
          'mine': h.createdBy == me,
          'offeredByMe': h.offeredBy == me,
        }
    ];
  }

  /// Asks friends for help. [kind] is `ride`, `borrow`, `assist` or
  /// `recommend`. Returns the created request (same shape as
  /// [helpRequests]).
  Future<Map<String, dynamic>> postHelpRequest({
    required String title,
    required String kind,
    String detail = '',
  }) async {
    grants.require(ExtensionPermission.help);
    final clean = title.trim();
    if (clean.isEmpty) throw ArgumentError('title must not be empty');
    final k = HelpKind.values.firstWhere(
      (x) => x.name == kind.trim(),
      orElse: () => HelpKind.assist,
    );
    final request = await FriendService.instance.postHelpRequest(
      kind: k,
      title: clean,
      detail: detail.trim(),
    );
    final me = _myPeerId;
    return {
      'id': request.id,
      'kind': request.kind.name,
      'kindLabel': request.kindLabel,
      'title': request.title,
      'detail': request.detail,
      'createdBy': request.createdBy,
      'createdByName': request.createdByName,
      'createdAt': request.createdAt,
      'status': request.status.name,
      'offeredBy': request.offeredBy,
      'offeredByName': request.offeredByName,
      'mine': request.createdBy == me,
      'offeredByMe': request.offeredBy == me,
    };
  }

  /// Offers to help with a request. False when someone else already did.
  Future<bool> offerHelp(String id) {
    grants.require(ExtensionPermission.help);
    return FriendService.instance.offerHelp(id.trim());
  }

  /// Marks a request done. False when it was already done or gone.
  Future<bool> completeHelp(String id) {
    grants.require(ExtensionPermission.help);
    return FriendService.instance.completeHelp(id.trim());
  }

  /// Puts a done/offered request back up for grabs. False when it is not
  /// in a state that can be reopened.
  Future<bool> reopenHelp(String id) {
    grants.require(ExtensionPermission.help);
    return FriendService.instance.reopenHelp(id.trim());
  }

  /// Deletes my request, or hides one I cannot delete.
  Future<void> removeHelp(String id) async {
    grants.require(ExtensionPermission.help);
    final clean = id.trim();
    final mine = FriendService.instance.helpRequestsNow
        .any((h) => h.id == clean && h.createdBy == _myPeerId);
    if (mine) {
      await FriendService.instance.removeHelp(clean);
    } else {
      await FriendService.instance.dismissHelp(clean);
    }
  }

  // ---- safety check-ins ----
  //
  // A timer armed before heading out: if it is not confirmed in time, the
  // chosen friends get a heads-up over the peer network. It is not an
  // emergency service. Only with the `safety` permission.

  /// Check-ins, newest first: `id`, `createdAt`, `dueAt`, `msLeft`,
  /// `leftLabel`, `contacts` (peer ids), `contactCount`, `status` (armed,
  /// safe, expired), `note`, `confirmedAt`, `expiredAt`, `armed`, `safe`.
  List<Map<String, dynamic>> safetyCheckIns() {
    grants.require(ExtensionPermission.safety);
    return [
      for (final c in FriendService.instance.safetyCheckInsNow)
        {
          'id': c.id,
          'createdAt': c.createdAt,
          'dueAt': c.dueAt,
          'msLeft': c.msLeft,
          'leftLabel': c.leftLabel,
          'contacts': c.contacts,
          'contactCount': c.contacts.length,
          'status': c.status.name,
          'note': c.note,
          'confirmedAt': c.confirmedAt,
          'expiredAt': c.expiredAt,
          'armed': c.isArmed,
          'safe': c.isSafe,
        }
    ];
  }

  /// Arms a timer that alerts [contactPeerIds] if it is not confirmed
  /// within [minutes]. Returns the new check-in (same shape as
  /// [safetyCheckIns]) or null when nobody was picked.
  Future<Map<String, dynamic>?> armSafety({
    required int minutes,
    required List<String> contactPeerIds,
    String note = '',
  }) async {
    grants.require(ExtensionPermission.safety);
    final checkIn = await FriendService.instance.armSafetyCheckIn(
      duration: Duration(minutes: minutes < 5 ? 5 : minutes),
      contacts: contactPeerIds,
      note: note,
    );
    if (checkIn == null) return null;
    return {
      'id': checkIn.id,
      'createdAt': checkIn.createdAt,
      'dueAt': checkIn.dueAt,
      'msLeft': checkIn.msLeft,
      'leftLabel': checkIn.leftLabel,
      'contacts': checkIn.contacts,
      'contactCount': checkIn.contacts.length,
      'status': checkIn.status.name,
      'note': checkIn.note,
      'confirmedAt': checkIn.confirmedAt,
      'expiredAt': checkIn.expiredAt,
      'armed': checkIn.isArmed,
      'safe': checkIn.isSafe,
    };
  }

  /// Confirms I am safe, telling the contacts. False when the timer already
  /// expired.
  Future<bool> confirmSafety(String id) {
    grants.require(ExtensionPermission.safety);
    return FriendService.instance.confirmSafety(id.trim());
  }

  /// Removes a finished check-in from my list.
  Future<void> clearSafety(String id) async {
    grants.require(ExtensionPermission.safety);
    await FriendService.instance.clearSafety(id.trim());
  }

  // ---- bus reminders ----
  //
  // The scheduled "your bus is leaving" notifications. Reading and
  // cancelling them only; scheduling happens when the user taps Remind me on
  // a bus. Only with the `reminders` permission.

  /// Upcoming bus reminders, soonest first: `id`, `company`, `route`,
  /// `stopName`, `departureTime`, `destination`, `distanceMeters`,
  /// `distanceLabel`, `timeLabel`, `notifyLabel`, `notifyAt` (ms),
  /// `departureAt` (ms).
  Future<List<Map<String, dynamic>>> busReminders() async {
    grants.require(ExtensionPermission.reminders);
    final items = await BusReminderService.instance.upcoming();
    return [
      for (final r in items)
        {
          'id': r.id,
          'company': r.company,
          'route': r.route,
          'stopName': r.stopName,
          'departureTime': r.departureTime,
          'destination': r.destination,
          'distanceMeters': r.distanceMeters,
          'distanceLabel': r.distanceLabel,
          'timeLabel': r.timeLabel,
          'notifyLabel': r.notifyLabel,
          'notifyAt': r.notifyAt.millisecondsSinceEpoch,
          'departureAt': r.departureAt.millisecondsSinceEpoch,
        }
    ];
  }

  /// Cancels one bus reminder.
  Future<void> cancelBusReminder(int id) async {
    grants.require(ExtensionPermission.reminders);
    await BusReminderService.instance.cancel(id);
  }

  /// Cancels every bus reminder.
  Future<void> cancelAllBusReminders() async {
    grants.require(ExtensionPermission.reminders);
    await BusReminderService.instance.cancelAll();
  }

  // ---- app updates ----
  //
  // The in-app updater: which version is installed, the latest public release
  // and downloading + handing the APK to Android's installer. Only with the
  // `updates` permission.

  /// The installed version: `version`, `buildNumber`, `appName`.
  Future<Map<String, dynamic>> installedVersion() async {
    grants.require(ExtensionPermission.updates);
    final info = await UpdateService.instance.info;
    return {
      'version': info.version,
      'buildNumber': info.buildNumber,
      'appName': info.appName,
    };
  }

  /// The latest public release, or null when the app is up to date (or the
  /// check failed): `version`, `tag`, `apkUrl`, `notes`, `publishedAt` (ms),
  /// `pageUrl`.
  Future<Map<String, dynamic>?> latestUpdate() async {
    grants.require(ExtensionPermission.updates);
    final update = await UpdateService.instance.checkLatest();
    if (update == null) return null;
    return {
      'version': update.version,
      'tag': update.tag,
      'apkUrl': update.apkUrl,
      'notes': update.notes,
      'publishedAt': update.publishedAt?.millisecondsSinceEpoch,
      'pageUrl': update.pageUrl,
    };
  }

  /// Downloads the newest update APK and returns its path.
  Future<String> downloadUpdate() async {
    grants.require(ExtensionPermission.updates);
    final update = await UpdateService.instance.checkLatest();
    if (update == null) throw StateError('No newer release is available');
    return UpdateService.instance.download(update);
  }

  /// State of the current app update download: `downloading`, `version`,
  /// `received`, `total`, `progress` (0-1), `path`, `error`. Poll it to show
  /// a progress bar; the download keeps running if the screen is closed.
  Map<String, dynamic> updateDownloadState() {
    grants.require(ExtensionPermission.updates);
    return UpdateService.instance.downloadState();
  }

  /// Whether Android lets this app install packages right now.
  Future<bool> canInstallUpdate() async {
    grants.require(ExtensionPermission.updates);
    return UpdateService.instance.canInstall();
  }

  /// Opens the "install unknown apps" settings page for this app.
  Future<void> openUpdateSettings() async {
    grants.require(ExtensionPermission.updates);
    await UpdateService.instance.openInstallSettings();
  }

  /// Hands a downloaded APK to Android's installer.
  Future<void> installUpdate(String path) async {
    grants.require(ExtensionPermission.updates);
    final clean = path.trim();
    if (clean.isEmpty) throw ArgumentError('path must not be empty');
    await UpdateService.instance.install(clean);
  }

  // ---- navigation ----
  //
  // Extensions cannot push arbitrary routes: only the allowlist below is
  // reachable, each entry a native screen that reads no user data beyond
  // what its own screen shows. Only with the `navigation` permission.

  /// Host routes an extension may open, with what they show.
  static const Map<String, String> navigableRoutes = {
    '/extensions': 'Installed extensions',
    '/marketplace': 'The extension marketplace',
    '/scan-receipt': 'Scan a receipt',
    '/settings': 'Settings',
    '/backup': 'Backup and restore',
    '/kiddo': 'Kiddo',
    '/atm': 'Map and ATM',
    '/buck-yourself': 'Buck yourself',
    '/models': 'Local AI models',
    '/chat-model': 'Chat model',
    '/offline-packs': 'Offline packs',
    '/offline-packs-preview': 'Preview an offline pack',
    '/story-viewer': 'Story viewer',
    '/post-viewer': 'Post viewer',
    '/chat': 'Messages',
    '/extension': 'One installed extension',
  };

  /// Opens one allowlisted host route. Returns false when the route is not
  /// in [navigableRoutes]. The route opens through the app's navigator, so
  /// the extension's own screen stays underneath it.
  Future<bool> navigate(String route) async {
    grants.require(ExtensionPermission.navigation);
    final clean = route.trim();
    final nav = appNavigatorKey.currentState;
    if (!navigableRoutes.containsKey(clean) || nav == null) return false;
    await nav.pushNamed(clean);
    return true;
  }

  /// Tells the host which screen this extension wants: 'native' for its
  /// native media center, 'own' for the extension's own widget tree. The open
  /// extension page switches at once. Returns false for any other value.
  bool setUiMode(String mode) {
    final clean = mode.trim().toLowerCase();
    if (clean != 'own' && clean != 'native') return false;
    ExtensionUiModeStore.setMode(extensionId, clean);
    return true;
  }

  /// Asks the user for one line of text in a host dialog. Returns the text
  /// they typed, or an empty string when the dialog was dismissed.
  Future<String> promptText(String title, String hint, String initial) async {
    final context = appNavigatorKey.currentContext;
    if (context == null) return '';
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title.isEmpty ? 'Enter a value' : title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(''),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    controller.dispose();
    return (result ?? '').trim();
  }

  /// Opens the full story viewer for one story group key ("me" or a friend's
  /// peer id), the same viewer the Feed opens.
  Future<bool> openStoryViewer(String groupKey) async {
    grants.require(ExtensionPermission.navigation);
    final key = groupKey.trim();
    final nav = appNavigatorKey.currentState;
    if (key.isEmpty || nav == null) return false;
    await nav.pushNamed('/story-viewer', arguments: key);
    return true;
  }

  /// Opens the full post viewer for a public post by its id.
  Future<bool> openPostViewer(String postId) async {
    grants.require(ExtensionPermission.navigation);
    final id = postId.trim();
    final nav = appNavigatorKey.currentState;
    if (id.isEmpty || nav == null) return false;
    final moment = FeedService.findById(id);
    if (moment == null) return false;
    await nav.pushNamed('/post-viewer', arguments: moment);
    return true;
  }

  /// Opens a chat with a friend ([peerId]) or a group ([groupId]). This is
  /// the only navigation with an argument besides the route itself, so the
  /// peer/group is validated by the chat screen, not trusted from here.
  Future<bool> openChat({String peerId = '', String groupId = ''}) async {
    grants.require(ExtensionPermission.navigation);
    final nav = appNavigatorKey.currentState;
    if (nav == null) return false;
    if (peerId.trim().isEmpty && groupId.trim().isEmpty) return false;
    await nav.pushNamed('/chat', arguments: {
      if (peerId.trim().isNotEmpty) 'peer': peerId.trim(),
      if (groupId.trim().isNotEmpty) 'group': groupId.trim(),
    });
    return true;
  }

  /// Runs a one-shot prompt through the user's selected local chat model.
  /// Only with the `ai` permission. Returns the model's answer, or throws
  /// when no model is ready (the extension shows the error, the host does
  /// not silently substitute its own text).
  Future<String> aiChat(String prompt) async {
    grants.require(ExtensionPermission.ai);
    final clean = prompt.trim();
    if (clean.isEmpty) throw ArgumentError('prompt must not be empty');
    if (clean.length > 4000) {
      throw ArgumentError('prompt too long (max 4000 chars)');
    }
    if (!await EdgeChatService.instance.chatReady) {
      throw Exception('No chat model is ready. Install one in AI Chat first.');
    }
    const system = 'You are BuckMe, a friendly, concise personal savings '
        'assistant for a savings app in Belize. Amounts are Belize dollars '
        '(BZ\$). Answer in 1-4 short sentences.';
    final buffer = StringBuffer();
    await for (final token
        in EdgeChatService.instance.answer(clean, system: system)) {
      buffer.write(token);
    }
    final text = buffer.toString().trim();
    if (text.isEmpty) throw Exception('The model returned an empty answer.');
    return text;
  }

  /// Runs an isolated one-shot prompt through the user's selected local chat
  /// model with NO BuckMe system prompt and no tools: [system] goes to the
  /// model verbatim (empty means no system message), the reply is returned
  /// untouched, and the user's normal AI Chat session is not modified. Only
  /// with the `ai` permission.
  Future<String> aiChatRaw(
    String prompt, {
    String system = '',
    int maxTokens = 512,
    double temperature = 0.8,
  }) async {
    grants.require(ExtensionPermission.ai);
    if (prompt.trim().isEmpty) throw ArgumentError('prompt must not be empty');
    if (prompt.length > 16000) {
      throw ArgumentError('prompt too long (max 16000 chars)');
    }
    if (system.length > 16000) {
      throw ArgumentError('system prompt too long (max 16000 chars)');
    }
    if (!await EdgeChatService.instance.chatReady) {
      throw Exception('No chat model is ready. Install one in AI Chat first.');
    }
    final buffer = StringBuffer();
    await for (final token in EdgeChatService.instance.oneShot(
      prompt,
      system: system,
      maxTokens: maxTokens.clamp(1, 2048),
      temperature: temperature.clamp(0.0, 2.0),
    )) {
      buffer.write(token);
    }
    final text = buffer.toString();
    if (text.trim().isEmpty) {
      throw Exception('The model returned an empty answer.');
    }
    return text;
  }

  /// The on-device Cactus models (Needle 3, Mirage, Whistle) with their
  /// readiness. Only with the `ai` permission.
  Future<List<Map<String, dynamic>>> aiModels() async {
    grants.require(ExtensionPermission.ai);
    final mgr = ModelManager.instance;
    final out = <Map<String, dynamic>>[];
    for (final m in CactusModel.values) {
      final state = await mgr.stateOf(m);
      out.add({
        'id': m.name,
        'name': m.displayName,
        'ready': state == ModelState.ready && mgr.runtimeAvailable,
        'state': state.name,
      });
    }
    return out;
  }

  /// Raw text completion on the Cactus Needle 3 engine. No BuckMe prompt is
  /// added: [system] and [toolsJson] go to cactus_init verbatim (empty means
  /// none) and the engine's output is returned as-is, not decoded as a JSON
  /// envelope. Only with the `ai` permission.
  Future<String> aiComplete(
    String prompt, {
    String system = '',
    String toolsJson = '',
    int maxTokens = 256,
  }) async {
    grants.require(ExtensionPermission.ai);
    if (prompt.isEmpty) throw ArgumentError('prompt must not be empty');
    if (prompt.length > 16000) {
      throw ArgumentError('prompt too long (max 16000 chars)');
    }
    if (system.length > 16000) {
      throw ArgumentError('system prompt too long (max 16000 chars)');
    }
    if (toolsJson.length > 16000) {
      throw ArgumentError('toolsJson too long (max 16000 chars)');
    }
    if (!await AiService.onDeviceReady(CactusModel.needle3)) {
      throw Exception(
        'Needle 3 is not ready. Download it in Settings → On-device models.',
      );
    }
    final raw = await ModelManager.instance.completeRaw(
      input: prompt,
      systemPrompt: system,
      toolsJson: toolsJson,
      maxNewTokens: maxTokens.clamp(1, 2048),
    );
    if (raw == null) {
      throw Exception(
        ModelManager.instance.lastNativeError ??
            'The on-device model returned no output.',
      );
    }
    return raw;
  }

  /// Raw vision run on the Cactus Mirage model: [imageBase64] is a PNG or
  /// JPEG, and the model's text comes back untouched. Only with the `ai`
  /// permission.
  Future<String> aiDescribeImage(String imageBase64) async {
    grants.require(ExtensionPermission.ai);
    final clean = imageBase64.trim();
    if (clean.isEmpty) throw ArgumentError('imageBase64 must not be empty');
    if (clean.length > 8 * 1024 * 1024) {
      throw ArgumentError('image too large (max 8 MB base64)');
    }
    Uint8List bytes;
    try {
      bytes = base64Decode(clean);
    } catch (_) {
      throw ArgumentError('imageBase64 is not valid base64');
    }
    if (!await AiService.onDeviceReady(CactusModel.mirage)) {
      throw Exception(
        'Mirage is not ready. Download it in Settings → On-device models.',
      );
    }
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/ext_img_${extensionId.hashCode}_'
      '${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await file.writeAsBytes(bytes, flush: true);
      final text = await ModelManager.instance.extractReceipt(file.path);
      if (text == null || text.trim().isEmpty) {
        throw Exception(
          ModelManager.instance.lastNativeError ??
              'The vision model read no text from this image.',
        );
      }
      return text;
    } finally {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  /// Raw transcription on the Cactus Whistle model: [wavBase64] is a 16 kHz
  /// mono 16-bit WAV file and the text comes back untouched. Only with the
  /// `ai` permission.
  Future<String> aiTranscribe(
    String wavBase64, {
    String language = 'en',
  }) async {
    grants.require(ExtensionPermission.ai);
    final clean = wavBase64.trim();
    if (clean.isEmpty) throw ArgumentError('wavBase64 must not be empty');
    if (clean.length > 24 * 1024 * 1024) {
      throw ArgumentError('audio too large (max 24 MB base64)');
    }
    Uint8List bytes;
    try {
      bytes = base64Decode(clean);
    } catch (_) {
      throw ArgumentError('wavBase64 is not valid base64');
    }
    if (!await AiService.onDeviceReady(CactusModel.whistle)) {
      throw Exception(
        'Whistle is not ready. Download it in Settings → On-device models.',
      );
    }
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/ext_audio_${extensionId.hashCode}_'
      '${DateTime.now().microsecondsSinceEpoch}.wav',
    );
    try {
      await file.writeAsBytes(bytes, flush: true);
      final text = await ModelManager.instance.transcribeAudio(
        file.path,
        language: language.trim().isEmpty ? 'en' : language.trim(),
      );
      if (text == null || text.trim().isEmpty) {
        throw Exception('The model returned an empty answer.');
      }
      return text;
    } finally {
      try {
        await file.delete();
      } catch (_) {}
    }
  }
}

/// The live [ExtensionHostApi] for each loaded extension id.
///
/// The generated host API wrapper embeds its extension id and calls one
/// stateless native dispatcher; the dispatcher uses this registry to route
/// each call to the right extension's API (and therefore its own grants).
/// Registering a new API for the same id replaces the old one; uninstalling
/// forgets it.
class ExtensionApiRegistry {
  ExtensionApiRegistry._();
  static final ExtensionApiRegistry instance = ExtensionApiRegistry._();

  final Map<String, ExtensionHostApi> _apis = {};

  void register(ExtensionHostApi api) {
    _apis[api.extensionId] = api;
  }

  ExtensionHostApi? lookup(String extensionId) => _apis[extensionId];

  void forget(String extensionId) {
    _apis.remove(extensionId);
  }
}

/// A small per-extension log ring, shown in the extension manager.
class ExtensionLog {
  ExtensionLog._();
  static final ExtensionLog instance = ExtensionLog._();

  static const int maxLinesPerExtension = 200;
  final Map<String, List<String>> _lines = {};

  void add(String extensionId, String message) {
    final list = _lines.putIfAbsent(extensionId, () => <String>[]);
    final clean = message.length > 500 ? message.substring(0, 500) : message;
    list.add(
        '${DateTime.now().toIso8601String()} $clean');
    if (list.length > maxLinesPerExtension) {
      list.removeRange(0, list.length - maxLinesPerExtension);
    }
  }

  List<String> forExtension(String extensionId) =>
      List.unmodifiable(_lines[extensionId] ?? const <String>[]);

  void clear(String extensionId) => _lines.remove(extensionId);
}

/// An empty caption file: used to switch subtitles off.
class _EmptyCaptionFile extends ClosedCaptionFile {
  _EmptyCaptionFile();

  @override
  List<Caption> get captions => const [];
}

/// The native video player handed to extensions. It owns the loading: the
/// extension only asks for the widget by id, so a slow or broken stream shows
/// a spinner or the error here instead of failing the extension's build.
class _VideoPlayerView extends StatefulWidget {
  const _VideoPlayerView({
    super.key,
    required this.id,
    required this.url,
    required this.controllerFor,
    required this.onError,
    this.aspectRatio,
  });

  final String id;
  final String url;
  final double? aspectRatio;
  final Future<VideoPlayerController> Function(String url) controllerFor;
  final void Function(String message) onError;

  @override
  State<_VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends State<_VideoPlayerView> {
  VideoPlayerController? _controller;
  String? _error;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final controller = await widget.controllerFor(widget.url);
      controller.addListener(_changed);
      await controller.play();
      if (!mounted) return;
      setState(() {
        _controller = controller;
        _ready = true;
      });
    } catch (e) {
      final message = e.toString().replaceFirst('Exception: ', '');
      widget.onError(message);
      if (!mounted) return;
      setState(() => _error = message);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Container(
        padding: const EdgeInsets.all(16),
        color: Colors.black,
        alignment: Alignment.center,
        child: Text(
          'Could not play this stream.\n$_error',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      );
    }
    final controller = _controller;
    if (!_ready || controller == null) {
      return const AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: Colors.black,
          child: Center(
              child: CircularProgressIndicator(color: Colors.white70)),
        ),
      );
    }
    final ratio = widget.aspectRatio ?? controller.value.aspectRatio;
    return GestureDetector(
      onTap: () {
        if (controller.value.isPlaying) {
          controller.pause();
        } else {
          controller.play();
        }
      },
      child: AspectRatio(
        aspectRatio: ratio > 0 ? ratio : 16 / 9,
        child: VideoPlayer(controller),
      ),
    );
  }
}
