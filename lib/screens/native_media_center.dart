// Native media center: the CloudStream phone screens built with Flutter, fed
// by a provider extension through its mediaOp JSON contract.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:buckme_savings/extensions/free_access.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/online_access.dart';
import 'package:buckme_savings/models/media_link.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/runtime.dart';
import 'package:buckme_savings/screens/cloudstream_player.dart';
import 'package:buckme_savings/services/media_push_bus.dart';
import 'package:buckme_savings/services/media_downloads.dart';
import 'package:buckme_savings/services/media_settings.dart';
import 'package:buckme_savings/services/extension_task_service.dart';
import 'package:buckme_savings/services/extension_update_service.dart';

// ---- CloudStream palette and measurements ----

const Color _primary = Color(0xFFE53935);
const Color _grayBg = Color(0xFF2B2C30);
// Pitch black: every media screen (home, details, search, library, settings)
// sits on black, only chrome bars and boxes use the gray shades.
const Color _blackBg = Color(0xFF000000);
const Color _iconGray = Color(0xFF1C1C20);
const Color _boxItem = Color(0xFF161616);
const Color _text = Color(0xFFE9EAEE);
const Color _grayText = Color(0xFF9BA0A4);
const Color _white = Color(0xFFFFFFFF);
const Color _shimmer = Color(0xFFDCDCDC); // used with low alpha

const double _radius = 10;
const double _posterW = 114;
const double _posterH = 180;

const TextStyle _headerStyle = TextStyle(
    color: _text, fontSize: 18, fontWeight: FontWeight.bold, height: 1.2);
const TextStyle _titleStyle = TextStyle(
    color: _text, fontSize: 20, fontWeight: FontWeight.bold, height: 1.2);
const TextStyle _bodyStyle = TextStyle(color: _text, fontSize: 15, height: 1.35);
const TextStyle _mutedStyle = TextStyle(color: _grayText, fontSize: 15, height: 1.35);

const List<String> _watchTypes = [
  'Watching',
  'Completed',
  'On-Hold',
  'Dropped',
  'Plan to Watch',
];

// ---- models ----

class _MediaTitle {
  const _MediaTitle({
    required this.name,
    required this.url,
    required this.providerId,
    required this.providerName,
    this.posterUrl = '',
    this.score = '',
    this.episode = '',
    this.quality = '',
    this.isDub = false,
    this.isSub = false,
    this.type = '',
  });

  final String name;
  final String url;
  final String providerId;
  final String providerName;
  final String posterUrl;
  final String score;
  final String episode;
  final String quality;
  final bool isDub;
  final bool isSub;
  final String type;

  factory _MediaTitle.fromLibrary(Map<String, dynamic> e) => _MediaTitle(
        name: (e['name'] ?? '').toString(),
        url: (e['url'] ?? '').toString(),
        providerId: (e['providerId'] ?? '').toString(),
        providerName: (e['provider'] ?? '').toString(),
        posterUrl: (e['poster'] ?? '').toString(),
        score: (e['score'] ?? '').toString(),
        episode: (e['episode'] ?? '').toString(),
        quality: (e['quality'] ?? '').toString(),
        type: (e['type'] ?? '').toString(),
      );

  factory _MediaTitle.fromMap(Map<String, dynamic> m) => _MediaTitle(
        name: (m['name'] ?? '').toString(),
        url: (m['url'] ?? '').toString(),
        providerId: (m['providerId'] ?? '').toString(),
        providerName: (m['providerName'] ?? '').toString(),
        posterUrl: (m['posterUrl'] ?? '').toString(),
        score: (m['score'] ?? '').toString(),
        episode: (m['episode'] ?? '').toString(),
        quality: (m['quality'] ?? '').toString(),
        isDub: m['isDub'] == true,
        isSub: m['isSub'] == true,
        type: (m['type'] ?? '').toString(),
      );
}

class _Entry {
  const _Entry({
    required this.name,
    this.subtitle = '',
    this.data = '',
    this.url = '',
    this.audio = '',
  });

  final String name;
  final String subtitle;
  final String data;
  final String url;

  /// Explicit audio track from the provider ("sub"/"dub"), when it sets one.
  final String audio;

  factory _Entry.fromMap(Map<String, dynamic> m) => _Entry(
        name: (m['name'] ?? '').toString(),
        subtitle: (m['subtitle'] ?? '').toString(),
        data: (m['data'] ?? '').toString(),
        url: (m['url'] ?? '').toString(),
        audio: (m['audio'] ?? '').toString(),
      );
}

/// Episodes of a TV title grouped by season, from the flat `S<n>E<m>` list
/// the extension returns.
class _SeasonGroup {
  const _SeasonGroup({required this.episodes, required this.title});

  final List<_Entry> episodes;
  final String title;
}

/// The audio track an entry belongs to ("Sub", "Dub", ...), or '' when the
/// provider doesn't mark one. Prefers the explicit `audio` field and falls
/// back to the marker providers put in entry names, e.g. "Ep 1 · Sub".
String _audioOf(_Entry entry) {
  final explicit = entry.audio.trim();
  if (explicit.isNotEmpty) {
    final lower = explicit.toLowerCase();
    if (lower == 'sub' || lower == 'subbed' || lower == 'subtitle') {
      return 'Sub';
    }
    if (lower == 'dub' || lower == 'dubbed') return 'Dub';
    return explicit;
  }
  return _audioMarkerOf(entry.name);
}

const String _audioNamePattern =
    r'(?:(?:eng|english|jpn|japanese|hindi|tam|tamil|tel|telugu|multi(?:\s+audio)?)\s+)?';

final RegExp _audioTail = RegExp(
  r'(?:[\s·•|\-–—:/(\[]\s*)' +
      _audioNamePattern +
      r'(subbed|sub|dubbed|dub)\s*[)\]]?\s*$',
  caseSensitive: false,
);

final RegExp _audioHead = RegExp(
  r'^\s*(subbed|sub|dubbed|dub)\s*[:\-–—|]\s*',
  caseSensitive: false,
);

String _audioMarkerOf(String name) {
  final tail = _audioTail.firstMatch(name);
  if (tail != null) return _normalizeAudio(tail.group(1) ?? '');
  final head = _audioHead.firstMatch(name);
  if (head != null) return _normalizeAudio(head.group(1) ?? '');
  return '';
}

String _normalizeAudio(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower == 'sub' || lower == 'subbed') return 'Sub';
  if (lower == 'dub' || lower == 'dubbed') return 'Dub';
  return raw.trim();
}

/// Removes the audio marker from an entry name so the episode list reads
/// cleanly once the Sub/Dub filter is selected ("Ep 1 · Sub" -> "Ep 1").
String _stripAudioMarker(String name) {
  final stripped = name
      .replaceFirst(
        RegExp(
          r'\s*(?:[·•|\-–—:/(\[]\s*)' +
              _audioNamePattern +
              r'(?:subbed|sub|dubbed|dub)\s*[)\]]?\s*$',
          caseSensitive: false,
        ),
        '',
      )
      .replaceFirst(
        RegExp(
          r'^\s*(?:subbed|sub|dubbed|dub)\s*[:\-–—|]\s*',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  return stripped.isEmpty ? name.trim() : stripped;
}

/// Distinct audio tracks offered by [entries], in the order the provider
/// listed them (usually Sub then Dub).
List<String> _audioOptions(List<_Entry> entries) {
  final out = <String>[];
  for (final entry in entries) {
    final audio = _audioOf(entry);
    if (audio.isNotEmpty && !out.contains(audio)) out.add(audio);
  }
  return out;
}

int _seasonOf(_Entry entry) {
  final name = _stripAudioMarker(entry.name);
  final se = RegExp(r'^S(\d+)\s*E\d+', caseSensitive: false).firstMatch(name);
  if (se != null) return int.tryParse(se.group(1) ?? '') ?? 0;
  final word =
      RegExp(r'^Season\s*(\d+)\b', caseSensitive: false).firstMatch(name);
  if (word != null) return int.tryParse(word.group(1) ?? '') ?? 0;
  final cross = RegExp(r'^(\d+)\s*[xX]\s*\d+\b').firstMatch(name);
  if (cross != null) return int.tryParse(cross.group(1) ?? '') ?? 0;
  return 0;
}

/// Groups [entries] by season for a TV title, or returns a single list for a
/// movie. Providers list seasons in order, so the first-seen order is kept.
List<_SeasonGroup> _seasonGroupsOf(List<_Entry> entries, bool groupBySeason) {
  if (!groupBySeason || entries.isEmpty) {
    return [_SeasonGroup(episodes: entries, title: 'Episodes')];
  }
  final groups = <int, List<_Entry>>{};
  final order = <int>[];
  for (final entry in entries) {
    final number = _seasonOf(entry);
    if (groups.containsKey(number)) {
      groups[number]!.add(entry);
    } else {
      groups[number] = <_Entry>[entry];
      order.add(number);
    }
  }
  return [
    for (final number in order)
      _SeasonGroup(
        episodes: groups[number]!,
        title: number <= 0 ? 'Episodes' : 'Season $number',
      ),
  ];
}

class _TitleDetails {
  const _TitleDetails({
    required this.description,
    required this.posterUrl,
    required this.type,
    required this.year,
    required this.score,
    required this.status,
    required this.tags,
    required this.cast,
    required this.trailerUrl,
    required this.entries,
  });

  final String description;
  final String posterUrl;
  final String type;
  final String year;
  final String score;
  final String status;
  final List<String> tags;
  final List<String> cast;
  final String trailerUrl;
  final List<_Entry> entries;

  factory _TitleDetails.fromMap(Map<String, dynamic> m) => _TitleDetails(
        description: (m['description'] ?? '').toString(),
        posterUrl: (m['posterUrl'] ?? '').toString(),
        type: (m['type'] ?? '').toString(),
        year: (m['year'] ?? '').toString(),
        score: (m['score'] ?? '').toString(),
        status: (m['status'] ?? '').toString(),
        tags: _strList(m['tags']),
        cast: _strList(m['cast']),
        trailerUrl: (m['trailerUrl'] ?? '').toString(),
        entries: [
          for (final e in _mapList(m['entries'])) _Entry.fromMap(e),
        ],
      );
}

List<String> _strList(Object? raw) => [
      if (raw is List)
        for (final item in raw)
          if (item.toString().isNotEmpty) item.toString(),
    ];

List<Map<String, dynamic>> _mapList(Object? raw) => [
      if (raw is List)
        for (final item in raw)
          if (item is Map) Map<String, dynamic>.from(item),
    ];

class _ProviderInfo {
  const _ProviderInfo({
    required this.id,
    required this.name,
    required this.description,
    this.type = '',
  });

  final String id;
  final String name;
  final String description;

  /// The content type group shown in the provider sheet (Movies, Anime, ...).
  final String type;

  factory _ProviderInfo.fromMap(Map<String, dynamic> m) => _ProviderInfo(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        description: (m['description'] ?? '').toString(),
        type: (m['type'] ?? '').toString(),
      );
}



// ---- screen ----

class NativeMediaCenterScreen extends StatefulWidget {
  const NativeMediaCenterScreen({
    super.key,
    required this.manifest,
    required this.sources,
    required this.grants,
    this.showBack = false,
    this.callOverride,
    this.initialRequest,
    this.onSignOut,
    this.onExtensionUpdated,
  });

  final ExtensionManifest manifest;
  final Map<String, String> sources;
  final ExtensionGrants grants;
  final bool showBack;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? callOverride;
  final MediaOpenRequest? initialRequest;

  /// Clears this extension's stored access code and returns to its access
  /// gate. Supplied by the host extension screen.
  final Future<void> Function()? onSignOut;

  /// Called after this extension has been successfully updated, so the host
  /// screen can load the new bundle without an app restart.
  final Future<void> Function()? onExtensionUpdated;

  @override
  State<NativeMediaCenterScreen> createState() => _NativeMediaCenterScreenState();
}

class _NativeMediaCenterScreenState extends State<NativeMediaCenterScreen> {
  final List<_ProviderInfo> _providers = [];
  int _provider = 0;
  int _tab = 0;
  bool _loadingProviders = true;
  String? _providerError;
  bool _initialRequestHandled = false;

  // Online subscription state. Null for free (no-access) extensions, which
  // keep working exactly as before.
  ExtensionOnlineSession? _onlineSession;
  ExtensionOnlinePhase _onlinePhase = ExtensionOnlinePhase.verifying;
  String _onlineMessage = '';
  bool _wasOnlineVerified = true;

  bool get _onlineRequired =>
      widget.manifest.access != null && !ExtensionFreeAccess.free;

  bool get _onlineReady {
    if (!_onlineRequired) return true;
    if (_onlineSession == null) return false;
    return _onlinePhase == ExtensionOnlinePhase.verified;
  }

  /// The extension bundle sources, refreshed from the installed extension so
  /// an auto-update is used as soon as this screen opens.
  late Map<String, String> _sources = widget.sources;

  // Which providers are enabled for search, and which one is active: one
  // saved state shown by both the provider picker and the search filter.
  final List<bool> _providersOn = [];
  String _savedProviderId = '';
  final Set<String> _providersOff = <String>{};

  // Content-type filters (Movies, Series, Anime, ...), shared by the
  // provider sheet, the search screen and the home rows.
  final List<bool> _typesOn = [true, true, true, true, true, true, true];

  String get _typesKey => 'native_media_types_${widget.manifest.id}';

  // Library, persisted under the extension's own key.
  final List<Map<String, dynamic>> _favorites = [];
  final Map<String, int> _resume = {};
  final Map<String, int> _resumeDuration = {};
  // The card shown for a resume entry when it is not a bookmark.
  final Map<String, Map<String, dynamic>> _resumeTitles = {};
  // Watched fraction (0-1) per episode key (entry data, name or url), so
  // the details screen shows per-episode progress rings like CloudStream.
  final Map<String, double> _episodeProgress = {};
  final Map<String, String> _status = {};
  // The title the player was last opened for, so its progress can be filed
  // under a card.
  _MediaTitle? _lastPlayedTitle;
  // Saved episode key per title url, so details can offer "Continue watching".
  final Map<String, String> _resumeEntry = {};

  Future<void> _saveLibrary() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          'native_media_library_${widget.manifest.id}',
          jsonEncode({
            'favorites': _favorites,
            'resume': _resume,
            'resumeDuration': _resumeDuration,
            'resumeTitles': _resumeTitles,
            'resumeEntry': _resumeEntry,
            'episodeProgress': _episodeProgress,
            'status': _status,
            'providerId': _providers.isEmpty ? _savedProviderId : _providers[_provider].id,
            'providersOff': <String>[
              for (var i = 0; i < _providers.length; i++)
                if (i >= _providersOn.length || !_providersOn[i]) _providers[i].id,
            ],
          }));
    } catch (_) {}
  }

  Future<void> _loadLibrary() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('native_media_library_${widget.manifest.id}');
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final favorites = _mapList(decoded['favorites']);
      final resume = decoded['resume'];
      final resumeDuration = decoded['resumeDuration'];
      final resumeTitles = decoded['resumeTitles'];
      final status = decoded['status'];
      final providerId = decoded['providerId'];
      final providersOff = decoded['providersOff'];
      if (!mounted) return;
      setState(() {
        if (providerId is String) _savedProviderId = providerId;
        if (providersOff is List) {
          _providersOff
            ..clear()
            ..addAll([for (final id in providersOff) id.toString()]);
        }
        _favorites
          ..clear()
          ..addAll(favorites);
        _resume.clear();
        if (resume is Map) {
          for (final e in resume.entries) {
            if (e.value is num) _resume[e.key.toString()] = (e.value as num).toInt();
          }
        }
        _resumeDuration.clear();
        if (resumeDuration is Map) {
          for (final e in resumeDuration.entries) {
            if (e.value is num) {
              _resumeDuration[e.key.toString()] = (e.value as num).toInt();
            }
          }
        }
        _resumeTitles.clear();
        if (resumeTitles is Map) {
          for (final e in resumeTitles.entries) {
            if (e.value is Map) {
              _resumeTitles[e.key.toString()] =
                  Map<String, dynamic>.from(e.value as Map);
            }
          }
        }
        _episodeProgress.clear();
        final episodeProgress = decoded['episodeProgress'];
        if (episodeProgress is Map) {
          for (final e in episodeProgress.entries) {
            if (e.value is num) {
              _episodeProgress[e.key.toString()] =
                  (e.value as num).toDouble().clamp(0.0, 1.0);
            }
          }
        }
        _resumeEntry.clear();
        final resumeEntry = decoded['resumeEntry'];
        if (resumeEntry is Map) {
          for (final e in resumeEntry.entries) {
            _resumeEntry[e.key.toString()] = e.value.toString();
          }
        }
        _status.clear();
        if (status is Map) {
          for (final e in status.entries) {
            _status[e.key.toString()] = e.value.toString();
          }
        }
      });
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _call(Map<String, dynamic> request) async {
    if (!_onlineReady) {
      throw StateError('Online subscription verification is required.');
    }
    if (widget.callOverride != null) return widget.callOverride!(request);
    final raw = await ExtensionRuntime.instance.invokeMedia(
      manifest: widget.manifest,
      sources: _sources,
      grants: widget.grants,
      requestJson: jsonEncode(request),
    );
    if (raw.trim().isEmpty) {
      return <String, dynamic>{'error': 'the extension returned nothing'};
    }
    final decoded = jsonDecode(raw);
    return decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};
  }

  Future<void> _loadProviders() async {
    // An online subscription extension must not contact providers at all
    // until the portal has verified the subscription.
    if (!_onlineReady) return;
    if (!_loadingProviders) {
      setState(() {
        _loadingProviders = true;
        _providerError = null;
      });
    }
    try {
      final res = await _call({'op': 'providers'});
      final list = _mapList(res['providers']);
      if (list.isEmpty) {
        debugPrint('providers empty: $res');
        final rawError = res['error']?.toString() ?? '';
        final detail = rawError.isEmpty
            ? ''
            : ': ${rawError.length > 240 ? rawError.substring(0, 240) : rawError}';
        setState(() {
          _loadingProviders = false;
          _providerError = 'No providers available$detail';
        });
        return;
      }
      if (!mounted) return;
      setState(() {
        _providers
          ..clear()
          ..addAll(list.map(_ProviderInfo.fromMap));
        var saved = _providers.indexWhere((p) => p.id == _savedProviderId);
        // The old bundled BytArch entry is now split by type: keep the user
        // on the movies entry instead of falling back to the first provider.
        if (saved < 0 && _savedProviderId == 'eclipsia') {
          saved = _providers.indexWhere((p) => p.id == 'eclipsia_movies');
        }
        _provider = saved < 0 ? 0 : saved;
        _providersOn
          ..clear()
          ..addAll([
            for (final provider in _providers)
              !_providersOff.contains(provider.id)
          ]);
        _loadingProviders = false;
      });
      _maybeOpenInitialRequest();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingProviders = false;
        _providerError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  void initState() {
    super.initState();
    // Use the newest installed bundle (an auto-update may have replaced the
    // one this screen was opened with).
    final installed = ExtensionManager.instance.byId(widget.manifest.id);
    if (installed != null && installed.sources.isNotEmpty) {
      _sources = installed.sources;
    }
    _loadLibrary();
    unawaited(_loadTypes());
    if (_onlineRequired) {
      final session = ExtensionOnlineAccess.instance
          .sessionFor(widget.manifest.id);
      _onlineSession = session;
      if (session != null) {
        _onlinePhase = session.phase;
        _onlineMessage = session.message;
        _wasOnlineVerified = session.isVerified;
        session.addListener(_onOnlineChanged);
      } else {
        _wasOnlineVerified = false;
      }
      _loadingProviders = false;
      if (_onlineReady) {
        // Avoid setState during initState: _loadProviders only calls it when
        // it has to flip the loading flag itself.
        _loadingProviders = true;
        unawaited(_loadProviders());
      }
    } else {
      _loadProviders();
    }
  }

  @override
  void dispose() {
    _onlineSession?.removeListener(_onOnlineChanged);
    super.dispose();
  }

  void _onOnlineChanged() {
    final session = _onlineSession;
    if (!mounted || session == null) return;
    final phase = session.phase;
    final message = session.message;
    if (phase == _onlinePhase && message == _onlineMessage) return;
    final wasVerified = _wasOnlineVerified;
    final nowVerified = phase == ExtensionOnlinePhase.verified;
    _wasOnlineVerified = nowVerified;
    setState(() {
      _onlinePhase = phase;
      _onlineMessage = message;
      if (!nowVerified) {
        // Drop the provider UI so nothing loaded from providers stays usable.
        _providers.clear();
        _loadingProviders = false;
        _providerError = null;
      }
    });
    if (!nowVerified) {
      // Close any title/player page pushed above this screen: only the
      // downloads view may stay open while the subscription is not verified.
      final route = ModalRoute.of(context);
      if (route != null) {
        Navigator.of(context).popUntil((r) => r == route);
      }
    } else if (!wasVerified) {
      unawaited(_loadProviders());
    }
  }

  Future<void> _loadTypes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_typesKey);
      if (raw == null) return;
      final list = jsonDecode(raw);
      if (list is! List || list.length != _typesOn.length) return;
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _typesOn.length; i++) {
          _typesOn[i] = list[i] == true;
        }
      });
    } catch (_) {}
  }

  Future<void> _saveTypes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_typesKey, jsonEncode(_typesOn));
    } catch (_) {}
  }

  void _openTitle(_MediaTitle title, {bool autoPlay = false}) {
    // A saved library card can carry a provider id from an older extension
    // (for example the bundled BytArch before it was split): fall back to the
    // selected provider so the card still opens.
    var resolved = title;
    if (_providers.isNotEmpty &&
        !_providers.any((p) => p.id == title.providerId)) {
      final provider = _providers[_provider];
      resolved = _MediaTitle(
        name: title.name,
        url: title.url,
        providerId: provider.id,
        providerName: provider.name,
        posterUrl: title.posterUrl,
        score: title.score,
        episode: title.episode,
        quality: title.quality,
        isDub: title.isDub,
        isSub: title.isSub,
        type: title.type,
      );
    }
    title = resolved;
    _lastPlayedTitle = title;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _NativeTitleScreen(
        title: title,
        extensionId: widget.manifest.id,
        call: _call,
        initialSaved: _isFavorite(title.url),
        initialStatus: _status[title.url] ?? '',
        initialResume: _resume[title.url] ?? 0,
        initialResumeEntry: _resumeEntry[title.url] ?? '',
        episodeProgress: _episodeProgress,
        onEpisodeProgress: (key, fraction) {
          _episodeProgress[key] = fraction;
          _saveLibrary();
        },
        onResumeEntryChanged: (key) {
          if (key.isEmpty) {
            _resumeEntry.remove(title.url);
          } else {
            _resumeEntry[title.url] = key;
          }
          _saveLibrary();
        },
        onToggleFavorite: (t) => _setFavorite(t, !_isFavorite(t.url)),
        onStatusChanged: (url, status) {
          final existing = _favorites.where((e) => e['url'] == url);
          final source = existing.isNotEmpty
              ? _MediaTitle.fromLibrary(existing.first)
              : title;
          _setStatusForTitle(source, status);
        },
        onResumeChanged: _setResume,
        onSearch: (query) {
          Navigator.of(context).pop();
          setState(() {
            _tab = 1;
            _searchSeed++;
            _searchInitial = query;
          });
        },
        autoPlay: autoPlay,
      ),
    ));
  }

  int _searchSeed = 0;
  String _searchInitial = '';

  void _maybeOpenInitialRequest() {
    final request = widget.initialRequest;
    if (_initialRequestHandled || request == null || _providers.isEmpty) {
      return;
    }
    _initialRequestHandled = true;
    var index = 0;
    for (var i = 0; i < _providers.length; i++) {
      if (_providers[i].id == request.providerId) {
        index = i;
        break;
      }
    }
    final provider = _providers[index];
    if (index != _provider) setState(() => _provider = index);
    final title = _MediaTitle(
      name: request.name.isEmpty ? request.url : request.name,
      url: request.url,
      providerId: provider.id,
      providerName: provider.name,
      posterUrl: request.poster,
      type: request.type,
      score: request.score,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _openTitle(title, autoPlay: request.play);
    });
  }

  bool _isFavorite(String url) => _favorites.any((e) => e['url'] == url);

  void _setFavorite(_MediaTitle t, bool favorite) {
    setState(() {
      final exists = _favorites.any((e) => e['url'] == t.url);
      if (favorite) {
        if (!exists) {
          _favorites.insert(0, {
            'name': t.name,
            'url': t.url,
            'poster': t.posterUrl,
            'provider': t.providerName,
            'providerId': t.providerId,
            'score': t.score,
            'type': t.type,
            'episode': t.episode,
          });
        }
      } else {
        // Un-bookmarking keeps the watch history: Continue Watching is
        // history, not bookmarks (remove it there).
        _favorites.removeWhere((e) => e['url'] == t.url);
        _status.remove(t.url);
      }
    });
    _saveLibrary();
  }

  void _setStatusForTitle(_MediaTitle t, String status) {
    setState(() {
      if (status.isEmpty) {
        _status.remove(t.url);
      } else {
        if (!_favorites.any((e) => e['url'] == t.url)) {
          _favorites.insert(0, {
            'name': t.name,
            'url': t.url,
            'poster': t.posterUrl,
            'provider': t.providerName,
            'providerId': t.providerId,
            'score': t.score,
            'type': t.type,
            'episode': t.episode,
          });
        }
        _status[t.url] = status;
      }
    });
    _saveLibrary();
  }

  void _setResume(String url, int seconds, int durationSeconds) {
    final title = _lastPlayedTitle;
    setState(() {
      // Nearly watched to the end: drop it from Continue Watching, like
      // CloudStream does when an episode finishes.
      final finished = durationSeconds > 0
          ? seconds >= durationSeconds - 15 || seconds / durationSeconds >= 0.9
          : false;
      _resume.remove(url);
      _resumeDuration.remove(url);
      _resumeTitles.remove(url);
      if (finished) _resumeEntry.remove(url);
      if (finished || seconds <= 5) return;
      // Re-inserted so the map order is "most recently played last".
      _resume[url] = seconds;
      if (durationSeconds > 0) _resumeDuration[url] = durationSeconds;
      if (title != null && title.url == url) {
        _resumeTitles[url] = <String, dynamic>{
          'name': title.name,
          'poster': title.posterUrl,
          'provider': title.providerName,
          'providerId': title.providerId,
          'type': title.type,
        };
      }
    });
    _saveLibrary();
  }

  void _removeResume(String url) {
    setState(() {
      _resume.remove(url);
      _resumeDuration.remove(url);
      _resumeTitles.remove(url);
    });
    _saveLibrary();
  }

  void _clearResume() {
    setState(() {
      _resume.clear();
      _resumeDuration.clear();
      _resumeTitles.clear();
    });
    _saveLibrary();
  }

  void _deleteFavorites(List<Map<String, dynamic>> entries) {
    setState(() {
      for (final e in entries) {
        final url = (e['url'] ?? '').toString();
        _favorites.removeWhere((fav) => (fav['url'] ?? '').toString() == url);
        _status.remove(url);
        _resume.remove(url);
        _resumeDuration.remove(url);
        _resumeEntry.remove(url);
      }
    });
    _saveLibrary();
  }

  Future<void> _showMetadataSheet(_MediaTitle title) async {
    final openInfo = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: _blackBg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _MetadataSheet(
        title: title,
        call: _call,
        initialFavorite: _isFavorite(title.url),
        initialStatus: _status[title.url] ?? '',
        onFavoriteChanged: (value) => _setFavorite(title, value),
        onStatusChanged: (value) => _setStatusForTitle(title, value),
      ),
    );
    if (openInfo == true && mounted) _openTitle(title);
  }

  Future<void> _pickProvider() async {
    if (_providers.isEmpty) return;
    final draftTypes = List<bool>.from(_typesOn);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _boxItem,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
          builder: (ctx, setSheetState) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 24, 20, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Select provider', style: _titleStyle),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _providerSheetRows(_providers, draftTypes).length,
                  itemBuilder: (context, row) {
                    final entry =
                        _providerSheetRows(_providers, draftTypes)[row];
                    if (entry is String) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(24, 14, 24, 4),
                        child: Text(entry.toUpperCase(),
                            style: const TextStyle(
                                color: _grayText,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.6)),
                      );
                    }
                    final i = entry as int;
                    return InkWell(
                      onTap: () {
                        _setProvider(i);
                        Navigator.pop(ctx);
                      },
                      child: Container(
                        height: 54,
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(_providers[i].name,
                                  style: TextStyle(
                                      color: _text,
                                      fontSize: 16,
                                      fontWeight: i == _provider
                                          ? FontWeight.bold
                                          : FontWeight.w500)),
                            ),
                            if (i == _provider)
                              const Icon(Icons.check, color: _primary, size: 22),
                            IconButton(
                              onPressed: () {
                                _toggleProvider(i);
                                setSheetState(() {});
                              },
                              icon: Icon(
                                i < _providersOn.length && _providersOn[i]
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                color: _grayText,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Container(
                height: 60,
                color: _blackBg,
                alignment: Alignment.center,
                child: _MultiChipRow(
                  labels: _SearchViewState._typeLabels,
                  selected: draftTypes,
                  onToggle: (i) =>
                      setSheetState(() => draftTypes[i] = !draftTypes[i]),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
      ),
    );
    if (!mounted) return;
    if (!_sameFlags(_typesOn, draftTypes)) {
      setState(() {
        for (var i = 0; i < draftTypes.length; i++) {
          _typesOn[i] = draftTypes[i];
        }
      });
      unawaited(_saveTypes());
    }
    await _saveLibrary();
  }

  /// The provider sheet as flat rows: a type header (String) before each
  /// group, then the provider indices (int) of that group. Typed providers
  /// come first, grouped by type; untyped ones fall under "Other". Groups
  /// whose type chip is off in [typesOn] are hidden. Shared by the provider
  /// sheet and the search page's filter sheet so both behave the same.
  static List<Object> _providerSheetRows(
      List<_ProviderInfo> providers, List<bool> typesOn) {
    const preferred = [
      'NewGen Movies',
      'Movies',
      'NewGen TV Shows',
      'TV Shows',
      'NewGen Dramas',
      'Short Dramas',
      'NewGen Anime',
      'Anime',
      'NewGen Korean Drama',
      'Korean Drama',
      'NewGen Streaming',
      'Streaming',
      'NewGen Live TV',
      'Live TV',
    ];
    int rank(String type) {
      final index = preferred.indexOf(type);
      return index < 0 ? preferred.length : index;
    }

    bool allowed(String type) {
      final value = _providerFilterValue(type);
      final index = _SearchViewState._typeValues.indexOf(value);
      if (index < 0 || index >= typesOn.length) return true;
      return typesOn[index];
    }

    final types = <String>[];
    for (final provider in providers) {
      if (provider.type.isNotEmpty && !types.contains(provider.type)) {
        types.add(provider.type);
      }
    }
    types.sort((a, b) => rank(a).compareTo(rank(b)));
    final rows = <Object>[];
    final used = <int>{};
    for (final type in types) {
      if (!allowed(type)) continue;
      final indices = [
        for (var i = 0; i < providers.length; i++)
          if (providers[i].type == type) i,
      ];
      if (indices.isEmpty) continue;
      rows.add(type);
      rows.addAll(indices);
      used.addAll(indices);
    }
    final others = [
      for (var i = 0; i < providers.length; i++)
        if (!used.contains(i) && allowed('')) i,
    ];
    if (others.isNotEmpty) {
      rows.add('Other');
      rows.addAll(others);
    }
    return rows;
  }

  /// The type chip a provider group belongs to.
  static String _providerFilterValue(String type) {
    switch (type) {
      case 'NewGen Movies':
      case 'Movies':
        return 'Movie';
      case 'NewGen TV Shows':
      case 'TV Shows':
      case 'NewGen Korean Drama':
      case 'Korean Drama':
      case 'NewGen Dramas':
      case 'Short Dramas':
        return 'TV';
      case 'NewGen Anime':
      case 'Anime':
        return 'Anime';
      case 'NewGen Live TV':
      case 'Live TV':
        return 'Live';
      default:
        return 'Other';
    }
  }

  void _setProvider(int index) {
    if (index < 0 || index >= _providers.length) return;
    setState(() => _provider = index);
  }

  void _toggleProvider(int index) {
    if (index < 0 || index >= _providersOn.length) return;
    setState(() => _providersOn[index] = !_providersOn[index]);
  }

  Widget _offlineDownloadsView() {
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          color: const Color(0xFF1F2024),
          child: Row(
            children: [
              Icon(
                _onlinePhase == ExtensionOnlinePhase.offline
                    ? Icons.cloud_off_rounded
                    : Icons.sync_rounded,
                color: _primary,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _onlinePhase == ExtensionOnlinePhase.offline
                          ? 'Offline — downloads only'
                          : 'Checking subscription…',
                      style: const TextStyle(
                        color: _text,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (_onlineMessage.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        _onlineMessage,
                        style: const TextStyle(
                          color: _grayText,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: _primary,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _DownloadsView(
            showBack: widget.showBack,
            onBack: () => Navigator.maybePop(context),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_onlineRequired && !_onlineReady) {
      return Scaffold(
        backgroundColor: _blackBg,
        body: SafeArea(
          top: true,
          bottom: false,
          child: _offlineDownloadsView(),
        ),
      );
    }
    Widget body;
    if (_loadingProviders) {
      body = const ColoredBox(
        color: _blackBg,
        child: Center(child: CircularProgressIndicator(color: _primary)),
      );
    } else if (_providerError != null) {
      body = _ErrorView(
        message: _providerError!,
        onRetry: _loadProviders,
      );
    } else {
      final provider = _providers[_provider];
      body = IndexedStack(
        index: _tab,
        children: [
          _HomeView(
            key: ValueKey('home-${provider.id}'),
            provider: provider,
            call: _call,
            showBack: widget.showBack,
            onBack: () => Navigator.maybePop(context),
            favorites: _favorites,
            resume: _resume,
            resumeDuration: _resumeDuration,
            resumeTitles: _resumeTitles,
            status: _status,
            onPickProvider: _pickProvider,
            onOpenTitle: (t) => _openTitle(t),
            onPlayTitle: (t) => _openTitle(t, autoPlay: true),
            onSetStatus: _setStatusForTitle,
            onMetadata: _showMetadataSheet,
            onRemoveResume: _removeResume,
            onClearResume: _clearResume,
            onDeleteFavorites: _deleteFavorites,
            onSearchTab: () => setState(() => _tab = 1),
            onSettingsTab: () => setState(() => _tab = 4),
            typesOn: _typesOn,
          ),
          _SearchView(
            key: ValueKey('search-$_searchSeed-${provider.id}'),
            providers: _providers,
            call: _call,
            showBack: widget.showBack,
            onBack: () => Navigator.maybePop(context),
            initialQuery: _searchInitial,
            storageKey: widget.manifest.id,
            onOpenTitle: (t) => _openTitle(t),
            onMetadata: _showMetadataSheet,
            resume: _resume,
            resumeDuration: _resumeDuration,
            providersOn: _providersOn,
            onToggleProvider: _toggleProvider,
            onProvidersChanged: _saveLibrary,
            typesOn: _typesOn,
            onToggleType: (i) {
              setState(() => _typesOn[i] = !_typesOn[i]);
              unawaited(_saveTypes());
            },
          ),
          _LibraryView(
            favorites: _favorites,
            status: _status,
            resume: _resume,
            resumeDuration: _resumeDuration,
            resumeTitles: _resumeTitles,
            showBack: widget.showBack,
            onBack: () => Navigator.maybePop(context),
            onOpenTitle: (t) => _openTitle(t),
            onMetadata: _showMetadataSheet,
          ),
          _DownloadsView(
            showBack: widget.showBack,
            onBack: () => Navigator.maybePop(context),
          ),
          _SettingsView(
            provider: provider,
            manifest: widget.manifest,
            showBack: widget.showBack,
            onBack: () => Navigator.maybePop(context),
            onPickProvider: _pickProvider,
            onSignOut: widget.onSignOut,
            onExtensionUpdated: widget.onExtensionUpdated,
            onClearWatchHistory: () async {
              _clearResume();
              setState(_episodeProgress.clear);
              _resumeEntry.clear();
              await _saveLibrary();
            },
            onClearSearchHistory: () async {
              try {
                final prefs = await SharedPreferences.getInstance();
                await prefs.remove(
                    'native_media_search_history_${widget.manifest.id}');
              } catch (_) {}
              setState(() => _searchSeed++);
            },
          ),
        ],
      );
    }
    return Scaffold(
      backgroundColor: _blackBg,
      body: SafeArea(
        top: true,
        bottom: false,
        child: body,
      ),
      bottomNavigationBar: _BottomNav(
        index: _tab,
        onSelect: (i) => setState(() => _tab = i),
      ),
    );
  }
}

// ---- bottom navigation ----

class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.index, required this.onSelect});

  final int index;
  final void Function(int) onSelect;

  @override
  Widget build(BuildContext context) {
    const items = [
      [Icons.home_outlined, Icons.home],
      [Icons.search, Icons.search],
      [Icons.video_library_outlined, Icons.video_library],
      [Icons.file_download_outlined, Icons.file_download],
      [Icons.settings_outlined, Icons.settings],
    ];
    return Container(
      color: _blackBg,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 70,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: InkWell(
                    onTap: () => onSelect(i),
                    child: Center(
                      child: Icon(
                        i == index ? items[i][1] : items[i][0],
                        color: i == index ? _primary : _text,
                        size: 25,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- shared pieces ----

bool _sameFlags(List<bool> a, List<bool> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class _BackIconButton extends StatelessWidget {
  const _BackIconButton({required this.onTap, this.color = _text});

  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(Icons.arrow_back, color: color, size: 24),
      onPressed: onTap,
    );
  }
}

Widget _posterImage(String url) {
  if (url.isEmpty) {
    return const ColoredBox(
      color: _iconGray,
      child: Center(child: Icon(Icons.movie_outlined, color: _grayText, size: 32)),
    );
  }
  return Image.network(
    url,
    fit: BoxFit.cover,
    errorBuilder: (_, __, ___) => const ColoredBox(
      color: _iconGray,
      child: Center(child: Icon(Icons.movie_outlined, color: _grayText, size: 32)),
    ),
  );
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.text,
    required this.color,
    this.textColor = _text,
    this.icon,
    this.borderRadius = const BorderRadius.all(Radius.circular(4)),
    this.minWidth = 40,
  });

  final String text;
  final Color color;
  final Color textColor;
  final IconData? icon;
  final BorderRadius borderRadius;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minWidth: minWidth),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: color, borderRadius: borderRadius),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: textColor, fontSize: 10, fontWeight: FontWeight.bold)),
          if (icon != null) ...[
            const SizedBox(width: 2),
            Icon(icon, size: 10, color: textColor),
          ],
        ],
      ),
    );
  }
}

BorderRadius _badgeRadius(int index, int count) {
  if (count <= 1) return const BorderRadius.all(Radius.circular(_radius));
  if (index == 0) {
    return const BorderRadius.only(
      topLeft: Radius.circular(_radius),
      topRight: Radius.circular(_radius),
      bottomLeft: Radius.circular(4),
      bottomRight: Radius.circular(4),
    );
  }
  if (index == count - 1) {
    return const BorderRadius.only(
      topLeft: Radius.circular(4),
      topRight: Radius.circular(4),
      bottomLeft: Radius.circular(_radius),
      bottomRight: Radius.circular(_radius),
    );
  }
  return const BorderRadius.all(Radius.circular(4));
}

class _PosterCard extends StatelessWidget {
  const _PosterCard({
    required this.title,
    required this.posterUrl,
    this.episode = '',
    this.rating = '',
    this.quality = '',
    this.isDub = false,
    this.isSub = false,
    this.titleBelow = false,
    this.width = _posterW,
    this.height = _posterH,
    this.ringProgress,
    this.bottomProgress,
    this.onTap,
    this.onLongPress,
    this.onLongPressAt,
  });

  final String title;
  final String posterUrl;
  final String episode;
  final String rating;
  final String quality;
  final bool isDub;
  final bool isSub;
  final bool titleBelow;
  final double width;
  final double height;
  final double? ringProgress;
  final double? bottomProgress;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final void Function(Offset globalPosition)? onLongPressAt;

  @override
  Widget build(BuildContext context) {
    final hasDub = isDub;
    final hasSub = isSub;
    final hasRating = rating.isNotEmpty;
    final rightCount =
        (hasDub ? 1 : 0) + (hasSub ? 1 : 0) + (hasRating ? 1 : 0);
    var rightIndex = 0;
    Widget rightBadge({
      required String text,
      required Color color,
      required Color textColor,
      IconData? icon,
    }) {
      final widget = _Badge(
        text: text,
        color: color,
        textColor: textColor,
        icon: icon,
        borderRadius: _badgeRadius(rightIndex, rightCount),
      );
      rightIndex++;
      return Padding(
        padding: const EdgeInsets.only(top: 1, left: 1, right: 1),
        child: widget,
      );
    }

    final stack = Stack(
      fit: StackFit.expand,
      children: [
        _posterImage(posterUrl),
        if (!titleBelow)
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 50,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xFF000000)],
                ),
              ),
            ),
          ),
        if (bottomProgress != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 5,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Color(0x33FFFFFF)),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    heightFactor: 1,
                    widthFactor: bottomProgress!.clamp(0.0, 1.0).toDouble(),
                    child: const ColoredBox(color: _white),
                  ),
                ),
              ],
            ),
          ),
        if (quality.isNotEmpty)
          Positioned(
            top: 1,
            left: 1,
            child: _Badge(
              text: quality,
              color: _grayBg,
              textColor: _text,
              borderRadius: const BorderRadius.all(Radius.circular(_radius)),
              minWidth: 40,
            ),
          ),
        if (rightCount > 0)
          Positioned(
            top: 0,
            right: 0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (hasDub)
                  rightBadge(
                    text: 'Dub',
                    color: _text,
                    textColor: _grayBg,
                  ),
                if (hasSub)
                  rightBadge(
                    text: 'Sub',
                    color: _grayBg,
                    textColor: _text,
                  ),
                if (hasRating)
                  rightBadge(
                    text: rating,
                    color: _grayBg,
                    textColor: _text,
                    icon: Icons.star,
                  ),
              ],
            ),
          ),
        if (titleBelow && episode.isNotEmpty)
          Positioned(
            left: 0,
            right: 0,
            bottom: 7,
            child: Center(
              child: _Badge(
                text: episode,
                color: _grayBg,
                textColor: _text,
                borderRadius: const BorderRadius.all(Radius.circular(_radius)),
              ),
            ),
          ),
        if (!titleBelow)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (episode.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 1),
                      child: _Badge(
                        text: episode,
                        color: _grayBg,
                        textColor: _text,
                        borderRadius:
                            const BorderRadius.all(Radius.circular(_radius)),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: _text,
                            fontSize: 14,
                            fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
          ),
        if (ringProgress != null)
          Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: SizedBox(
                  width: 45,
                  height: 45,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          color: Color(0xB3000000),
                          shape: BoxShape.circle,
                        ),
                        child: SizedBox.expand(),
                      ),
                      const Icon(Icons.play_arrow,
                          color: Colors.white, size: 24),
                      Positioned.fill(
                        child: CircularProgressIndicator(
                          value: ringProgress!.clamp(0.0, 1.0).toDouble(),
                          strokeWidth: 2,
                          color: Colors.white,
                          backgroundColor: const Color(0x33FFFFFF),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    final card = ClipRRect(
      borderRadius: BorderRadius.circular(_radius),
      child: SizedBox(width: width, height: height, child: stack),
    );
    final content = titleBelow
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              card,
              SizedBox(
                height: 42,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(5, 5, 5, 2),
                  child: Center(
                    child: Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: _text, fontSize: 13, height: 1.2)),
                  ),
                ),
              ),
            ],
          )
        : card;
    return GestureDetector(
      onTap: onTap,
      onLongPressStart: (onLongPressAt != null || onLongPress != null)
          ? (details) {
              if (onLongPressAt != null) {
                onLongPressAt!(details.globalPosition);
              } else {
                onLongPress?.call();
              }
            }
          : null,
      child: Container(margin: const EdgeInsets.all(2), child: content),
    );
  }
}

class _RailHeader extends StatelessWidget {
  const _RailHeader({required this.title, this.type = '', this.onTap});

  final String title;

  /// The row's content type (Movies, Anime, ...), shown as a chip.
  final String type;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final header = Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          if (type.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                border: Border.all(color: _iconGray),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(type.toUpperCase(),
                  style: const TextStyle(
                      color: _iconGray,
                      fontSize: 10,
                      fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _headerStyle),
          ),
          if (onTap != null)
            const Icon(Icons.arrow_forward, color: _white, size: 24),
        ],
      ),
    );
    if (onTap == null) return header;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: header,
    );
  }
}

Widget _posterRail(List<Widget> cards) {
  return SizedBox(
    height: 186,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      children: cards,
    ),
  );
}

Future<String?> _showPopupMenu(
    BuildContext context, Offset globalPosition, List<(String, String)> items) {
  final size = MediaQuery.sizeOf(context);
  final x = globalPosition.dx.clamp(0.0, size.width).toDouble();
  final y = globalPosition.dy.clamp(0.0, size.height).toDouble();
  final position = RelativeRect.fromLTRB(x, y, size.width - x, size.height - y);
  return showMenu<String>(
    context: context,
    position: position,
    color: _blackBg,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    items: [
      for (final item in items)
        PopupMenuItem<String>(
          value: item.$1,
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(item.$2,
              style: const TextStyle(color: _text, fontSize: 16)),
        ),
    ],
  );
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: selected
                  ? const Icon(Icons.check, color: _text, size: 24)
                  : null,
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? _text : _grayText,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetadataSheet extends StatefulWidget {
  const _MetadataSheet({
    required this.title,
    required this.call,
    required this.initialFavorite,
    required this.initialStatus,
    required this.onFavoriteChanged,
    required this.onStatusChanged,
  });

  final _MediaTitle title;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) call;
  final bool initialFavorite;
  final String initialStatus;
  final ValueChanged<bool> onFavoriteChanged;
  final ValueChanged<String> onStatusChanged;

  @override
  State<_MetadataSheet> createState() => _MetadataSheetState();
}

class _MetadataSheetState extends State<_MetadataSheet> {
  _TitleDetails? _details;
  bool _loading = true;
  bool _fallback = false;
  late bool _favorite;
  late String _status;

  @override
  void initState() {
    super.initState();
    _favorite = widget.initialFavorite;
    _status = widget.initialStatus;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final res = await widget.call({
        'op': 'load',
        'provider': widget.title.providerId,
        'url': widget.title.url,
        'name': widget.title.name,
        'poster': widget.title.posterUrl,
      });
      final extensionError = res['error'];
      if (extensionError != null && extensionError.toString().isNotEmpty) {
        throw Exception(extensionError.toString());
      }
      if (!mounted) return;
      setState(() {
        _details = _TitleDetails.fromMap(res);
        _loading = false;
        _fallback = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _details = _TitleDetails(
          description: '',
          posterUrl: widget.title.posterUrl,
          type: widget.title.type,
          year: '',
          score: widget.title.score,
          status: '',
          tags: const [],
          cast: const [],
          trailerUrl: '',
          entries: const [],
        );
        _loading = false;
        _fallback = true;
      });
    }
  }

  void _toggleFavorite() {
    setState(() => _favorite = !_favorite);
    widget.onFavoriteChanged(_favorite);
  }

  void _pickStatus() {
    _showStatusSheet(context, _status, (value) {
      if (!mounted) return;
      setState(() => _status = value);
      widget.onStatusChanged(value);
    });
  }

  void _showFullDescription(String description) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _boxItem,
        title: const Text('Plot', style: _titleStyle),
        content: SingleChildScrollView(
          child: Text(description, style: _bodyStyle),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close', style: TextStyle(color: _text)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final details = _details;
    if (_loading || details == null) return _buildLoading();
    final poster = details.posterUrl.isNotEmpty
        ? details.posterUrl
        : widget.title.posterUrl;
    final meta = <String>[
      if (details.type.isNotEmpty) details.type,
      if (details.year.isNotEmpty) details.year,
      if (details.score.isNotEmpty) 'Rated: ${details.score}',
      if (details.status.isNotEmpty) details.status,
    ];
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(_radius),
                  child: SizedBox(
                    width: 88,
                    height: 138,
                    child: _posterImage(poster),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 138,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                widget.title.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: _text,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            InkResponse(
                              onTap: _toggleFavorite,
                              radius: 20,
                              child: Padding(
                                padding: const EdgeInsets.all(5),
                                child: Icon(
                                  _favorite
                                      ? Icons.favorite
                                      : Icons.favorite_border,
                                  color: _text,
                                  size: 25,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (meta.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Wrap(
                            spacing: 10,
                            runSpacing: 2,
                            children: [
                              for (final item in meta)
                                Text(
                                  item,
                                  style: const TextStyle(
                                    color: _white,
                                    fontSize: 14,
                                  ),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 4),
                        Expanded(
                          child: details.description.isEmpty
                              ? const SizedBox.shrink()
                              : GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () =>
                                      _showFullDescription(details.description),
                                  child: Stack(
                                    children: [
                                      Align(
                                        alignment: Alignment.topLeft,
                                        child: Text(
                                          details.description,
                                          maxLines: 4,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: _text,
                                            fontSize: 14,
                                            height: 1.3,
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        height: 20,
                                        child: IgnorePointer(
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  Colors.transparent,
                                                  _blackBg.withValues(
                                                      alpha: _fallback ? 0 : 1),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(7, 7, 7, 12),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: _DarkButton(
                      label: _status.isEmpty ? 'None' : _status,
                      icon: _status.isEmpty ? Icons.add : Icons.bookmark,
                      expand: true,
                      onPressed: _pickStatus,
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: _PrimaryButton(
                      label: 'More Info',
                      icon: Icons.open_in_new,
                      onPressed: () => Navigator.of(context).pop(true),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoading() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ShimmerBlock(height: 138, width: 88, radius: _radius),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _ShimmerBlock(height: 18),
                      SizedBox(height: 12),
                      _ShimmerBlock(height: 14, width: 120),
                      SizedBox(height: 10),
                      _ShimmerBlock(height: 12),
                      SizedBox(height: 6),
                      _ShimmerBlock(height: 12),
                      SizedBox(height: 6),
                      _ShimmerBlock(height: 12, width: 180),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                      child: _ShimmerBlock(height: 40, radius: 4)),
                  SizedBox(width: 10),
                  Expanded(
                      child: _ShimmerBlock(height: 40, radius: 4)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _showExpandedRailSheet(
  BuildContext context, {
  required String title,
  required List<_MediaTitle> items,
  bool resumeMode = false,
  Map<String, int>? resumeSeconds,
  Map<String, int>? resumeDurations,
  double? Function(String url)? progressFor,
  required void Function(_MediaTitle) onOpen,
  required void Function(_MediaTitle) onPlay,
  required void Function(_MediaTitle) onMetadata,
  Future<void> Function()? onDelete,
}) async {
  if (items.isEmpty) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: _grayBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => _ExpandedRailSheet(
      title: title,
      items: items,
      resumeMode: resumeMode,
      resumeSeconds: resumeSeconds,
      resumeDurations: resumeDurations,
      progressFor: progressFor,
      onOpen: onOpen,
      onPlay: onPlay,
      onMetadata: onMetadata,
      onDelete: onDelete,
    ),
  );
}

class _ExpandedRailSheet extends StatelessWidget {
  const _ExpandedRailSheet({
    required this.title,
    required this.items,
    required this.resumeMode,
    required this.resumeSeconds,
    required this.resumeDurations,
    required this.progressFor,
    required this.onOpen,
    required this.onPlay,
    required this.onMetadata,
    required this.onDelete,
  });

  final String title;
  final List<_MediaTitle> items;
  final bool resumeMode;
  final Map<String, int>? resumeSeconds;
  final Map<String, int>? resumeDurations;
  final double? Function(String url)? progressFor;
  final void Function(_MediaTitle) onOpen;
  final void Function(_MediaTitle) onPlay;
  final void Function(_MediaTitle) onMetadata;
  final Future<void> Function()? onDelete;

  Future<void> _confirmDelete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _boxItem,
        title: const Text('Clear history', style: _titleStyle),
        content: Text(
          'This will permanently delete $title\nAre you sure?',
          style: _bodyStyle,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: _grayText)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete',
                style: TextStyle(
                    color: _primary, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (ok == true && onDelete != null) {
      await onDelete!();
      if (context.mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).pop(),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    if (onDelete != null)
                      InkResponse(
                        onTap: () => _confirmDelete(context),
                        radius: 20,
                        child: const Padding(
                          padding: EdgeInsets.only(right: 10),
                          child: Icon(Icons.delete_outline,
                              color: _text, size: 24),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _headerStyle,
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down,
                        color: _text, size: 24),
                  ],
                ),
              ),
            ),
            Flexible(
              child: GridView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 4,
                  mainAxisSpacing: 4,
                  childAspectRatio: 0.68,
                ),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  double? progress;
                  if (resumeMode) {
                    final seconds = resumeSeconds?[item.url] ?? 0;
                    final duration = resumeDurations?[item.url] ?? 0;
                    progress = duration > 0
                        ? (seconds / duration).clamp(0.0, 1.0).toDouble()
                        : 0.0;
                  }
                  return _PosterCard(
                    title: item.name,
                    posterUrl: item.posterUrl,
                    episode: item.episode,
                    rating: item.score,
                    quality: item.quality,
                    isDub: item.isDub,
                    isSub: item.isSub,
                    width: double.infinity,
                    height: double.infinity,
                    bottomProgress: resumeMode ? progress : null,
                    ringProgress: resumeMode ? null : progressFor?.call(item.url),
                    onTap: () {
                      Navigator.of(context).pop();
                      if (resumeMode) {
                        onPlay(item);
                      } else {
                        onOpen(item);
                      }
                    },
                    onLongPress: () => onMetadata(item),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void _showStatusSheet(
    BuildContext context, String current, void Function(String) onPick) {
  final labels = <String>[..._watchTypes, 'None'];
  final values = <String>[..._watchTypes, ''];
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: _boxItem,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 32,
            height: 4,
            margin: const EdgeInsets.only(top: 8, bottom: 2),
            decoration: BoxDecoration(
              color: _grayText.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 14, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Set watch status', style: _titleStyle),
            ),
          ),
          for (var i = 0; i < labels.length; i++)
            _CheckRow(
              label: labels[i],
              selected: current == values[i],
              onTap: () {
                Navigator.pop(ctx);
                onPick(values[i]);
              },
            ),
          const SizedBox(height: 12),
        ],
      ),
    ),
  );
}

class _SearchBox extends StatelessWidget {
  const _SearchBox({
    required this.controller,
    required this.onSubmit,
    required this.onFilter,
    this.onChanged,
    this.busy = false,
    this.hint = 'Search.',
  });

  final TextEditingController controller;
  final void Function(String) onSubmit;
  final VoidCallback onFilter;
  final void Function(String)? onChanged;
  final bool busy;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      margin: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _blackBg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          const SizedBox(width: 12),
          const Icon(Icons.search, color: _text, size: 21),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              onSubmitted: onSubmit,
              textInputAction: TextInputAction.search,
              style: const TextStyle(color: _text, fontSize: 15),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: const TextStyle(color: _grayText, fontSize: 15),
              ),
            ),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.only(right: 4),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: _white),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.tune, color: _text, size: 22),
            onPressed: onFilter,
          ),
        ],
      ),
    );
  }
}

class _MultiChipRow extends StatelessWidget {
  const _MultiChipRow({
    required this.labels,
    required this.selected,
    required this.onToggle,
  });

  final List<String> labels;
  final List<bool> selected;
  final void Function(int) onToggle;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          for (var i = 0; i < labels.length; i++)
            GestureDetector(
              onTap: () => onToggle(i),
              child: Container(
                margin: const EdgeInsets.only(right: 5),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: i < selected.length && selected[i]
                      ? _primary
                      : _grayBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: const Color(0x33FFFFFF), width: 2),
                ),
                child: Text(labels[i],
                    style: TextStyle(
                        color: i < selected.length && selected[i]
                            ? _white
                            : _text,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600)),
              ),
            ),
        ],
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.label,
    this.icon,
    this.onPressed,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      height: 40,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon ?? Icons.play_arrow, size: 20, color: _iconGray),
        label: Text(label,
            style: const TextStyle(
                color: _iconGray, fontSize: 15, fontWeight: FontWeight.bold)),
        style: ElevatedButton.styleFrom(
          backgroundColor: _text,
          foregroundColor: _iconGray,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
      ),
    );
    return SizedBox(width: double.infinity, child: button);
  }
}

class _DarkButton extends StatelessWidget {
  const _DarkButton({
    required this.label,
    this.icon,
    this.onPressed,
    this.expand = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final button = ElevatedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon ?? Icons.add, size: 18, color: _text),
      label: Text(label,
          style: const TextStyle(
              color: _text, fontSize: 14, fontWeight: FontWeight.bold)),
      style: ElevatedButton.styleFrom(
        backgroundColor: _iconGray,
        foregroundColor: _text,
        elevation: 0,
        minimumSize: const Size(60, 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: const BorderSide(color: _grayText, width: 0.5),
        ),
      ),
    );
    if (expand) return SizedBox(width: double.infinity, child: button);
    return button;
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.message,
    this.onRetry,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onRetry != null) ...[
              _PrimaryButton(
                label: 'Retry connection.',
                icon: Icons.autorenew,
                onPressed: onRetry,
              ),
              const SizedBox(height: 10),
            ],
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _text, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

class _ShimmerBlock extends StatelessWidget {
  const _ShimmerBlock({required this.height, this.width = double.infinity, this.radius = 3});

  final double height;
  final double width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: _shimmer.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        const _ShimmerBlock(height: 500, radius: 0),
        Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var row = 0; row < 3; row++) ...[
                const _ShimmerBlock(height: 15, width: 120),
                const SizedBox(height: 15),
                const Row(
                  children: [
                    _ShimmerBlock(height: 140, width: 100),
                    SizedBox(width: 15),
                    _ShimmerBlock(height: 140, width: 100),
                    SizedBox(width: 15),
                    _ShimmerBlock(height: 140, width: 100),
                  ],
                ),
                const SizedBox(height: 30),
              ],
            ],
          ),
        ),
      ],
    );
  }
}


// ---- home ----

/// One named row of a provider's home (Trending, Popular Movies, ...).
class _HomeRow {
  const _HomeRow({required this.title, required this.items, this.type = ''});

  final String title;
  final String type;
  final List<_MediaTitle> items;
}

class _HomeView extends StatefulWidget {
  const _HomeView({
    super.key,
    required this.provider,
    required this.call,
    required this.showBack,
    required this.onBack,
    required this.favorites,
    required this.resume,
    required this.resumeDuration,
    required this.resumeTitles,
    required this.status,
    required this.onPickProvider,
    required this.onOpenTitle,
    required this.onPlayTitle,
    required this.onSetStatus,
    required this.onMetadata,
    required this.onRemoveResume,
    required this.onClearResume,
    required this.onDeleteFavorites,
    required this.onSearchTab,
    required this.onSettingsTab,
    required this.typesOn,
  });

  final _ProviderInfo provider;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) call;
  final bool showBack;
  final VoidCallback onBack;
  final List<Map<String, dynamic>> favorites;
  final Map<String, int> resume;
  final Map<String, int> resumeDuration;
  final Map<String, Map<String, dynamic>> resumeTitles;
  final Map<String, String> status;
  final VoidCallback onPickProvider;
  final void Function(_MediaTitle) onOpenTitle;
  final void Function(_MediaTitle) onPlayTitle;
  final void Function(_MediaTitle, String) onSetStatus;
  final void Function(_MediaTitle) onMetadata;
  final void Function(String url) onRemoveResume;
  final VoidCallback onClearResume;
  final void Function(List<Map<String, dynamic>> entries) onDeleteFavorites;
  final VoidCallback onSearchTab;
  final VoidCallback onSettingsTab;
  final List<bool> typesOn;

  @override
  State<_HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<_HomeView> {
  final PageController _heroPages = PageController();
  List<_MediaTitle> _items = [];
  List<_HomeRow> _rows = [];
  bool _busy = true;
  String? _error;
  int _heroIndex = 0;
  String? _bookmarkStatus;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _heroPages.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_busy) {
      setState(() {
        _busy = true;
        _error = null;
      });
    }
    try {
      final res = await widget.call(
          {'op': 'home', 'provider': widget.provider.id});
      final extensionError = res['error'];
      if (extensionError != null && extensionError.toString().isNotEmpty) {
        throw Exception(extensionError.toString());
      }
      final items = _mapList(res['items']).map(_MediaTitle.fromMap).toList();
      final rows = <_HomeRow>[];
      for (final raw in _mapList(res['rows'])) {
        final rowItems =
            _mapList(raw['items']).map(_MediaTitle.fromMap).toList();
        if (rowItems.isEmpty) continue;
        rows.add(_HomeRow(
            title: (raw['title'] ?? '').toString(),
            type: (raw['type'] ?? '').toString(),
            items: rowItems));
      }
      if (rows.isEmpty && items.isNotEmpty) {
        rows.add(_HomeRow(title: widget.provider.name, items: items));
      }
      if (!mounted) return;
      setState(() {
        _items = items;
        _rows = rows;
        _heroIndex = 0;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  /// Watched fraction for a title from the watch history, used to draw the
  /// progress ring on posters (null when nothing was watched).
  double? _ringFor(String url) {
    final seconds = widget.resume[url] ?? 0;
    final duration = widget.resumeDuration[url] ?? 0;
    if (seconds <= 0 || duration <= 0) return null;
    return (seconds / duration).clamp(0.0, 1.0).toDouble();
  }

  bool _typeAllowed(String type) {
    var index = _SearchViewState._typeValues.indexOf(type);
    if (index < 0) index = _SearchViewState._typeValues.indexOf('Other');
    if (index < 0 || index >= widget.typesOn.length) return true;
    return widget.typesOn[index];
  }

  List<_MediaTitle> _visible(List<_MediaTitle> items) => [
        for (final item in items)
          if (_typeAllowed(item.type)) item,
      ];

  List<_HomeRow> _visibleRows() {
    final rows = <_HomeRow>[];
    for (final row in _rows) {
      final items = _visible(row.items);
      if (items.isNotEmpty) {
        rows.add(_HomeRow(title: row.title, type: row.type, items: items));
      }
    }
    return rows;
  }

  Future<void> _showResumeMenu(
      Map<String, dynamic> entry, Offset globalPosition) async {
    final title = _MediaTitle.fromLibrary(entry);
    final picked = await _showPopupMenu(context, globalPosition, const [
      ('info', 'More Info'),
      ('remove', 'Remove'),
    ]);
    if (!mounted || picked == null) return;
    if (picked == 'info') {
      widget.onOpenTitle(title);
    } else if (picked == 'remove') {
      widget.onRemoveResume(title.url);
    }
  }

  Future<void> _showResumeExpanded(
      List<Map<String, dynamic>> entries) async {
    final items = [for (final e in entries) _MediaTitle.fromLibrary(e)];
    await _showExpandedRailSheet(
      context,
      title: 'Continue Watching',
      items: items,
      resumeMode: true,
      resumeSeconds: widget.resume,
      resumeDurations: widget.resumeDuration,
      onOpen: widget.onOpenTitle,
      onPlay: widget.onPlayTitle,
      onMetadata: widget.onMetadata,
      onDelete: () async {
        widget.onClearResume();
      },
    );
  }

  Future<void> _showBookmarksExpanded(List<Map<String, dynamic>> entries,
      String title) async {
    final items = [for (final e in entries) _MediaTitle.fromLibrary(e)];
    await _showExpandedRailSheet(
      context,
      title: title,
      items: items,
      onOpen: widget.onOpenTitle,
      onPlay: widget.onPlayTitle,
      onMetadata: widget.onMetadata,
      onDelete: () async {
        widget.onDeleteFavorites(entries);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) {
      return const ColoredBox(color: _blackBg, child: _LoadingView());
    }
    if (_error != null) {
      return ColoredBox(
        color: _blackBg,
        child: _ErrorView(
          message: _error!,
          onRetry: _load,
        ),
      );
    }
    final heroItems = _visible(_items).take(5).toList();
    final hero = heroItems.isEmpty ? null : heroItems[_heroIndex];
    final continueWatching = <Map<String, dynamic>>[];
    final seenResume = <String>{};
    // Newest first: the resume map keeps the most recent last.
    for (final entry in widget.resume.entries.toList().reversed) {
      if (entry.value <= 0 || !seenResume.add(entry.key)) continue;
      final favorite =
          widget.favorites.where((e) => e['url'] == entry.key).toList();
      if (favorite.isNotEmpty) {
        continueWatching.add(favorite.first);
        continue;
      }
      final meta = widget.resumeTitles[entry.key];
      if (meta == null) continue;
      continueWatching.add(<String, dynamic>{
        'name': meta['name'],
        'url': entry.key,
        'poster': meta['poster'],
        'provider': meta['provider'],
        'providerId': meta['providerId'],
        'type': meta['type'],
      });
      if (continueWatching.length >= 20) break;
    }
    final bookmarkStatuses = <String>[
      for (final status in _watchTypes)
        if (widget.favorites.any((e) => widget.status[e['url']] == status))
          status,
      if (widget.favorites.any((e) => (widget.status[e['url']] ?? '').isEmpty))
        '',
    ];
    final selectedStatus = bookmarkStatuses.contains(_bookmarkStatus)
        ? _bookmarkStatus!
        : (bookmarkStatuses.isNotEmpty ? bookmarkStatuses.first : '');
    _bookmarkStatus = selectedStatus;
    final bookmarkEntries = [
      for (final e in widget.favorites)
        if ((widget.status[e['url']] ?? '') == selectedStatus) e,
    ];
    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.zero,
          children: [
            SizedBox(
              height: 500,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (heroItems.isEmpty)
                    const _PosterPlaceholder()
                  else
                    PageView.builder(
                      controller: _heroPages,
                      itemCount: heroItems.length,
                      onPageChanged: (i) => setState(() => _heroIndex = i),
                      itemBuilder: (context, i) {
                        final item = heroItems[i];
                        final tags = <String>[];
                        if (item.providerName.isNotEmpty) tags.add(item.providerName);
                        if (item.type.isNotEmpty) tags.add(item.type);
                        if (item.quality.isNotEmpty) tags.add(item.quality);
                        return GestureDetector(
                          onTap: () => widget.onOpenTitle(item),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _posterImage(item.posterUrl),
                              const Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                height: 150,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [Color(0xE6111111), Color(0x00111111)],
                                    ),
                                  ),
                                ),
                              ),
                              const Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: 300,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [Color(0x00111111), Color(0xFF111111)],
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 30,
                                right: 30,
                                bottom: 100,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(item.name,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: _white,
                                            fontSize: 17,
                                            fontWeight: FontWeight.bold)),
                                    if (tags.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(tags.join(' · '),
                                          textAlign: TextAlign.center,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: _white, fontSize: 14)),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  // Top search bar (over the hero).
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 50,
                    child: Row(
                      children: [
                        if (widget.showBack)
                          _BackIconButton(
                            onTap: widget.onBack,
                            color: _white,
                          ),
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onSearchTab,
                            child: const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 14),
                              child: Row(
                                children: [
                                  Icon(Icons.search, color: _white, size: 24),
                                  SizedBox(width: 10),
                                  Text('Search.',
                                      style: TextStyle(color: _white, fontSize: 16)),
                                ],
                              ),
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: widget.onSettingsTab,
                          child: Container(
                            width: 30,
                            height: 30,
                            margin: const EdgeInsets.only(right: 14),
                            decoration: const BoxDecoration(
                              color: _iconGray,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.person,
                                color: _grayText, size: 19),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hero != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 100,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _HeroAction(
                            width: 70,
                            icon: (widget.status[hero.url] ?? '').isEmpty
                                ? Icons.bookmark_add_outlined
                                : Icons.bookmark,
                            label: (widget.status[hero.url] ?? '').isEmpty
                                ? 'None'
                                : widget.status[hero.url]!,
                            onTap: () => _showStatusSheet(
                              context,
                              widget.status[hero.url] ?? '',
                              (value) => widget.onSetStatus(hero, value),
                            ),
                          ),
                          const SizedBox(width: 25),
                          SizedBox(
                            height: 40,
                            child: ElevatedButton.icon(
                              onPressed: () => widget.onPlayTitle(hero),
                              icon: const Icon(Icons.play_arrow,
                                  color: _iconGray, size: 22),
                              label: const Text('Play',
                                  style: TextStyle(
                                      color: _iconGray,
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _text,
                                elevation: 0,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 18),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(4)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 25),
                          _HeroAction(
                            width: 70,
                            icon: Icons.info_outline,
                            label: 'Info',
                            onTap: () => widget.onOpenTitle(hero),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (continueWatching.isNotEmpty) ...[
              _RailHeader(
                title: 'Continue Watching',
                onTap: () => _showResumeExpanded(continueWatching),
              ),
              _posterRail([
                for (final e in continueWatching)
                  _libraryPoster(e, progress: true),
              ]),
            ],
            if (widget.favorites.isNotEmpty && bookmarkStatuses.isNotEmpty) ...[
              _bookmarksHeader(bookmarkStatuses, selectedStatus, bookmarkEntries),
              _posterRail([
                for (final e in bookmarkEntries) _libraryPoster(e),
              ]),
            ],
            for (final row in _visibleRows()) ...[
              _RailHeader(
                title: row.title,
                type: row.type,
                onTap: () => _showExpandedRailSheet(
                  context,
                  title: row.title,
                  items: row.items,
                  progressFor: _ringFor,
                  onOpen: widget.onOpenTitle,
                  onPlay: widget.onPlayTitle,
                  onMetadata: widget.onMetadata,
                ),
              ),
              _posterRail([
                for (final item in row.items)
                  _PosterCard(
                    title: item.name,
                    posterUrl: item.posterUrl,
                    episode: item.episode,
                    rating: item.score,
                    quality: item.quality,
                    isDub: item.isDub,
                    isSub: item.isSub,
                    ringProgress: _ringFor(item.url),
                    onTap: () => widget.onOpenTitle(item),
                    onLongPress: () => widget.onMetadata(item),
                  ),
              ]),
            ],
            const SizedBox(height: 90),
          ],
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            heroTag: 'provider-fab',
            onPressed: widget.onPickProvider,
            backgroundColor: _grayBg,
            foregroundColor: _text,
            elevation: 0,
            icon: const Icon(Icons.filter_list, color: _text, size: 20),
            label: Text(widget.provider.name,
                style: const TextStyle(color: _text, fontWeight: FontWeight.bold)),
          ),
        ),
        if (_items.isNotEmpty)
          Positioned(
            left: 16,
            bottom: 16,
            child: FloatingActionButton.extended(
              heroTag: 'home-random-fab',
              onPressed: () {
                final pick = _items[
                    DateTime.now().microsecondsSinceEpoch % _items.length];
                widget.onOpenTitle(pick);
              },
              backgroundColor: _grayBg,
              foregroundColor: _text,
              elevation: 0,
              icon: const Icon(Icons.play_arrow, color: _text, size: 20),
              label: const Text('Random',
                  style: TextStyle(
                      color: _text, fontWeight: FontWeight.bold)),
            ),
          ),
      ],
    );
  }

  Widget _bookmarksHeader(List<String> statuses, String selected,
      List<Map<String, dynamic>> entries) {
    final labels = [
      for (final status in statuses) status.isEmpty ? 'None' : status,
    ];
    final selectedFlags = [
      for (final status in statuses) status == selected,
    ];
    final title = selected.isEmpty ? 'None' : selected;
    return Row(
      children: [
        Expanded(
          child: _MultiChipRow(
            labels: labels,
            selected: selectedFlags,
            onToggle: (index) =>
                setState(() => _bookmarkStatus = statuses[index]),
          ),
        ),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _showBookmarksExpanded(entries, title),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Icon(Icons.arrow_forward, color: _white, size: 24),
          ),
        ),
      ],
    );
  }

  Widget _libraryPoster(Map<String, dynamic> e, {bool progress = false}) {
    final url = (e['url'] ?? '').toString();
    final title = _MediaTitle.fromLibrary(e);
    if (progress) {
      final seconds = widget.resume[url] ?? 0;
      final duration = widget.resumeDuration[url] ?? 0;
      final fraction =
          duration > 0 ? (seconds / duration).clamp(0.0, 1.0).toDouble() : 0.0;
      return _PosterCard(
        title: title.name,
        posterUrl: title.posterUrl,
        ringProgress: fraction,
        onTap: () => widget.onPlayTitle(title),
        onLongPressAt: (pos) => _showResumeMenu(e, pos),
      );
    }
    return _PosterCard(
      title: title.name,
      posterUrl: title.posterUrl,
      onTap: () => widget.onOpenTitle(title),
      onLongPress: () => widget.onMetadata(title),
    );
  }

}

class _PosterPlaceholder extends StatelessWidget {
  const _PosterPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(color: _blackBg);
  }
}

class _HeroAction extends StatelessWidget {
  const _HeroAction({
    required this.width,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final double width;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: _white, size: 24),
            const SizedBox(height: 2),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: _white, fontSize: 12, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }
}

// ---- search ----

class _SearchView extends StatefulWidget {
  const _SearchView({
    super.key,
    required this.providers,
    required this.call,
    required this.showBack,
    required this.onBack,
    required this.initialQuery,
    required this.storageKey,
    required this.onOpenTitle,
    required this.onMetadata,
    this.resume = const {},
    this.resumeDuration = const {},
    required this.providersOn,
    required this.onToggleProvider,
    required this.onProvidersChanged,
    required this.typesOn,
    required this.onToggleType,
  });

  final List<_ProviderInfo> providers;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) call;
  final bool showBack;
  final VoidCallback onBack;
  final String initialQuery;
  final String storageKey;
  final void Function(_MediaTitle) onOpenTitle;
  final void Function(_MediaTitle) onMetadata;
  final Map<String, int> resume;
  final Map<String, int> resumeDuration;

  /// The saved provider state, shared with the provider picker.
  final List<bool> providersOn;
  final void Function(int) onToggleProvider;
  final VoidCallback onProvidersChanged;

  /// The content-type filters, shared with the provider sheet and home.
  final List<bool> typesOn;
  final void Function(int) onToggleType;

  @override
  State<_SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<_SearchView> {
  final TextEditingController _controller = TextEditingController();
  final List<String> _history = [];
  final Map<String, List<_MediaTitle>> _resultsByProvider = {};
  bool _busy = false;
  bool _searched = false;
  String? _error;
  int _requestId = 0;
  bool _grid = false;
  static const List<String> _typeLabels = [
    'Movies',
    'Series',
    'Anime',
    'Live TV',
    'Music',
    'NSFW',
    'Other',
  ];
  static const List<String> _typeValues = [
    'Movie',
    'TV',
    'Anime',
    'Live',
    'Music',
    'NSFW',
    'Other',
  ];

  String get _historyKey => 'native_media_search_history_${widget.storageKey}';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onQueryChanged);
    unawaited(_loadHistory());
    if (widget.initialQuery.isNotEmpty) {
      _controller.text = widget.initialQuery;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _search(widget.initialQuery);
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onQueryChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    if (!mounted) return;
    if (_controller.text.trim().isEmpty &&
        (_searched || _resultsByProvider.isNotEmpty || _error != null)) {
      _requestId++;
      setState(() {
        _searched = false;
        _busy = false;
        _error = null;
        _resultsByProvider.clear();
      });
      return;
    }
    if (!_searched) setState(() {});
  }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_historyKey) ?? const <String>[];
      if (!mounted) return;
      setState(() {
        _history
          ..clear()
          ..addAll(saved);
      });
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_historyKey, _history);
    } catch (_) {}
  }

  void _removeHistory(String query) {
    setState(() => _history.remove(query));
    unawaited(_saveHistory());
  }

  Future<void> _confirmClearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _boxItem,
        title: const Text('Clear history', style: _titleStyle),
        content: const Text(
          'This will permanently delete History\nAre you sure?',
          style: _bodyStyle,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: _grayText)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear',
                style: TextStyle(
                    color: _primary, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      setState(_history.clear);
      unawaited(_saveHistory());
    }
  }

  void _rerun() {
    final q = _controller.text.trim();
    if (q.isNotEmpty) _search(q);
  }

  bool _typeAllowed(_MediaTitle t) {
    var index = _typeValues.indexOf(t.type);
    // Anything unknown is "Other", so it can be filtered too.
    if (index < 0) index = _typeValues.indexOf('Other');
    if (index < 0 || index >= widget.typesOn.length) return true;
    return widget.typesOn[index];
  }

  Future<void> _search(String query) async {
    final q = query.trim();
    if (q.length <= 1) {
      _requestId++;
      setState(() {
        _searched = false;
        _busy = false;
        _error = null;
        _resultsByProvider.clear();
      });
      return;
    }
    final id = ++_requestId;
    _history.remove(q);
    _history.insert(0, q);
    if (_history.length > 50) _history.removeLast();
    unawaited(_saveHistory());
    setState(() {
      _busy = true;
      _error = null;
      _resultsByProvider.clear();
      _searched = true;
    });
    final localResults = <String, List<_MediaTitle>>{};
    final localErrors = <String>[];
    for (var i = 0; i < widget.providers.length; i++) {
      if (i >= widget.providersOn.length || !widget.providersOn[i]) continue;
      final p = widget.providers[i];
      try {
        final res = await widget.call(
            {'op': 'search', 'provider': p.id, 'query': q});
        if (!mounted || id != _requestId) return;
        final items = _mapList(res['items'])
            .map(_MediaTitle.fromMap)
            .where(_typeAllowed)
            .toList();
        if (items.isNotEmpty) {
          localResults[p.id] = items;
          setState(() {
            _resultsByProvider[p.id] = items;
          });
        }
      } catch (e) {
        if (!mounted || id != _requestId) return;
        localErrors
            .add('${p.name}: ${e.toString().replaceFirst('Exception: ', '')}');
      }
    }
    if (!mounted || id != _requestId) return;
    setState(() {
      _busy = false;
      _error = localResults.isEmpty && localErrors.isNotEmpty
          ? localErrors.join('\n')
          : null;
    });
  }

  Future<void> _filterProviders() async {
    final draftProviders = List<bool>.from(widget.providersOn);
    // A provider list that grew after the saved flags were loaded must still
    // have a switch for every row.
    while (draftProviders.length < widget.providers.length) {
      draftProviders.add(true);
    }
    final draftTypes = List<bool>.from(widget.typesOn);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _boxItem,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          // The same grouped rows as the provider sheet, so the type chips
          // hide provider groups here too.
          final rows = _NativeMediaCenterScreenState._providerSheetRows(
              widget.providers, draftTypes);
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(top: 10),
                      itemCount: rows.length,
                      itemBuilder: (context, row) {
                        final entry = rows[row];
                        if (entry is String) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(24, 14, 24, 4),
                            child: Text(entry.toUpperCase(),
                                style: const TextStyle(
                                    color: _grayText,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.6)),
                          );
                        }
                        final i = entry as int;
                        return _CheckRow(
                          label: widget.providers[i].name,
                          selected: draftProviders[i],
                          onTap: () => setSheetState(
                              () => draftProviders[i] = !draftProviders[i]),
                        );
                      },
                    ),
                  ),
                  Container(
                    height: 60,
                    color: _blackBg,
                    alignment: Alignment.center,
                    child: _MultiChipRow(
                      labels: _typeLabels,
                      selected: draftTypes,
                      onToggle: (i) =>
                          setSheetState(() => draftTypes[i] = !draftTypes[i]),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    final providersChanged = !_sameFlags(widget.providersOn, draftProviders);
    final typesChanged = !_sameFlags(widget.typesOn, draftTypes);
    if (providersChanged) {
      for (var i = 0; i < draftProviders.length; i++) {
        if (i < widget.providersOn.length &&
            draftProviders[i] != widget.providersOn[i]) {
          widget.onToggleProvider(i);
        }
      }
      widget.onProvidersChanged();
    }
    if (typesChanged) {
      for (var i = 0; i < draftTypes.length; i++) {
        if (draftTypes[i] != widget.typesOn[i]) widget.onToggleType(i);
      }
    }
    if (providersChanged || typesChanged) _rerun();
  }

  Future<void> _showProviderExpanded(
      _ProviderInfo provider, List<_MediaTitle> items) async {
    await _showExpandedRailSheet(
      context,
      title: provider.name,
      items: items,
      progressFor: _ringFor,
      onOpen: widget.onOpenTitle,
      onPlay: widget.onOpenTitle,
      onMetadata: widget.onMetadata,
    );
  }

  /// Watched fraction for a title from the watch history (null if none).
  double? _ringFor(String url) {
    final seconds = widget.resume[url] ?? 0;
    final duration = widget.resumeDuration[url] ?? 0;
    if (seconds <= 0 || duration <= 0) return null;
    return (seconds / duration).clamp(0.0, 1.0).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _blackBg,
      child: Column(
        children: [
          Row(
            children: [
              if (widget.showBack) _BackIconButton(onTap: widget.onBack),
              IconButton(
                icon: const Icon(Icons.mic_none, color: _text, size: 25),
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Speech recognition is unavailable')),
                  );
                },
              ),
              Expanded(
                child: _SearchBox(
                  controller: _controller,
                  onSubmit: _search,
                  onFilter: _filterProviders,
                  busy: _busy,
                ),
              ),
              IconButton(
                tooltip: _grid ? 'List view' : 'Grid view',
                icon: Icon(_grid ? Icons.view_list : Icons.grid_view,
                    color: _text, size: 24),
                onPressed: () => setState(() => _grid = !_grid),
              ),
            ],
          ),
          _MultiChipRow(
            labels: _typeLabels,
            selected: widget.typesOn,
            onToggle: (i) {
              widget.onToggleType(i);
              _rerun();
            },
          ),
          const SizedBox(height: 10),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_error != null && _resultsByProvider.isEmpty) {
      return ColoredBox(
        color: _blackBg,
        child: _ErrorView(
            message: _error!, onRetry: () => _search(_controller.text)),
      );
    }
    if (_busy && _resultsByProvider.isEmpty) {
      return const ColoredBox(color: _blackBg);
    }
    if (!_searched) {
      if (_controller.text.trim().isNotEmpty) {
        return const ColoredBox(color: _blackBg);
      }
      if (_history.isEmpty) {
        return const ColoredBox(color: _blackBg);
      }
      return ColoredBox(
        color: _blackBg,
        child: ListView(
          children: [
            for (final q in _history)
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        _controller.text = q;
                        _controller.selection = TextSelection.collapsed(
                            offset: _controller.text.length);
                        _search(q);
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(q,
                            style: const TextStyle(
                                color: _text, fontSize: 18)),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: _white, size: 24),
                    onPressed: () => _removeHistory(q),
                  ),
                ],
              ),
            InkWell(
              onTap: _confirmClearHistory,
              child: Container(
                height: 50,
                color: _iconGray,
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.delete_sweep_outlined, color: _text, size: 20),
                    SizedBox(width: 8),
                    Text('Clear history',
                        style: TextStyle(
                            color: _text,
                            fontSize: 15,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }
    final activeProviders = [
      for (final p in widget.providers)
        if (_resultsByProvider[p.id]?.isNotEmpty == true) p,
    ];
    if (activeProviders.isEmpty) {
      if (_busy) return const ColoredBox(color: _blackBg);
      return const ColoredBox(
        color: _blackBg,
        child: Center(child: Text('No results', style: _mutedStyle)),
      );
    }
    if (_grid) {
      final all = <_MediaTitle>[
        for (final p in activeProviders)
          for (final t in _resultsByProvider[p.id]!) t,
      ];
      return ColoredBox(
        color: _blackBg,
        child: GridView.builder(
          padding: const EdgeInsets.all(6),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 4,
            mainAxisSpacing: 4,
            mainAxisExtent: 236,
          ),
          itemCount: all.length,
          itemBuilder: (context, i) {
            final t = all[i];
            return _PosterCard(
              title: t.name,
              posterUrl: t.posterUrl,
              episode: t.episode,
              rating: t.score,
              quality: t.quality,
              isDub: t.isDub,
              isSub: t.isSub,
              titleBelow: true,
              width: double.infinity,
              height: 194,
              ringProgress: _ringFor(t.url),
              onTap: () => widget.onOpenTitle(t),
              onLongPress: () => widget.onMetadata(t),
            );
          },
        ),
      );
    }
    return ColoredBox(
      color: _blackBg,
      child: ListView.builder(
        padding: EdgeInsets.zero,
        itemCount: activeProviders.length,
        itemBuilder: (context, index) {
          final p = activeProviders[index];
          final items = _resultsByProvider[p.id]!;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _RailHeader(
                title: p.name,
                onTap: () => _showProviderExpanded(p, items),
              ),
              for (final t in items) _resultRow(t),
            ],
          );
        },
      ),
    );
  }

  /// One search result as a list row: poster, title and metadata.
  Widget _resultRow(_MediaTitle t) {
    final ring = _ringFor(t.url);
    final meta = <String>[
      if (t.type.isNotEmpty) t.type,
      if (t.episode.isNotEmpty) t.episode,
      if (t.quality.isNotEmpty) t.quality,
      if (t.score.isNotEmpty) '★ ${t.score}',
    ].join('  ·  ');
    return InkWell(
      onTap: () => widget.onOpenTitle(t),
      onLongPress: () => widget.onMetadata(t),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(_radius),
              child: SizedBox(
                width: 64,
                height: 92,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _posterImage(t.posterUrl),
                    if (ring != null)
                      Center(
                        child: SizedBox(
                          width: 32,
                          height: 32,
                          child: CircularProgressIndicator(
                            value: ring,
                            strokeWidth: 2,
                            color: _white,
                            backgroundColor: const Color(0x33FFFFFF),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: _text,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _mutedStyle),
                  ],
                  if (t.isDub || t.isSub) ...[
                    const SizedBox(height: 4),
                    Text(
                      [if (t.isDub) 'Dub', if (t.isSub) 'Sub'].join(' · '),
                      style: const TextStyle(color: _grayText, fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- library ----

class _LibraryView extends StatefulWidget {
  const _LibraryView({
    required this.favorites,
    required this.status,
    required this.resume,
    required this.resumeDuration,
    required this.resumeTitles,
    required this.showBack,
    required this.onBack,
    required this.onOpenTitle,
    required this.onMetadata,
  });

  final List<Map<String, dynamic>> favorites;
  final Map<String, String> status;
  final Map<String, int> resume;
  final Map<String, int> resumeDuration;

  /// What is known about each title that has watch progress, keyed by url.
  final Map<String, Map<String, dynamic>> resumeTitles;
  final bool showBack;
  final VoidCallback onBack;
  final void Function(_MediaTitle) onOpenTitle;
  final void Function(_MediaTitle) onMetadata;

  @override
  State<_LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<_LibraryView>
    with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  late TabController _tabs;

  /// CloudStream's library sorting (ListSorting in LibraryViewModel.kt).
  String _sort = 'None';

  static const List<String> _sortOptions = [
    'None',
    'Rating: High to Low',
    'Rating: Low to High',
    'Alphabetical: A to Z',
    'Alphabetical: Z to A',
  ];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: _watchTypes.length + 2, vsync: this);
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
  }

  void _sortEntries(List<Map<String, dynamic>> entries) {
    double score(Map<String, dynamic> e) =>
        double.tryParse((e['score'] ?? '').toString()) ?? 0;
    String name(Map<String, dynamic> e) =>
        (e['name'] ?? '').toString().toLowerCase();
    switch (_sort) {
      case 'Rating: High to Low':
        entries.sort((a, b) => score(b).compareTo(score(a)));
        break;
      case 'Rating: Low to High':
        entries.sort((a, b) => score(a).compareTo(score(b)));
        break;
      case 'Alphabetical: A to Z':
        entries.sort((a, b) => name(a).compareTo(name(b)));
        break;
      case 'Alphabetical: Z to A':
        entries.sort((a, b) => name(b).compareTo(name(a)));
        break;
    }
  }

  Future<void> _pickSort() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _boxItem,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Sort by', style: _titleStyle),
              ),
            ),
            for (final option in _sortOptions)
              _CheckRow(
                label: option,
                selected: _sort == option,
                onTap: () => Navigator.pop(ctx, option),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _sort = picked);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ColoredBox(
          color: _blackBg,
          child: Column(
            children: [
              Row(
                children: [
                  if (widget.showBack)
                    _BackIconButton(onTap: widget.onBack),
                  const Padding(
                    padding: EdgeInsets.only(left: 10),
                    child: Icon(Icons.extension_outlined, color: _text, size: 25),
                  ),
                  Expanded(
                    child: _SearchBox(
                      controller: _controller,
                      onSubmit: (_) => setState(() {}),
                      onChanged: (_) => setState(() {}),
                      onFilter: () => setState(() {}),
                      hint: 'Search.',
                    ),
                  ),
                ],
              ),
              Expanded(
                child: ColoredBox(
                  color: _blackBg,
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      _continuePage(),
                      for (final status in _watchTypes) _page(status),
                      _page(''),
                    ],
                  ),
                ),
              ),
              Container(
                height: 40,
                color: _blackBg,
                child: TabBar(
                  controller: _tabs,
                  isScrollable: true,
                  labelColor: _blackBg,
                  unselectedLabelColor: _text,
                  labelStyle: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600),
                  indicator: BoxDecoration(
                    color: _text,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  indicatorSize: TabBarIndicatorSize.tab,
                  indicatorPadding:
                      const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
                  dividerColor: Colors.transparent,
                  tabs: [
                    for (final label in [
                      'Continue',
                      ..._watchTypes,
                      'Favorites'
                    ])
                      Tab(text: label),
                  ],
                ),
              ),
            ],
          ),
        ),
        Positioned(
          right: 16,
          bottom: 56,
          child: FloatingActionButton.extended(
            heroTag: 'library-sort-fab',
            backgroundColor: _grayBg,
            foregroundColor: _text,
            elevation: 0,
            onPressed: _pickSort,
            icon: const Icon(Icons.sort, color: _text, size: 20),
            label: Text('Sort',
                style: const TextStyle(
                    color: _text, fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    );
  }

  Widget _page(String status) {
    final query = _controller.text.trim().toLowerCase();
    final entries = [
      for (final e in widget.favorites)
        if ((widget.status[e['url']] ?? '') == status &&
            (query.isEmpty ||
                (e['name'] ?? '').toString().toLowerCase().contains(query)))
          e,
    ];
    _sortEntries(entries);
    if (entries.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(30),
          child: Text('Nothing here yet', style: _mutedStyle),
        ),
      );
    }
    return _titleGrid(entries);
  }

  /// Continue watching: everything with watch progress, most recent first,
  /// whether or not it is in the favorites.
  Widget _continuePage() {
    final query = _controller.text.trim().toLowerCase();
    final entries = <Map<String, dynamic>>[];
    for (final url in widget.resumeTitles.keys.toList().reversed) {
      final info = widget.resumeTitles[url];
      if (info == null || (widget.resume[url] ?? 0) <= 0) continue;
      final name = (info['name'] ?? '').toString();
      if (query.isNotEmpty && !name.toLowerCase().contains(query)) continue;
      entries.add(<String, dynamic>{...info, 'url': url});
    }
    _sortEntries(entries);
    if (entries.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(30),
          child: Text('Nothing to continue yet', style: _mutedStyle),
        ),
      );
    }
    return _titleGrid(entries);
  }

  Widget _titleGrid(List<Map<String, dynamic>> entries) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 70),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
        mainAxisExtent: 236,
      ),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        final title = _MediaTitle.fromLibrary(e);
        final seconds = widget.resume[title.url] ?? 0;
        final duration = widget.resumeDuration[title.url] ?? 0;
        return _PosterCard(
          title: title.name,
          posterUrl: title.posterUrl,
          rating: title.score,
          episode: title.episode,
          titleBelow: true,
          ringProgress: seconds > 0 && duration > 0
              ? (seconds / duration).clamp(0.0, 1.0).toDouble()
              : null,
          onTap: () => widget.onOpenTitle(title),
          onLongPress: () => widget.onMetadata(title),
        );
      },
    );
  }
}

// ---- downloads / settings ----

class _DownloadsView extends StatefulWidget {
  const _DownloadsView({required this.showBack, required this.onBack});

  final bool showBack;
  final VoidCallback onBack;

  @override
  State<_DownloadsView> createState() => _DownloadsViewState();
}

class _DownloadsViewState extends State<_DownloadsView> {
  @override
  void initState() {
    super.initState();
    unawaited(MediaDownloads.instance.load());
  }

  Future<void> _open(MediaDownload item) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final path = await MediaDownloads.instance.pathFor(item);
    if (!mounted) return;
    if (path == null) {
      messenger?.showSnackBar(
          const SnackBar(content: Text('The downloaded file is missing')));
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CloudStreamPlayerScreen(
        title: item.titleName,
        link: PlayerLink(
          videoUrl: Uri.file(path).toString(),
          sources: [
            PlayerSource(
              url: Uri.file(path).toString(),
              label: 'Downloaded',
            ),
          ],
          subtitles: [
            for (var i = 0; i < item.subtitlePaths.length; i++)
              PlayerSubtitle(
                url: Uri.file(item.subtitlePaths[i]).toString(),
                label: 'Sub ${i + 1}',
              ),
          ],
        ),
        episodes: [PlayerEpisode(name: item.entryName)],
      ),
    ));
  }

  String _stateText(MediaDownload item) {
    if (item.isDone) return 'Downloaded';
    if (item.state == 'failed') {
      final reason = item.error.trim();
      if (reason.isEmpty) return 'Failed';
      return 'Failed: ${reason.length > 90 ? reason.substring(0, 90) : reason}';
    }
    if (item.state == 'paused') return 'Paused · ${item.received}/${item.total}';
    if (item.total > 0) {
      final percent = (item.progress * 100).round();
      final speed = item.speed > 0 ? ' · ${_speed(item.speed)}' : '';
      final eta = item.speed > 0 ? ' · ${_eta(item)}' : '';
      if (item.playlist) {
        return '$percent%$speed$eta · ${item.received}/${item.total} segments';
      }
      return '$percent% · ${_size(item.received)} / ${_size(item.total)}$speed$eta';
    }
    return item.state == 'running' ? 'Downloading…' : 'Queued';
  }

  static String _speed(double bytesPerSecond) {
    final mb = bytesPerSecond / (1024 * 1024);
    if (mb >= 1) return '${mb.toStringAsFixed(1)} MB/s';
    return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
  }

  static String _eta(MediaDownload item) {
    if (item.speed <= 0) return '';
    final remaining = item.playlist
        ? (item.received > 0
            ? item.bytes / item.received * (item.total - item.received)
            : 0.0)
        : (item.total - item.received).toDouble();
    if (remaining <= 0) return '';
    final seconds = (remaining / item.speed).round();
    if (seconds < 60) return '${seconds}s left';
    return '${(seconds / 60).ceil()}m left';
  }

  static String _size(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    return mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(1)} GB'
        : '${mb.toStringAsFixed(0)} MB';
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _blackBg,
      child: ListenableBuilder(
        listenable: MediaDownloads.instance,
        builder: (context, _) {
          final items = MediaDownloads.instance.items;
          return Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    if (widget.showBack)
                      _BackIconButton(onTap: widget.onBack),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Internal Storage',
                              style: TextStyle(color: _text, fontSize: 14)),
                          const SizedBox(height: 5),
                          Text(
                            items.isEmpty
                                ? 'No downloads'
                                : '${items.length} items',
                            style: const TextStyle(
                                color: _grayText, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      onPressed: () =>
                          unawaited(MediaDownloads.instance.refresh()),
                      icon: const Icon(Icons.refresh, color: _text, size: 22),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? const Center(
                        child: Text('There are currently no downloads.',
                            style: TextStyle(color: _text, fontSize: 15)),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 20),
                        itemCount: items.length,
                        itemBuilder: (context, index) =>
                            _downloadTile(items[index]),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _downloadTile(MediaDownload item) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: _boxItem,
        borderRadius: BorderRadius.circular(_radius),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(_radius),
        onTap: item.isDone ? () => unawaited(_open(item)) : null,
        child: Row(
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(_radius)),
              child: SizedBox(
                width: 90,
                height: 60,
                child: _posterImage(item.posterUrl),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.titleName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _text, fontSize: 14)),
                  const SizedBox(height: 2),
                  Text(item.entryName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: _grayText, fontSize: 12)),
                  const SizedBox(height: 4),
                  if (!item.isDone)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: item.total > 0 ? item.progress : null,
                        minHeight: 3,
                        backgroundColor: const Color(0x33FFFFFF),
                        color: _primary,
                      ),
                    ),
                  const SizedBox(height: 3),
                  Text(_stateText(item),
                      style: TextStyle(
                          color: item.isDone ? _primary : _grayText,
                          fontSize: 11)),
                ],
              ),
            ),
            if (item.isDone)
              IconButton(
                onPressed: () => unawaited(_open(item)),
                icon: const Icon(Icons.play_arrow, color: _text, size: 24),
              ),
            if (item.playlist && item.isActive)
              IconButton(
                onPressed: () =>
                    unawaited(MediaDownloads.instance.togglePause(item)),
                icon: Icon(
                    item.paused ? Icons.play_arrow : Icons.pause,
                    color: _grayText,
                    size: 21),
              ),
            if (item.state == 'failed')
              IconButton(
                tooltip: 'Retry',
                onPressed: () => unawaited(MediaDownloads.instance.retry(item)),
                icon: const Icon(Icons.refresh, color: _grayText, size: 21),
              ),
            IconButton(
              onPressed: () => unawaited(MediaDownloads.instance.remove(item)),
              icon: const Icon(Icons.delete_outline,
                  color: _grayText, size: 21),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsView extends StatefulWidget {
  const _SettingsView({
    required this.provider,
    required this.manifest,
    required this.showBack,
    required this.onBack,
    required this.onPickProvider,
    required this.onClearWatchHistory,
    required this.onClearSearchHistory,
    this.onSignOut,
    this.onExtensionUpdated,
  });

  final _ProviderInfo provider;
  final ExtensionManifest manifest;
  final bool showBack;
  final VoidCallback onBack;
  final VoidCallback onPickProvider;
  final Future<void> Function() onClearWatchHistory;
  final Future<void> Function() onClearSearchHistory;
  final Future<void> Function()? onSignOut;
  final Future<void> Function()? onExtensionUpdated;

  @override
  State<_SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<_SettingsView> {
  bool _checkingUpdate = false;

  Future<void> _showInfo(String title, String message) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _boxItem,
        title: Text(title, style: _titleStyle),
        content: Text(message, style: _bodyStyle),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close', style: TextStyle(color: _text)),
          ),
        ],
      ),
    );
  }

  /// Checks the official registry for this extension and offers the newest
  /// release. The install is the same host task as a marketplace update, so
  /// it appears in the task bar and notification while it runs.
  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    final info =
        await ExtensionUpdateService.instance.checkForUpdate(widget.manifest.id);
    if (!mounted) return;
    setState(() => _checkingUpdate = false);
    if (info.error.isNotEmpty) {
      await _showInfo('Update check failed', info.error);
      return;
    }
    final listing = info.listing;
    if (listing == null) {
      await _showInfo(
        'Up to date',
        '${widget.manifest.name} is up to date (v${widget.manifest.version}).',
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _boxItem,
        title: const Text('Update available', style: _titleStyle),
        content: Text(
          '${widget.manifest.name} ${listing.manifest.version} is available.\n'
          'You have ${widget.manifest.version}.\n\n'
          'The extension will close after the update. Reopen it to use the new version.',
          style: _bodyStyle,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Later', style: TextStyle(color: _grayText)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Update',
              style: TextStyle(color: _primary, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final error =
        await ExtensionTaskService.instance.install(listing, update: true);
    if (!mounted) return;
    if (error != null) {
      await _showInfo('Update failed', error);
      return;
    }
    final updated = widget.onExtensionUpdated;
    if (updated != null) {
      await updated();
    } else {
      await _showInfo(
        'Updated',
        '${listing.manifest.name} was updated to '
        'v${listing.manifest.version}. Reopen the extension to use it.',
      );
    }
  }

  Future<void> _confirmSignOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _boxItem,
        title: const Text('Switch account?', style: _titleStyle),
        content: const Text(
          'This removes the access code stored on this phone. '
          'You will need to enter a code again to unlock the extension.',
          style: _bodyStyle,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: _grayText)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Sign out',
              style: TextStyle(color: _primary, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
    if (ok == true) await widget.onSignOut?.call();
  }

  Future<void> _pickSeek() async {
    const options = [5, 10, 15, 30];
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: _boxItem,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Seek step', style: _titleStyle),
              ),
            ),
            for (final seconds in options)
              _CheckRow(
                label: '$seconds seconds',
                selected: MediaSettings.seekSeconds == seconds,
                onTap: () => Navigator.pop(ctx, seconds),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => MediaSettings.seekSeconds = picked);
    await MediaSettings.save();
  }

  Future<void> _pickResize() async {
    const labels = ['Fit to screen', 'Stretch', 'Zoom', 'Fill width'];
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: _boxItem,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Player resize mode', style: _titleStyle),
              ),
            ),
            for (var i = 0; i < labels.length; i++)
              _CheckRow(
                label: labels[i],
                selected: MediaSettings.resizeMode == i,
                onTap: () => Navigator.pop(ctx, i),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => MediaSettings.resizeMode = picked);
    await MediaSettings.save();
  }

  Future<void> _pickSubtitleDelay() async {
    const options = [-1000, -500, 0, 500, 1000, 2000];
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: _boxItem,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Subtitle delay', style: _titleStyle),
              ),
            ),
            for (final ms in options)
              _CheckRow(
                label: ms == 0 ? 'None' : '${ms > 0 ? '+' : ''}$ms ms',
                selected: MediaSettings.subtitleDelayMs == ms,
                onTap: () => Navigator.pop(ctx, ms),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => MediaSettings.subtitleDelayMs = picked);
    await MediaSettings.save();
  }

  Future<void> _showAbout() {
    final manifest = widget.manifest;
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _boxItem,
        title: Text(manifest.name, style: _titleStyle),
        content: Text(manifest.description, style: _bodyStyle),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close', style: TextStyle(color: _text)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    final manifest = widget.manifest;
    return ColoredBox(
      color: _blackBg,
      child: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 20, 10),
            child: Row(
              children: [
                if (widget.showBack) _BackIconButton(onTap: widget.onBack),
                const SizedBox(width: 4),
                const Expanded(child: Text('Settings', style: _titleStyle)),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, 6),
            child: Text('General',
                style: TextStyle(
                    color: _grayText,
                    fontSize: 13,
                    fontWeight: FontWeight.bold)),
          ),
          _SettingsRow(
            title: 'Provider',
            value: provider.name,
            onTap: widget.onPickProvider,
          ),
          if (manifest.access != null) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 10, 20, 6),
              child: Text('Account',
                  style: TextStyle(
                      color: _grayText,
                      fontSize: 13,
                      fontWeight: FontWeight.bold)),
            ),
            _SettingsRow(
              title: 'Switch account',
              value: 'Sign out',
              onTap: _confirmSignOut,
            ),
          ],
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, 6),
            child: Text('Player',
                style: TextStyle(
                    color: _grayText,
                    fontSize: 13,
                    fontWeight: FontWeight.bold)),
          ),
          _SettingsRow(
            title: 'Autoplay next episode',
            value: MediaSettings.autoplayNext ? 'On' : 'Off',
            onTap: () async {
              setState(() =>
                  MediaSettings.autoplayNext = !MediaSettings.autoplayNext);
              await MediaSettings.save();
            },
          ),
          _SettingsRow(
            title: 'Seek step',
            value: '${MediaSettings.seekSeconds} seconds',
            onTap: _pickSeek,
          ),
          _SettingsRow(
            title: 'Player resize mode',
            value: const ['Fit to screen', 'Stretch', 'Zoom', 'Fill width'][
                MediaSettings.resizeMode.clamp(0, 3)],
            onTap: _pickResize,
          ),
          _SettingsRow(
            title: 'Resume last episode',
            value: MediaSettings.rememberEpisode ? 'On' : 'Off',
            onTap: () async {
              setState(() =>
                  MediaSettings.rememberEpisode = !MediaSettings.rememberEpisode);
              await MediaSettings.save();
            },
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, 6),
            child: Text('Subtitles',
                style: TextStyle(
                    color: _grayText,
                    fontSize: 13,
                    fontWeight: FontWeight.bold)),
          ),
          _SettingsRow(
            title: 'Subtitle delay',
            value: MediaSettings.subtitleDelayMs == 0
                ? 'None'
                : '${MediaSettings.subtitleDelayMs > 0 ? '+' : ''}${MediaSettings.subtitleDelayMs} ms',
            onTap: _pickSubtitleDelay,
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, 6),
            child: Text('Data',
                style: TextStyle(
                    color: _grayText,
                    fontSize: 13,
                    fontWeight: FontWeight.bold)),
          ),
          _SettingsRow(
            title: 'Clear watch history',
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: _boxItem,
                  title: const Text('Clear watch history',
                      style: _titleStyle),
                  content: const Text(
                      'This will permanently delete Continue Watching and episode progress.\nAre you sure?',
                      style: _bodyStyle),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel',
                          style: TextStyle(color: _grayText)),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Clear',
                          style: TextStyle(
                              color: _primary,
                              fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              );
              if (ok == true) await widget.onClearWatchHistory();
            },
          ),
          _SettingsRow(
            title: 'Clear search history',
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: _boxItem,
                  title: const Text('Clear search history',
                      style: _titleStyle),
                  content: const Text(
                      'This will permanently delete search history.\nAre you sure?',
                      style: _bodyStyle),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel',
                          style: TextStyle(color: _grayText)),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Clear',
                          style: TextStyle(
                              color: _primary,
                              fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              );
              if (ok == true) await widget.onClearSearchHistory();
            },
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, 6),
            child: Text('About',
                style: TextStyle(
                    color: _grayText,
                    fontSize: 13,
                    fontWeight: FontWeight.bold)),
          ),
          _SettingsRow(
            title: 'Extension',
            value: '${manifest.name} ${manifest.version}',
            onTap: _showAbout,
          ),
          _SettingsRow(
            title: 'Check for updates',
            value: _checkingUpdate ? 'Checking…' : '',
            onTap: _checkingUpdate ? null : _checkForUpdates,
          ),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({required this.title, this.value = '', this.onTap});

  final String title;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            Expanded(
              child: Text(title,
                  style: const TextStyle(color: _text, fontSize: 16)),
            ),
            if (value.isNotEmpty)
              Text(value, style: const TextStyle(color: _grayText, fontSize: 14)),
            if (onTap != null)
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Icon(Icons.keyboard_arrow_right, color: _grayText),
              ),
          ],
        ),
      ),
    );
  }
}

// ---- title / result screen ----

class _NativeTitleScreen extends StatefulWidget {
  const _NativeTitleScreen({
    required this.title,
    required this.extensionId,
    required this.call,
    required this.initialSaved,
    required this.initialStatus,
    this.initialResume = 0,
    this.initialResumeEntry = '',
    this.episodeProgress = const {},
    this.onEpisodeProgress,
    this.onResumeEntryChanged,
    required this.onToggleFavorite,
    required this.onStatusChanged,
    required this.onResumeChanged,
    required this.onSearch,
    this.autoPlay = false,
  });

  final _MediaTitle title;
  final String extensionId;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) call;
  final bool initialSaved;
  final String initialStatus;
  final int initialResume;
  final String initialResumeEntry;

  /// Persisted watched fraction per episode key.
  final Map<String, double> episodeProgress;
  final void Function(String key, double fraction)? onEpisodeProgress;
  final void Function(String key)? onResumeEntryChanged;
  final void Function(_MediaTitle) onToggleFavorite;
  final void Function(String url, String status) onStatusChanged;
  final void Function(String url, int seconds, int durationSeconds)
      onResumeChanged;
  final void Function(String query) onSearch;
  final bool autoPlay;

  @override
  State<_NativeTitleScreen> createState() => _NativeTitleScreenState();
}

class _NativeTitleScreenState extends State<_NativeTitleScreen> {
  _TitleDetails? _details;
  bool _busy = true;
  String? _error;
  bool _expanded = false;
  bool _autoPlayed = false;
  late bool _saved;
  late String _status;

  /// Which season group is open.
  int _openSeason = 0;

  /// Selected audio track ("Sub"/"Dub") when the provider lists both.
  String _openAudio = '';
  bool _episodesAscending = true;

  /// Zero-based page of the open season's episode list. Long lists are paged
  /// (Netflix style) instead of dumping hundreds of cards in the list.
  int _episodesPage = 0;
  static const int _episodesPageSize = 12;

  /// Watched fraction (0-1) per episode, keyed by entry data/name/url,
  /// filled from the watch history on load and as playback reports progress.
  Map<String, double> get _episodeProgressMap => widget.episodeProgress;
  _Entry? _playingEntry;
  late String _resumeEntryKey;

  @override
  void initState() {
    super.initState();
    _saved = widget.initialSaved;
    _status = widget.initialStatus;
    _resumeEntryKey = widget.initialResumeEntry;
    _load();
  }

  _Entry? _resumeEntryFor(List<_Entry> entries) {
    if (_resumeEntryKey.isEmpty) return null;
    for (final e in entries) {
      final key = e.data.isNotEmpty ? e.data : e.name;
      if (key == _resumeEntryKey) return e;
    }
    return null;
  }

  /// Entries matching [audio], or every entry when no audio filter is active.
  List<_Entry> _entriesForAudio(List<_Entry> entries, String audio) {
    if (audio.isEmpty) return entries;
    return [
      for (final entry in entries)
        if (_audioOf(entry) == audio) entry,
    ];
  }

  /// The audio filter that is active: '' when the provider doesn't offer a
  /// choice, otherwise the selected track (defaulting to the first one).
  String _resolvedAudio(_TitleDetails details) {
    final audios = _audioOptions(details.entries);
    if (audios.length < 2) return '';
    return audios.contains(_openAudio) ? _openAudio : audios.first;
  }

  Future<void> _load() async {
    if (!_busy) {
      setState(() {
        _busy = true;
        _error = null;
      });
    }
    try {
      final res = await widget.call({
        'op': 'load',
        'provider': widget.title.providerId,
        'url': widget.title.url,
        'name': widget.title.name,
        'poster': widget.title.posterUrl,
      });
      final extensionError = res['error'];
      if (extensionError != null && extensionError.toString().isNotEmpty) {
        throw Exception(extensionError.toString());
      }
      if (!mounted) return;
      final details = _TitleDetails.fromMap(res);
      final audios = _audioOptions(details.entries);
      final defaultAudio = audios.length >= 2 ? audios.first : '';
      final resume = _resumeEntryFor(details.entries);
      var openAudio = defaultAudio;
      var openSeason = 0;
      if (resume != null) {
        final resumeAudio = _audioOf(resume);
        if (audios.length >= 2 && audios.contains(resumeAudio)) {
          openAudio = resumeAudio;
        }
        final groups = _seasonGroupsOf(
            _entriesForAudio(details.entries, openAudio), details.type == 'TV');
        for (var i = 0; i < groups.length; i++) {
          if (groups[i].episodes.contains(resume)) {
            openSeason = i;
            break;
          }
        }
      }
      setState(() {
        _details = details;
        _busy = false;
        _openAudio = openAudio;
        _openSeason = openSeason;
        _episodesPage = 0;
      });
      if (widget.autoPlay && !_autoPlayed && details.entries.isNotEmpty) {
        _autoPlayed = true;
        unawaited(_play(details.entries.first));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  Future<Map<String, dynamic>> _requestLinks(_Entry entry,
      {bool firstSource = false, bool forDownload = false}) {
    return widget.call({
      'op': 'links',
      'provider': widget.title.providerId,
      'titleUrl': widget.title.url,
      'titleName': widget.title.name,
      'poster': widget.title.posterUrl,
      'entryName': entry.name,
      'entryData': entry.data,
      'entryUrl': entry.url,
      if (firstSource) 'firstSource': true,
      if (forDownload) 'forDownload': true,
    });
  }

  Future<void> _play(_Entry entry) async {
    if (!mounted) return;
    final details = _details;
    final allEntries = details?.entries ?? <_Entry>[entry];
    // Keep next-episode autoplay on the audio track being watched (Sub stays
    // Sub, Dub stays Dub) instead of walking into the other track's entries.
    var entries = details == null
        ? allEntries
        : _entriesForAudio(allEntries, _resolvedAudio(details));
    final matches = (List<_Entry> list) => list.indexWhere((e) =>
        e.name == entry.name && e.data == entry.data && e.url == entry.url);
    if (matches(entries) < 0) entries = allEntries;
    var initialIndex = matches(entries);
    if (initialIndex < 0) initialIndex = 0;
    _playingEntry = entry;
    final entryKey = entry.data.isNotEmpty ? entry.data : entry.name;
    final savedKey = _resumeEntryKey;
    final isSavedEntry = savedKey.isNotEmpty && savedKey == entryKey;
    _resumeEntryKey = entryKey;
    widget.onResumeEntryChanged?.call(entryKey);
    final episodes = [
      for (final e in entries)
        PlayerEpisode(
          name: e.name,
          subtitle: e.subtitle,
          data: e.data,
          url: e.url,
        ),
    ];
    final isYouTube = widget.title.providerId == 'youtube';
    // The player opens right away: it starts on the first source the media
    // call pushes and keeps adding the rest while the call runs.
    final pending = _requestLinks(entry).then((result) {
      final link = PlayerLink.fromMap(result);
      if (link.videoUrl.isEmpty && link.sources.isEmpty) {
        throw Exception(
            (result['error'] ?? 'No playable stream found').toString());
      }
      return link;
    });
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CloudStreamPlayerScreen(
        title: widget.title.name,
        link: PlayerLink.fromMap(const <String, dynamic>{}),
        episodes: episodes,
        initialEpisode: initialIndex,
        startAt: MediaSettings.rememberEpisode &&
                (isSavedEntry || (initialIndex == 0 && savedKey.isEmpty))
            ? widget.initialResume
            : 0,
        pendingLink: pending,
        liveSources: MediaPushBus.instance.forExtension(widget.extensionId),
        resolveEpisode: (index) async {
          if (index < 0 || index >= entries.length) return null;
          final res = await _requestLinks(entries[index]);
          final resolved = PlayerLink.fromMap(res);
          if (resolved.videoUrl.isEmpty) {
            throw Exception(
                (res['error'] ?? 'No playable stream found').toString());
          }
          return resolved;
        },
        onProgress: (s, d) {
          widget.onResumeChanged(widget.title.url, s, d);
          if (mounted) {
            final e = _playingEntry;
            setState(() {
              if (e != null) {
                final key = e.data.isNotEmpty ? e.data : e.name;
                if (d > 0) {
                  widget.onEpisodeProgress?.call(
                      key, (s / d).clamp(0.0, 1.0).toDouble());
                }
              }
            });
          }
        },
        onEpisodeChanged: (index) {
          if (index >= 0 && index < entries.length) {
            _playingEntry = entries[index];
            final key = entries[index].data.isNotEmpty
                ? entries[index].data
                : entries[index].name;
            widget.onResumeEntryChanged?.call(key);
          }
        },
        loadSimilar: isYouTube
            ? () async {
                // YouTube has no "related" endpoint here, so the similar
                // drawer searches with the title and the uploader/artist,
                // then dedupes what comes back.
                final seen = <String>{widget.title.url};
                final items = <PlayerEpisode>[];
                for (final query in _similarQueries(_details?.cast ?? const [])
                    .take(3)) {
                  final res = await widget.call({
                    'op': 'search',
                    'provider': widget.title.providerId,
                    'query': query,
                  });
                  for (final m in _mapList(res['items'])) {
                    final t = _MediaTitle.fromMap(m);
                    if (t.url.isEmpty || !seen.add(t.url)) continue;
                    items.add(PlayerEpisode(
                      name: t.name,
                      subtitle: t.episode.isNotEmpty ? t.episode : t.type,
                      url: t.url,
                      data: t.posterUrl,
                    ));
                  }
                  if (items.length >= 30) break;
                }
                return items;
              }
            : null,
        resolveSimilar: isYouTube
            ? (episode) async {
                final res = await widget.call({
                  'op': 'links',
                  'provider': widget.title.providerId,
                  'titleUrl': episode.url,
                  'titleName': episode.name,
                  'poster': episode.data,
                  'entryName': episode.name,
                  'entryData': '',
                  'entryUrl': episode.url,
                });
                final resolved = PlayerLink.fromMap(res);
                if (resolved.videoUrl.isEmpty && resolved.sources.isEmpty) {
                  throw Exception(
                      (res['error'] ?? 'No playable stream found').toString());
                }
                return resolved;
              }
            : null,
      ),
    ));
  }

  /// Search queries for the similar drawer: the title itself, then the
  /// uploader/artist with the cleaned title, then the cleaned title and its
  /// parts (YouTube titles carry the artist in parentheses or after a dash).
  List<String> _similarQueries(List<String> cast) {
    final queries = <String>[];
    void add(String value) {
      final q = value.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (q.length < 3 || queries.contains(q)) return;
      queries.add(q);
    }

    final name = widget.title.name;
    add(name);
    final cleaned = name
        .replaceAll(RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]'), ' ')
        .replaceAll(
            RegExp(r'\b(official|video|lyrics?|audio|hd|mv|music)\b',
                caseSensitive: false),
            ' ')
        .trim();
    if (cast.isNotEmpty) {
      final head = cleaned.split(RegExp(r'\s*[-–|]\s*')).first;
      add('${cast.first} $head');
    }
    add(cleaned);
    for (final part in cleaned.split(RegExp(r'\s*[-–|]\s*'))) {
      add(part);
    }
    return queries;
  }

  /// Resolves [entry] and lets the user pick which source (server and
  /// resolution) to save for offline play.
  Future<void> _download(_Entry entry) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final tag = entry.data;
    final collected = <PlayerSource>[];
    final seen = <String>{};
    PlayerLink? resolvedLink;
    void collect(List<Map<String, dynamic>> rawSources) {
      for (final raw in rawSources) {
        final source = PlayerSource.fromMap(raw);
        if (source.url.isEmpty || !seen.add(source.url)) continue;
        collected.add(source);
      }
    }

    messenger?.showSnackBar(const SnackBar(content: Text('Resolving sources…')));
    final sub = MediaPushBus.instance
        .forExtension(widget.extensionId)
        .listen((event) {
      if (tag.isNotEmpty && (event['tag'] ?? '').toString() != tag) return;
      final sources = event['sources'];
      if (sources is! List) return;
      collect(<Map<String, dynamic>>[
        for (final raw in sources)
          if (raw is Map) Map<String, dynamic>.from(raw),
      ]);
    });
    try {
      final res =
          await _requestLinks(entry, firstSource: true, forDownload: true);
      final passError = (res['error'] ?? '').toString();
      if (passError.isNotEmpty) {
        messenger?.showSnackBar(SnackBar(content: Text(passError)));
        return;
      }
      resolvedLink = PlayerLink.fromMap(res);
      collect(resolvedLink.sources.map((s) => s.toMap()).toList());
    } catch (e) {
      messenger?.showSnackBar(SnackBar(
          content: Text(
              'Could not resolve sources: ${e.toString().replaceFirst('Exception: ', '')}')));
    } finally {
      await sub.cancel();
    }
    if (!mounted) return;
    final source = await showDownloadSourcePicker(context, collected,
        title: entry.name);
    if (source == null) return;
    final item = await MediaDownloads.instance.add(
      titleName: widget.title.name,
      titleUrl: widget.title.url,
      providerId: widget.title.providerId,
      entryName: entry.name,
      url: source.url,
      headers: source.headers,
      posterUrl: widget.title.posterUrl,
    );
    if (item != null && resolvedLink != null) {
      await MediaDownloads.instance.addSubtitles(item, [
        for (final subtitle in resolvedLink.subtitles)
          DownloadSubtitle(
            url: subtitle.url,
            label: subtitle.label,
            headers: subtitle.headers,
          ),
      ]);
    }
    messenger?.showSnackBar(SnackBar(
        content: Text(item == null
            ? 'Already downloading: ${entry.name}'
            : 'Download started: ${entry.name}')));
  }

  void _toggleFavorite() {
    setState(() => _saved = !_saved);
    widget.onToggleFavorite(widget.title);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.title;
    return Scaffold(
      backgroundColor: _blackBg,
      body: Stack(
        children: [
          Positioned.fill(child: _body(t)),
          Positioned(top: 0, left: 0, right: 0, child: _topBar(t)),
        ],
      ),
      floatingActionButton: _busy || _error != null || _details == null
          ? null
          : Builder(
              builder: (context) => FloatingActionButton.extended(
                heroTag: 'watch-status-fab',
                onPressed: () => _showStatusSheet(context, _status, (value) {
                  setState(() => _status = value);
                  widget.onStatusChanged(widget.title.url, value);
                }),
                backgroundColor: _grayBg,
                elevation: 0,
                icon: Icon(Icons.bookmark,
                    color: _status.isEmpty ? _white : _primary, size: 20),
                label: Text(_status.isEmpty ? 'None' : _status,
                    style: TextStyle(
                        color: _status.isEmpty ? _white : _primary,
                        fontWeight: FontWeight.bold)),
              ),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }

  /// Back / favorite / share / search overlaid on the hero image like the
  /// Netflix mobile detail page.
  Widget _topBar(_MediaTitle t) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back, color: _white, size: 25),
                onPressed: () => Navigator.maybePop(context),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(
                  _saved ? Icons.favorite : Icons.favorite_border,
                  color: _saved ? _primary : _white,
                  size: 23,
                ),
                onPressed: _toggleFavorite,
              ),
              IconButton(
                icon: const Icon(Icons.share_outlined, color: _white, size: 22),
                onPressed: () async {
                  final link = MediaOpenRequest(
                    extensionId: widget.extensionId,
                    providerId: t.providerId,
                    url: t.url,
                    name: t.name,
                    poster: t.posterUrl,
                    type: t.type,
                    score: t.score,
                  ).toLink();
                  await Clipboard.setData(ClipboardData(text: link));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Link copied')),
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.search, color: _white, size: 24),
                onPressed: () => widget.onSearch(t.name),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(_MediaTitle t) {
    if (_busy) {
      return const ColoredBox(color: _blackBg, child: _LoadingView());
    }
    if (_error != null) {
      return ColoredBox(
        color: _blackBg,
        child: _ErrorView(
          message: _error!,
          onRetry: _load,
        ),
      );
    }
    final details = _details;
    if (details == null) return const SizedBox.shrink();
    final poster = details.posterUrl.isNotEmpty ? details.posterUrl : t.posterUrl;
    final audio = _resolvedAudio(details);
    final resumeEntry = _resumeEntry(details, audio);
    final startEntry = _startEntry(details, audio, resumeEntry);
    final hasTrailer = details.trailerUrl.isNotEmpty;
    final VoidCallback? heroAction = hasTrailer
        ? () => unawaited(_openTrailer(details.trailerUrl))
        : startEntry != null
            ? () => _play(startEntry)
            : null;
    final meta = <String>[
      if (details.type.isNotEmpty) details.type,
      if (details.year.isNotEmpty) details.year,
      if (details.score.trim().isNotEmpty) _scoreLabel(details.score),
      if (details.status.isNotEmpty) details.status,
    ];
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        _hero(poster, hasTrailer, heroAction),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.name,
                  style: const TextStyle(
                      color: _white,
                      fontSize: 25,
                      fontWeight: FontWeight.w800,
                      height: 1.15)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (t.providerName.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2A2B2F),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(t.providerName,
                          style: const TextStyle(
                              color: _white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold)),
                    ),
                  for (final item in meta)
                    Text(item,
                        style: const TextStyle(
                            color: _white,
                            fontSize: 15,
                            fontWeight: FontWeight.w400)),
                ],
              ),
              if (details.description.isNotEmpty) ...[
                const SizedBox(height: 12),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Text(
                    details.description,
                    maxLines: _expanded ? null : 4,
                    overflow: _expanded
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: _text, fontSize: 15, height: 1.4),
                  ),
                ),
              ],
              if (details.cast.isNotEmpty) ...[
                const SizedBox(height: 16),
                _castRow(details.cast),
              ],
              if (details.tags.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in details.tags)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 15, vertical: 9),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E1E),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(tag,
                            style: const TextStyle(
                                color: _text,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600)),
                      ),
                  ],
                ),
              ],
              if (details.entries.isNotEmpty) ...[
                const SizedBox(height: 16),
                _actionRow(details, resumeEntry, startEntry),
              ],
              ..._episodesSection(details),
              const SizedBox(height: 96),
            ],
          ),
        ),
      ],
    );
  }

  /// The hero backdrop (3:2, fading to black) with the centered play button
  /// and the "Trailer" (or "Play") caption in the bottom-left corner.
  Widget _hero(String poster, bool trailer, VoidCallback? onPlay) {
    return SizedBox(
      height: 264,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _posterImage(poster),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.0, 0.3, 0.68, 1.0],
                colors: [
                  Color(0x99000000),
                  Color(0x00000000),
                  Color(0x66000000),
                  Color(0xFF000000),
                ],
              ),
            ),
          ),
          if (onPlay != null) ...[
            Center(
              child: Material(
                color: const Color(0x8C000000),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onPlay,
                  child: const SizedBox(
                    width: 72,
                    height: 72,
                    child: Icon(Icons.play_arrow_rounded,
                        color: _white, size: 46),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 16,
              bottom: 16,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onPlay,
                child: Text(
                  trailer ? 'Trailer' : 'Play',
                  style: const TextStyle(
                      color: _white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      shadows: [
                        Shadow(color: Colors.black, blurRadius: 8),
                      ]),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Circular cast avatars with names underneath, scrollable sideways.
  Widget _castRow(List<String> cast) {
    return SizedBox(
      height: 110,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: cast.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final name = cast[i];
          final initials = name
              .split(RegExp(r'\s+'))
              .where((part) => part.isNotEmpty)
              .take(2)
              .map((part) => part[0].toUpperCase())
              .join();
          return SizedBox(
            width: 84,
            child: Column(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _iconGray,
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0x33FFFFFF)),
                  ),
                  child: Text(initials,
                      style: const TextStyle(
                          color: _text,
                          fontSize: 20,
                          fontWeight: FontWeight.bold)),
                ),
                const SizedBox(height: 6),
                Text(name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: _text,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.2)),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _actionRow(
      _TitleDetails details, _Entry? resumeEntry, _Entry? startEntry) {
    final main = resumeEntry ?? startEntry ?? details.entries.first;
    return Row(
      children: [
        Expanded(
          child: _ActionButton(
            label: resumeEntry != null ? 'Resume' : 'Play',
            icon: Icons.play_arrow_rounded,
            primary: true,
            onPressed: () => _play(main),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _ActionButton(
            label: 'Download',
            icon: Icons.download_outlined,
            onPressed: () => _download(main),
          ),
        ),
      ],
    );
  }

  /// Formats a numeric score as "9.0/10.0" like the Eclipsia/AniList row.
  String _scoreLabel(String score) {
    final text = score.trim();
    final value = double.tryParse(text);
    if (value != null && value > 0 && value <= 10) {
      return '${value.toStringAsFixed(1)}/10.0';
    }
    return text;
  }

  /// Where Play (and Download) starts: the resume entry, or the first episode
  /// of the selected season/audio track when browsing a specific one.
  _Entry? _startEntry(
      _TitleDetails details, String audio, _Entry? resumeEntry) {
    if (resumeEntry != null) return resumeEntry;
    final audioEntries = _entriesForAudio(details.entries, audio);
    if (audioEntries.isEmpty) return null;
    final groups = _seasonGroupsOf(audioEntries, details.type == 'TV');
    if (groups.length > 1) {
      final open = _openSeason.clamp(0, groups.length - 1).toInt();
      final season = groups[open].episodes;
      if (season.isNotEmpty) return season.first;
    }
    return audioEntries.first;
  }

  /// The entry to resume: the last watched episode, when it has progress and
  /// belongs to the selected audio track.
  _Entry? _resumeEntry(_TitleDetails details, String audio) {
    if (details.entries.length <= 1) return null;
    final resume = _resumeEntryFor(details.entries);
    if (resume == null) return null;
    if (audio.isNotEmpty && _audioOf(resume) != audio) return null;
    final progress = _episodeProgressMap[resume.data] ??
        _episodeProgressMap[resume.name] ??
        0.0;
    return progress > 0.01 ? resume : null;
  }

  Future<void> _openTrailer(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the trailer')));
    }
  }

  /// The episode list, grouped by season and paged (12 per page) like the
  /// Netflix mobile detail page: sort chip + count, Sub/Dub audio filter,
  /// season chips, numbered cards with thumbnails, and Prev/Next paging for
  /// long runs of episodes.
  List<Widget> _episodesSection(_TitleDetails details) {
    if (details.entries.isEmpty) return const [];
    // A movie has just the Play/Download buttons above; only shows (or
    // multi-entry results) get an episode list.
    if (details.type != 'TV' && details.entries.length <= 1) return const [];
    final audios = _audioOptions(details.entries);
    final audio = _resolvedAudio(details);
    final audioEntries = _entriesForAudio(details.entries, audio);
    final groups = _seasonGroupsOf(audioEntries, details.type == 'TV');
    final open =
        groups.isEmpty ? 0 : _openSeason.clamp(0, groups.length - 1).toInt();
    final group = groups.isEmpty
        ? const _SeasonGroup(episodes: <_Entry>[], title: 'Episodes')
        : groups[open];
    final total = group.episodes.length;
    final ordered = _ordered(group.episodes);
    final pageCount =
        (ordered.length + _episodesPageSize - 1) ~/ _episodesPageSize;
    final page =
        _episodesPage.clamp(0, pageCount <= 0 ? 0 : pageCount - 1).toInt();
    final start = page * _episodesPageSize;
    final end = (start + _episodesPageSize).clamp(0, ordered.length).toInt();
    final visible = ordered.sublist(start, end);
    final rows = <Widget>[];
    for (var i = 0; i < visible.length; i++) {
      final position = start + i;
      final number = _episodesAscending
          ? position + 1
          : ordered.length - position;
      rows.add(_episodeItem(visible[i], number));
    }
    return [
      const SizedBox(height: 8),
      Row(
        children: [
          GestureDetector(
            onTap: () => setState(() {
              _episodesAscending = !_episodesAscending;
              _episodesPage = 0;
            }),
            child: _filterChip(
              label: 'Ep',
              selected: false,
              color: _iconGray,
              trailing: Icon(
                _episodesAscending
                    ? Icons.arrow_upward
                    : Icons.arrow_downward,
                color: _text,
                size: 17,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            total == 1 ? '1 Episode' : '$total Episodes',
            style: const TextStyle(
                color: _text, fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const Spacer(),
          if (pageCount > 1)
            Text('${page + 1} / $pageCount',
                style: const TextStyle(
                    color: _grayText,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
        ],
      ),
      if (audios.length >= 2) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final track in audios)
              GestureDetector(
                onTap: () => setState(() {
                  final previousTitle = groups.isEmpty ? '' : groups[open].title;
                  _openAudio = track;
                  _episodesPage = 0;
                  final nextGroups = _seasonGroupsOf(
                    _entriesForAudio(details.entries, track),
                    details.type == 'TV',
                  );
                  final matching = nextGroups
                      .indexWhere((group) => group.title == previousTitle);
                  _openSeason = matching >= 0 ? matching : 0;
                }),
                child: _filterChip(
                  label: track,
                  selected: track == audio,
                  icon: track.toLowerCase() == 'dub'
                      ? Icons.record_voice_over_outlined
                      : track.toLowerCase() == 'sub'
                          ? Icons.subtitles_outlined
                          : Icons.audiotrack_outlined,
                ),
              ),
          ],
        ),
      ],
      if (groups.length > 1) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var i = 0; i < groups.length; i++)
              GestureDetector(
                onTap: () => setState(() {
                  _openSeason = i;
                  _episodesPage = 0;
                }),
                child: _filterChip(
                  label: groups[i].title,
                  selected: i == open,
                ),
              ),
          ],
        ),
      ],
      const SizedBox(height: 10),
      ...rows,
      if (pageCount > 1) _paginationBar(page, pageCount, ordered.length),
    ];
  }

  /// A rounded filter chip used for the episode sort toggle, the Sub/Dub
  /// audio switch and the season picker. Selected chips use the media accent.
  Widget _filterChip({
    required String label,
    required bool selected,
    Color? color,
    IconData? icon,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: selected ? _primary : (color ?? _iconGray),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: _white, size: 16),
            const SizedBox(width: 5),
          ],
          Text(label,
              style: const TextStyle(
                  color: _white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600)),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _paginationBar(int page, int pageCount, int episodeCount) {
    final first = page * _episodesPageSize + 1;
    final last = ((page + 1) * _episodesPageSize)
        .clamp(0, episodeCount)
        .toInt();
    Widget nav({
      required String label,
      required bool forward,
      required int target,
      required bool enabled,
    }) {
      final color = enabled ? _text : const Color(0xFF5A5C62);
      return SizedBox(
        height: 38,
        child: TextButton(
          onPressed:
              enabled ? () => setState(() => _episodesPage = target) : null,
          style: TextButton.styleFrom(
            backgroundColor: _iconGray,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: Color(0x33FFFFFF)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!forward) Icon(Icons.chevron_left, color: color, size: 20),
              Text(label,
                  style: TextStyle(
                      color: color, fontSize: 14, fontWeight: FontWeight.w700)),
              if (forward) Icon(Icons.chevron_right, color: color, size: 20),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Column(
        children: [
          Text('Showing $first–$last of $episodeCount',
              style: const TextStyle(color: _grayText, fontSize: 12.5)),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              nav(
                label: 'Prev',
                forward: false,
                target: page - 1,
                enabled: page > 0,
              ),
              const SizedBox(width: 12),
              Text('Page ${page + 1} of $pageCount',
                  style: const TextStyle(
                      color: _white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
              const SizedBox(width: 12),
              nav(
                label: 'Next',
                forward: true,
                target: page + 1,
                enabled: page < pageCount - 1,
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<_Entry> _ordered(List<_Entry> episodes) => _episodesAscending
      ? episodes
      : episodes.reversed.toList();

  /// A Netflix-style episode line: "3. Title". Names the provider already
  /// numbered ("Episode 3", "Ep 3 · Sub", "3. Title") are kept as they are
  /// once the audio marker is stripped by the Sub/Dub filter; "S1E3 Title"
  /// becomes "3. Title".
  String _episodeLabel(_Entry entry, int number) {
    final name = _stripAudioMarker(entry.name).trim();
    if (name.isEmpty) return 'Episode $number';
    final se = RegExp(r'^S\d+\s*E(\d+)\s*[-–—:·.]?\s*(.*)$',
            caseSensitive: false)
        .firstMatch(name);
    if (se != null) {
      final episode = int.tryParse(se.group(1) ?? '') ?? number;
      final rest = (se.group(2) ?? '').trim();
      return rest.isEmpty ? 'Episode $episode' : '$episode. $rest';
    }
    if (RegExp(r'^\d+\s*[\.\-–—:)]').hasMatch(name)) return name;
    if (RegExp(r'^(?:episode|ep\.?|e)\s*\d+\b', caseSensitive: false)
        .hasMatch(name)) {
      return name;
    }
    return '$number. $name';
  }

  Widget _episodeItem(_Entry e, int number) {
    final progress = _episodeProgressMap[e.data] ??
        _episodeProgressMap[e.name] ??
        _episodeProgressMap[e.url] ??
        0.0;
    final poster = _details?.posterUrl ?? '';
    return _EpisodeRow(
      name: _episodeLabel(e, number),
      subtitle: e.subtitle,
      watched: progress,
      thumbnail: poster.isNotEmpty ? poster : widget.title.posterUrl,
      onDownload: () => _download(e),
      onTap: () => _play(e),
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    required this.name,
    this.subtitle = '',
    this.watched = 0.0,
    this.thumbnail = '',
    this.onDownload,
    required this.onTap,
  });

  final String name;
  final String subtitle;

  /// Watched fraction (0-1), drawn as the bar at the bottom of the thumbnail.
  final double watched;
  final String thumbnail;
  final VoidCallback? onDownload;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fraction = watched.clamp(0.0, 1.0).toDouble();
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 92,
        margin: const EdgeInsets.only(bottom: 8),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF161616),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 148,
              height: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumbnail.isEmpty)
                    const ColoredBox(color: _iconGray)
                  else
                    _posterImage(thumbnail),
                  const ColoredBox(color: Color(0x33000000)),
                  Center(
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: const BoxDecoration(
                          color: Color(0x8C000000), shape: BoxShape.circle),
                      child: const Icon(Icons.play_arrow_rounded,
                          color: Colors.white, size: 30),
                    ),
                  ),
                  if (fraction > 0.01)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 4,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const ColoredBox(color: Color(0x66FFFFFF)),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: fraction,
                              heightFactor: 1,
                              child: const ColoredBox(color: _primary),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: _white,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          height: 1.25)),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            const TextStyle(color: _grayText, fontSize: 13)),
                  ],
                ],
              ),
            ),
            if (onDownload != null)
              SizedBox(
                width: 46,
                height: double.infinity,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  onPressed: onDownload,
                  icon: const Icon(Icons.download_outlined,
                      color: _white, size: 24),
                ),
              )
            else
              const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}

/// The Play / Resume and Download buttons under the metadata row.
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    this.icon,
    this.primary = false,
    this.onPressed,
  });

  final String label;
  final IconData? icon;
  final bool primary;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon ?? Icons.play_arrow,
            size: 22, color: primary ? _white : _text),
        label: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: primary ? _white : _text,
              fontSize: 15,
              fontWeight: FontWeight.w700),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: primary ? _primary : _iconGray,
          foregroundColor: primary ? _white : _text,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: primary
                ? BorderSide.none
                : const BorderSide(color: Color(0x33FFFFFF)),
          ),
        ),
      ),
    );
  }
}
