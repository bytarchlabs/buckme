// Native media center: the CloudStream phone screens built with Flutter, fed
// by a provider extension through its mediaOp JSON contract.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/runtime.dart';

// ---- CloudStream palette and measurements ----

const Color _primary = Color(0xFF3D50FA);
const Color _accent = Color(0xFF3B65F5);
const Color _grayBg = Color(0xFF2B2C30);
const Color _blackBg = Color(0xFF111111);
const Color _iconGray = Color(0xFF1C1C20);
const Color _boxItem = Color(0xFF161616);
const Color _text = Color(0xFFE9EAEE);
const Color _grayText = Color(0xFF9BA0A4);
const Color _white = Color(0xFFFFFFFF);
const Color _black = Color(0xFF000000);
const Color _shimmer = Color(0xFFDCDCDC); // used with low alpha
const Color _typeBg = Color(0xFF3700B3);
const Color _typeText = Color(0xFFBEC8FF);
const Color _subBg = Color(0xFFF53B66);
const Color _darkBar = Color(0xCC121212);

const double _radius = 10;
const double _posterW = 114;
const double _posterH = 180;

const TextStyle _headerStyle = TextStyle(
    color: _text, fontSize: 18, fontWeight: FontWeight.bold, height: 1.2);
const TextStyle _titleStyle = TextStyle(
    color: _text, fontSize: 20, fontWeight: FontWeight.bold, height: 1.2);
const TextStyle _bodyStyle = TextStyle(color: _text, fontSize: 15, height: 1.35);
const TextStyle _mutedStyle = TextStyle(color: _grayText, fontSize: 15, height: 1.35);
const TextStyle _smallStyle = TextStyle(color: _grayText, fontSize: 12.5, height: 1.4);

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
  });

  final String name;
  final String subtitle;
  final String data;
  final String url;

  factory _Entry.fromMap(Map<String, dynamic> m) => _Entry(
        name: (m['name'] ?? '').toString(),
        subtitle: (m['subtitle'] ?? '').toString(),
        data: (m['data'] ?? '').toString(),
        url: (m['url'] ?? '').toString(),
      );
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
    required this.siteUrl,
  });

  final String id;
  final String name;
  final String description;
  final String siteUrl;

  factory _ProviderInfo.fromMap(Map<String, dynamic> m) => _ProviderInfo(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        description: (m['description'] ?? '').toString(),
        siteUrl: (m['siteUrl'] ?? '').toString(),
      );
}

String _duration(double seconds) {
  final s = seconds.isFinite && seconds > 0 ? seconds.toInt() : 0;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  if (h > 0) return '${h}h ${m}m';
  return '${m}m';
}

String _clock(double seconds) {
  final s = seconds.isFinite && seconds > 0 ? seconds.toInt() : 0;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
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
  });

  final ExtensionManifest manifest;
  final Map<String, String> sources;
  final ExtensionGrants grants;
  final bool showBack;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? callOverride;

  @override
  State<NativeMediaCenterScreen> createState() => _NativeMediaCenterScreenState();
}

class _NativeMediaCenterScreenState extends State<NativeMediaCenterScreen> {
  final List<_ProviderInfo> _providers = [];
  int _provider = 0;
  int _tab = 0;
  bool _loadingProviders = true;
  String? _providerError;

  // Library, persisted under the extension's own key.
  final List<Map<String, dynamic>> _favorites = [];
  final Map<String, int> _resume = {};
  final Map<String, String> _status = {};

  Future<void> _saveLibrary() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          'native_media_library_${widget.manifest.id}',
          jsonEncode({
            'favorites': _favorites,
            'resume': _resume,
            'status': _status,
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
      final status = decoded['status'];
      if (!mounted) return;
      setState(() {
        _favorites
          ..clear()
          ..addAll(favorites);
        _resume.clear();
        if (resume is Map) {
          for (final e in resume.entries) {
            if (e.value is num) _resume[e.key.toString()] = (e.value as num).toInt();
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
    if (widget.callOverride != null) return widget.callOverride!(request);
    final raw = await ExtensionRuntime.instance.invokeMedia(
      manifest: widget.manifest,
      sources: widget.sources,
      grants: widget.grants,
      requestJson: jsonEncode(request),
    );
    if (raw.trim().isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(raw);
    return decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};
  }

  Future<void> _loadProviders() async {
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
        setState(() {
          _loadingProviders = false;
          _providerError = 'No providers available';
        });
        return;
      }
      if (!mounted) return;
      setState(() {
        _providers
          ..clear()
          ..addAll(list.map(_ProviderInfo.fromMap));
        _provider = 0;
        _loadingProviders = false;
      });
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
    _loadLibrary();
    _loadProviders();
  }

  void _openTitle(_MediaTitle title, {bool autoPlay = false}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _NativeTitleScreen(
        title: title,
        call: _call,
        initialSaved: _isFavorite(title.url),
        initialStatus: _status[title.url] ?? '',
        onToggleFavorite: (t) {
          final exists = _favorites.any((e) => e['url'] == t.url);
          setState(() {
            if (exists) {
              _favorites.removeWhere((e) => e['url'] == t.url);
              _status.remove(t.url);
              _resume.remove(t.url);
            } else {
              _favorites.insert(0, {
                'name': t.name,
                'url': t.url,
                'poster': t.posterUrl,
                'provider': t.providerName,
                'providerId': t.providerId,
              });
            }
          });
          _saveLibrary();
        },
        onStatusChanged: (url, status) {
          setState(() {
            if (status.isEmpty) {
              _status.remove(url);
            } else {
              _status[url] = status;
            }
          });
          _saveLibrary();
        },
        onResumeChanged: (url, seconds) {
          setState(() => _resume[url] = seconds);
          _saveLibrary();
        },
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

  bool _isFavorite(String url) => _favorites.any((e) => e['url'] == url);

  void _setStatusForTitle(_MediaTitle t, String status) {
    setState(() {
      if (!_favorites.any((e) => e['url'] == t.url)) {
        _favorites.insert(0, {
          'name': t.name,
          'url': t.url,
          'poster': t.posterUrl,
          'provider': t.providerName,
          'providerId': t.providerId,
        });
      }
      if (status.isEmpty) {
        _status.remove(t.url);
      } else {
        _status[t.url] = status;
      }
    });
    _saveLibrary();
  }

  Future<void> _pickProvider() async {
    if (_providers.isEmpty) return;
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: _boxItem,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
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
            for (var i = 0; i < _providers.length; i++)
              InkWell(
                onTap: () => Navigator.pop(ctx, i),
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
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
    if (picked != null && picked != _provider && mounted) {
      setState(() => _provider = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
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
            favorites: _favorites,
            resume: _resume,
            status: _status,
            onPickProvider: _pickProvider,
            onOpenTitle: (t) => _openTitle(t),
            onPlayTitle: (t) => _openTitle(t, autoPlay: true),
            onSetStatus: _setStatusForTitle,
            onSearchTab: () => setState(() => _tab = 1),
            onSettingsTab: () => setState(() => _tab = 4),
          ),
          _SearchView(
            key: ValueKey('search-$_searchSeed-${provider.id}'),
            providers: _providers,
            call: _call,
            initialQuery: _searchInitial,
            onOpenTitle: (t) => _openTitle(t),
          ),
          _LibraryView(
            favorites: _favorites,
            resume: _resume,
            status: _status,
            onOpenTitle: (t) => _openTitle(t),
            onRemove: (entry) {
              setState(() {
                _favorites.removeWhere((e) => e['url'] == entry['url']);
                _status.remove(entry['url']);
                _resume.remove(entry['url']);
              });
              _saveLibrary();
            },
          ),
          const _DownloadsView(),
          _SettingsView(
            provider: provider,
            manifest: widget.manifest,
            onPickProvider: _pickProvider,
          ),
        ],
      );
    }
    return Scaffold(
      backgroundColor: _grayBg,
      body: Stack(
        children: [
          SafeArea(
            top: true,
            bottom: false,
            child: body,
          ),
          if (widget.showBack)
            Positioned(
              top: 4,
              left: 4,
              child: SafeArea(
                child: Material(
                  color: Colors.black54,
                  shape: const CircleBorder(),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back, color: _white, size: 20),
                    onPressed: () => Navigator.maybePop(context),
                  ),
                ),
              ),
            ),
        ],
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
      color: _grayBg,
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
  });

  final String text;
  final Color color;
  final Color textColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 1, right: 1, bottom: 1),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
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
    this.onTap,
    this.onLongPress,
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
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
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
        if (quality.isNotEmpty)
          Positioned(
            top: 2,
            left: 2,
            child: _Badge(text: quality, color: _typeBg, textColor: _typeText),
          ),
        Positioned(
          top: 2,
          right: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (isDub) const _Badge(text: 'Dub', color: _text, textColor: _grayBg),
              if (isSub) const _Badge(text: 'Sub', color: _subBg, textColor: _white),
              if (rating.isNotEmpty)
                _Badge(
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
              child: _Badge(text: episode, color: _grayBg, textColor: _text),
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
                    _Badge(text: episode, color: _grayBg, textColor: _text),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: _text, fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ],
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
      onLongPress: onLongPress,
      child: Container(margin: const EdgeInsets.all(2), child: content),
    );
  }
}

class _RailHeader extends StatelessWidget {
  const _RailHeader({required this.title, this.onMore});

  final String title;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onMore,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _headerStyle),
            ),
            if (onMore != null)
              const Icon(Icons.arrow_forward, color: _white, size: 24),
          ],
        ),
      ),
    );
  }
}

class _SearchBox extends StatelessWidget {
  const _SearchBox({
    required this.controller,
    required this.onSubmit,
    required this.onFilter,
    this.busy = false,
    this.hint = 'Search.',
  });

  final TextEditingController controller;
  final void Function(String) onSubmit;
  final VoidCallback onFilter;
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
                      color: i < selected.length && selected[i]
                          ? _primary
                          : Colors.transparent,
                      width: 1),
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
    this.expand = true,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool expand;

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
    if (!expand) return button;
    return SizedBox(width: double.infinity, child: button);
  }
}

class _DarkButton extends StatelessWidget {
  const _DarkButton({
    required this.label,
    this.icon,
    this.onPressed,
    this.width,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final double? width;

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
    if (width == null) return button;
    return SizedBox(width: width, child: button);
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.message,
    this.onRetry,
    this.onOpenBrowser,
  });

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenBrowser;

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
            if (onOpenBrowser != null) ...[
              _DarkButton(
                label: 'Open In Browser',
                icon: Icons.public,
                onPressed: onOpenBrowser,
                width: 220,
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

void _showStatusSheet(
    BuildContext context, String current, void Function(String) onPick) {
  const options = ['None', ..._watchTypes];
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: _boxItem,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 24, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Set watch status', style: _titleStyle),
            ),
          ),
          for (final option in options)
            InkWell(
              onTap: () {
                Navigator.pop(ctx);
                onPick(option == 'None' ? '' : option);
              },
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Icon(
                      option == 'None'
                          ? Icons.bookmark_border
                          : (current == option
                              ? Icons.check_circle
                              : Icons.circle_outlined),
                      size: 18,
                      color: current == option && option != 'None'
                          ? _primary
                          : _text,
                    ),
                    const SizedBox(width: 16),
                    Text(option,
                        style: TextStyle(
                            color: _text,
                            fontSize: 16,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
        ],
      ),
    ),
  );
}

// ---- home ----

class _HomeView extends StatefulWidget {
  const _HomeView({
    super.key,
    required this.provider,
    required this.call,
    required this.favorites,
    required this.resume,
    required this.status,
    required this.onPickProvider,
    required this.onOpenTitle,
    required this.onPlayTitle,
    required this.onSetStatus,
    required this.onSearchTab,
    required this.onSettingsTab,
  });

  final _ProviderInfo provider;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) call;
  final List<Map<String, dynamic>> favorites;
  final Map<String, int> resume;
  final Map<String, String> status;
  final VoidCallback onPickProvider;
  final void Function(_MediaTitle) onOpenTitle;
  final void Function(_MediaTitle) onPlayTitle;
  final void Function(_MediaTitle, String) onSetStatus;
  final VoidCallback onSearchTab;
  final VoidCallback onSettingsTab;

  @override
  State<_HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<_HomeView> {
  final PageController _heroPages = PageController();
  List<_MediaTitle> _items = [];
  bool _busy = true;
  String? _error;
  int _heroIndex = 0;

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
      final items = _mapList(res['items']).map(_MediaTitle.fromMap).toList();
      if (!mounted) return;
      setState(() {
        _items = items;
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

  @override
  Widget build(BuildContext context) {
    if (_busy) {
      return const ColoredBox(color: _grayBg, child: _LoadingView());
    }
    if (_error != null) {
      return ColoredBox(
        color: _grayBg,
        child: _ErrorView(
          message: _error!,
          onRetry: _load,
          onOpenBrowser: widget.provider.siteUrl.isEmpty
              ? null
              : () => launchUrl(Uri.parse(widget.provider.siteUrl),
                  mode: LaunchMode.externalApplication),
        ),
      );
    }
    final heroItems = _items.take(5).toList();
    final hero = heroItems.isEmpty ? null : heroItems[_heroIndex];
    final continueWatching = [
      for (final e in widget.favorites)
        if ((widget.resume[e['url']] ?? 0) > 0) e,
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
              const _RailHeader(title: 'Continue Watching'),
              _posterRail([
                for (final e in continueWatching)
                  _libraryPoster(e, progress: true),
              ]),
            ],
            if (widget.favorites.isNotEmpty) ...[
              const _RailHeader(title: 'Bookmarks'),
              _posterRail([
                for (final e in widget.favorites.take(20))
                  _libraryPoster(e),
              ]),
            ],
            if (_items.isNotEmpty) ...[
              _RailHeader(title: widget.provider.name),
              _posterRail([
                for (final item in _items)
                  _PosterCard(
                    title: item.name,
                    posterUrl: item.posterUrl,
                    episode: item.episode,
                    rating: item.score,
                    quality: item.quality,
                    isDub: item.isDub,
                    isSub: item.isSub,
                    onTap: () => widget.onOpenTitle(item),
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
      ],
    );
  }

  Widget _libraryPoster(Map<String, dynamic> e, {bool progress = false}) {
    final url = (e['url'] ?? '').toString();
    final seconds = widget.resume[url] ?? 0;
    final title = _MediaTitle(
      name: (e['name'] ?? '').toString(),
      url: url,
      posterUrl: (e['poster'] ?? '').toString(),
      providerId: (e['providerId'] ?? '').toString(),
      providerName: (e['provider'] ?? '').toString(),
    );
    return _PosterCard(
      title: title.name,
      posterUrl: title.posterUrl,
      episode: progress && seconds > 0 ? _duration(seconds.toDouble()) : '',
      onTap: () => widget.onOpenTitle(title),
    );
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
    required this.initialQuery,
    required this.onOpenTitle,
  });

  final List<_ProviderInfo> providers;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) call;
  final String initialQuery;
  final void Function(_MediaTitle) onOpenTitle;

  @override
  State<_SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<_SearchView> {
  final TextEditingController _controller = TextEditingController();
  final List<String> _history = [];
  List<_MediaTitle> _results = [];
  bool _busy = false;
  bool _searched = false;
  String? _error;
  late List<bool> _providersOn;
  final List<bool> _typesOn = [true, true, true, true];
  static const List<String> _typeLabels = [
    'Movies',
    'TV Series',
    'Music',
    'Livestreams'
  ];
  static const List<String> _typeValues = ['Movie', 'TV', 'Music', 'Live'];

  @override
  void initState() {
    super.initState();
    _providersOn = List<bool>.filled(widget.providers.length, true);
    if (widget.initialQuery.isNotEmpty) {
      _controller.text = widget.initialQuery;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _search(widget.initialQuery);
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _rerun() {
    final q = _controller.text.trim();
    if (q.isNotEmpty) _search(q);
  }

  bool _typeAllowed(_MediaTitle t) {
    for (var i = 0; i < _typeValues.length; i++) {
      if (t.type == _typeValues[i]) return _typesOn[i];
    }
    return true;
  }

  Future<void> _search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    if (!_history.contains(q)) {
      _history.insert(0, q);
      if (_history.length > 10) _history.removeLast();
    }
    setState(() {
      _busy = true;
      _error = null;
      _results = [];
      _searched = true;
    });
    final out = <_MediaTitle>[];
    final errors = <String>[];
    for (var i = 0; i < widget.providers.length; i++) {
      if (i >= _providersOn.length || !_providersOn[i]) continue;
      final p = widget.providers[i];
      try {
        final res = await widget.call(
            {'op': 'search', 'provider': p.id, 'query': q});
        out.addAll(_mapList(res['items']).map(_MediaTitle.fromMap));
      } catch (e) {
        errors.add('${p.name}: ${e.toString().replaceFirst('Exception: ', '')}');
      }
    }
    if (!mounted) return;
    final filtered = out.where(_typeAllowed).toList();
    setState(() {
      _busy = false;
      _results = filtered;
      if (filtered.isEmpty && errors.isNotEmpty) _error = errors.join('\n');
    });
  }

  Future<void> _filterProviders() async {
    final draft = List<bool>.from(_providersOn);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _boxItem,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 24, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Providers', style: _titleStyle),
                ),
              ),
              for (var i = 0; i < widget.providers.length; i++)
                InkWell(
                  onTap: () => setSheetState(() => draft[i] = !draft[i]),
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        Icon(
                          draft[i]
                              ? Icons.check_circle
                              : Icons.circle_outlined,
                          color: draft[i] ? _primary : _text,
                          size: 18,
                        ),
                        const SizedBox(width: 16),
                        Text(widget.providers[i].name,
                            style: const TextStyle(
                                color: _text,
                                fontSize: 16,
                                fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _DarkButton(
                      label: 'Cancel',
                      onPressed: () => Navigator.pop(ctx),
                    ),
                    const SizedBox(width: 10),
                    _PrimaryButton(
                      label: 'Apply',
                      icon: Icons.check,
                      expand: false,
                      onPressed: () {
                        setState(() => _providersOn = draft);
                        Navigator.pop(ctx);
                        _rerun();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _grayBg,
      child: Column(
        children: [
          Row(
            children: [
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
            ],
          ),
          _MultiChipRow(
            labels: _typeLabels,
            selected: _typesOn,
            onToggle: (i) {
              setState(() => _typesOn[i] = !_typesOn[i]);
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
    if (_busy) {
      return const ColoredBox(color: _blackBg, child: Center(child: CircularProgressIndicator(color: _white)));
    }
    if (_error != null) {
      return ColoredBox(
        color: _blackBg,
        child: _ErrorView(message: _error!, onRetry: () => _search(_controller.text)),
      );
    }
    if (!_searched) {
      if (_history.isEmpty) {
        return const ColoredBox(color: _blackBg);
      }
      return ColoredBox(
        color: _blackBg,
        child: ListView(
          children: [
            for (final q in _history)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          _controller.text = q;
                          _search(q);
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Text(q,
                              style: const TextStyle(color: _text, fontSize: 18)),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: _white, size: 20),
                      onPressed: () => setState(() => _history.remove(q)),
                    ),
                  ],
                ),
              ),
            if (_history.isNotEmpty)
              InkWell(
                onTap: () => setState(() => _history.clear()),
                child: Container(
                  height: 50,
                  color: _iconGray,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.delete_sweep_outlined, color: _text, size: 20),
                      SizedBox(width: 8),
                      Text('Clear history',
                          style: TextStyle(color: _text, fontSize: 14, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    }
    if (_results.isEmpty) {
      return const ColoredBox(
        color: _blackBg,
        child: Center(child: Text('No results', style: _mutedStyle)),
      );
    }
    return ColoredBox(
      color: _blackBg,
      child: GridView.builder(
        padding: const EdgeInsets.fromLTRB(8, 5, 8, 8),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 4,
          mainAxisSpacing: 4,
          mainAxisExtent: 236,
        ),
        itemCount: _results.length,
        itemBuilder: (context, i) {
          final t = _results[i];
          return _PosterCard(
            title: t.name,
            posterUrl: t.posterUrl,
            episode: t.episode,
            rating: t.score,
            quality: t.quality,
            isDub: t.isDub,
            isSub: t.isSub,
            titleBelow: true,
            width: _posterW,
            height: _posterH,
            onTap: () => widget.onOpenTitle(t),
          );
        },
      ),
    );
  }
}

// ---- library ----

class _LibraryView extends StatefulWidget {
  const _LibraryView({
    required this.favorites,
    required this.resume,
    required this.status,
    required this.onOpenTitle,
    required this.onRemove,
  });

  final List<Map<String, dynamic>> favorites;
  final Map<String, int> resume;
  final Map<String, String> status;
  final void Function(_MediaTitle) onOpenTitle;
  final void Function(Map<String, dynamic>) onRemove;

  @override
  State<_LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<_LibraryView>
    with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  late TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: _watchTypes.length + 1, vsync: this);
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _grayBg,
      child: Column(
        children: [
          Row(
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 10),
                child: Icon(Icons.extension_outlined, color: _text, size: 25),
              ),
              Expanded(
                child: _SearchBox(
                  controller: _controller,
                  onSubmit: (_) => setState(() {}),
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
                  for (final status in _watchTypes) _page(status),
                  _page(''),
                ],
              ),
            ),
          ),
          Container(
            height: 40,
            color: _grayBg,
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
                for (final label in [..._watchTypes, 'Favorites'])
                  Tab(text: label),
              ],
            ),
          ),
        ],
      ),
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
    if (entries.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(30),
          child: Text('Nothing here yet', style: _mutedStyle),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(6),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
        mainAxisExtent: 236,
      ),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        final url = (e['url'] ?? '').toString();
        final seconds = widget.resume[url] ?? 0;
        final title = _MediaTitle(
          name: (e['name'] ?? '').toString(),
          url: url,
          posterUrl: (e['poster'] ?? '').toString(),
          providerId: (e['providerId'] ?? '').toString(),
          providerName: (e['provider'] ?? '').toString(),
        );
        return _PosterCard(
          title: title.name,
          posterUrl: title.posterUrl,
          episode: seconds > 0 ? _duration(seconds.toDouble()) : '',
          titleBelow: true,
          onTap: () => widget.onOpenTitle(title),
          onLongPress: () => widget.onRemove(e),
        );
      },
    );
  }
}

// ---- downloads / settings ----

class _DownloadsView extends StatelessWidget {
  const _DownloadsView();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _grayBg,
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Internal Storage',
                    style: TextStyle(color: _text, fontSize: 14)),
                SizedBox(height: 5),
                _ShimmerBlock(height: 12, width: 180),
              ],
            ),
          ),
          const Expanded(
            child: ColoredBox(
              color: _blackBg,
              child: Center(
                child: Text('There are currently no downloads.',
                    style: TextStyle(color: _text, fontSize: 15)),
              ),
            ),
          ),
          Container(
            height: 50,
            color: _grayBg,
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.keyboard_arrow_up, color: _text, size: 22),
                Text('Download queue', style: TextStyle(color: _text, fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsView extends StatelessWidget {
  const _SettingsView({
    required this.provider,
    required this.manifest,
    required this.onPickProvider,
  });

  final _ProviderInfo provider;
  final ExtensionManifest manifest;
  final VoidCallback onPickProvider;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _grayBg,
      child: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 10),
            child: Text('Settings', style: _titleStyle),
          ),
          _SettingsRow(
            title: 'Provider',
            value: provider.name,
            onTap: onPickProvider,
          ),
          const _SettingsRow(title: 'Player', value: 'Default'),
          const _SettingsRow(title: 'Subtitles', value: 'Automatic'),
          _SettingsRow(
            title: 'About',
            value: '${manifest.name} ${manifest.version}',
            onTap: () {
              showDialog<void>(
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
            },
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
    required this.call,
    required this.initialSaved,
    required this.initialStatus,
    required this.onToggleFavorite,
    required this.onStatusChanged,
    required this.onResumeChanged,
    required this.onSearch,
    this.autoPlay = false,
  });

  final _MediaTitle title;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) call;
  final bool initialSaved;
  final String initialStatus;
  final void Function(_MediaTitle) onToggleFavorite;
  final void Function(String url, String status) onStatusChanged;
  final void Function(String url, int seconds) onResumeChanged;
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

  @override
  void initState() {
    super.initState();
    _saved = widget.initialSaved;
    _status = widget.initialStatus;
    _load();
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
      if (!mounted) return;
      final details = _TitleDetails.fromMap(res);
      setState(() {
        _details = details;
        _busy = false;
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

  Future<void> _play(_Entry entry) async {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        backgroundColor: _boxItem,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: const Padding(
          padding: EdgeInsets.all(24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: _primary),
              ),
              SizedBox(width: 14),
              Text('Loading…', style: _bodyStyle),
            ],
          ),
        ),
      ),
    );
    Map<String, dynamic> result = {};
    String? error;
    try {
      result = await widget.call({
        'op': 'links',
        'provider': widget.title.providerId,
        'titleUrl': widget.title.url,
        'titleName': widget.title.name,
        'poster': widget.title.posterUrl,
        'entryName': entry.name,
        'entryData': entry.data,
        'entryUrl': entry.url,
      });
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    final videoUrl = (result['videoUrl'] ?? '').toString();
    if (videoUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error ?? (result['error'] ?? 'No playable stream found').toString())),
      );
      return;
    }
    final subtitleUrl = (result['subtitleUrl'] ?? '').toString();
    final rawHeaders = result['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final e in rawHeaders.entries) {
        headers[e.key.toString()] = e.value.toString();
      }
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _NativePlayerScreen(
        title: widget.title.name,
        videoUrl: videoUrl,
        subtitleUrl: subtitleUrl,
        headers: headers,
        startAt: 0,
        onProgress: (s) => widget.onResumeChanged(videoUrl, s),
      ),
    ));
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
      body: Column(
        children: [
          Container(
            color: _grayBg,
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 50,
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back, color: _white, size: 24),
                      onPressed: () => Navigator.maybePop(context),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: Icon(
                        _saved ? Icons.favorite : Icons.favorite_border,
                        color: _text,
                        size: 23,
                      ),
                      onPressed: _toggleFavorite,
                    ),
                    IconButton(
                      icon: const Icon(Icons.share_outlined, color: _text, size: 22),
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(t.url)),
                        );
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.public, color: _text, size: 23),
                      onPressed: t.url.isEmpty
                          ? null
                          : () => launchUrl(Uri.parse(t.url),
                              mode: LaunchMode.externalApplication),
                    ),
                    IconButton(
                      icon: const Icon(Icons.search, color: _text, size: 23),
                      onPressed: () => widget.onSearch(t.name),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: _body(t)),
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
                    color: _status.isEmpty ? _text : _primary, size: 20),
                label: Text(_status.isEmpty ? 'Set watch status' : _status,
                    style: TextStyle(
                        color: _status.isEmpty ? _text : _primary,
                        fontWeight: FontWeight.bold)),
              ),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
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
          onOpenBrowser: t.url.isEmpty
              ? null
              : () => launchUrl(Uri.parse(t.url),
                  mode: LaunchMode.externalApplication),
        ),
      );
    }
    final details = _details;
    if (details == null) return const SizedBox.shrink();
    final meta = <String>[
      if (details.type.isNotEmpty) details.type,
      if (details.year.isNotEmpty) details.year,
      if (details.score.isNotEmpty) 'Rating: ${details.score}',
      if (details.status.isNotEmpty) details.status,
    ];
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        SizedBox(
          height: 200,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _posterImage(details.posterUrl.isNotEmpty ? details.posterUrl : t.posterUrl),
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 60,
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
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 10),
              Text(t.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _titleStyle),
              const SizedBox(height: 5),
              Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (t.providerName.isNotEmpty)
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: _iconGray,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: _grayText, width: 0.5),
                      ),
                      child: Text(t.providerName,
                          style: const TextStyle(
                              color: _text,
                              fontSize: 12,
                              fontWeight: FontWeight.bold)),
                    ),
                  for (final item in meta)
                    Text(item,
                        style: const TextStyle(color: _white, fontSize: 14.5)),
                ],
              ),
              if (details.description.isNotEmpty) ...[
                const SizedBox(height: 4),
                GestureDetector(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Text(details.description,
                      maxLines: _expanded ? null : 10,
                      overflow: _expanded ? null : TextOverflow.ellipsis,
                      style: _bodyStyle),
                ),
              ],
              if (details.cast.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('Cast: ${details.cast.join(', ')}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _mutedStyle),
              ],
              if (details.tags.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text('Genres',
                    style: TextStyle(color: _text, fontSize: 17)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    for (final tag in details.tags)
                      Container(
                        height: 37,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(100),
                          border: Border.all(
                              color: _primary.withValues(alpha: 0.25), width: 1),
                        ),
                        child: Text(tag,
                            style: const TextStyle(color: _text, fontSize: 12)),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              if (details.entries.isNotEmpty) ...[
                _PrimaryButton(
                  label: details.entries.length == 1
                      ? 'Play Movie'
                      : 'Play First Episode',
                  icon: Icons.play_arrow,
                  onPressed: () => _play(details.entries.first),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                details.entries.length == 1
                    ? '1 Episode'
                    : '${details.entries.length} Episodes',
                style: const TextStyle(color: _text, fontSize: 17),
              ),
              const SizedBox(height: 4),
              for (final e in details.entries)
                _EpisodeRow(
                  name: e.name,
                  subtitle: e.subtitle,
                  onTap: () => _play(e),
                ),
              const SizedBox(height: 90),
            ],
          ),
        ),
      ],
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    required this.name,
    this.subtitle = '',
    required this.onTap,
  });

  final String name;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 50,
        margin: const EdgeInsets.only(bottom: 5),
        child: Row(
          children: [
            Container(
              width: 25,
              height: 25,
              margin: const EdgeInsets.only(left: 5),
              decoration: const BoxDecoration(
                color: Color(0xB3000000),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.play_arrow, color: _white, size: 16),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _text, fontSize: 16)),
            ),
            if (subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 8, right: 8),
                child: Text(subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _grayText, fontSize: 12)),
              ),
          ],
        ),
      ),
    );
  }
}

// ---- player ----

class _NativePlayerScreen extends StatefulWidget {
  const _NativePlayerScreen({
    required this.title,
    required this.videoUrl,
    required this.subtitleUrl,
    required this.headers,
    required this.startAt,
    required this.onProgress,
  });

  final String title;
  final String videoUrl;
  final String subtitleUrl;
  final Map<String, String> headers;
  final int startAt;
  final void Function(int seconds) onProgress;

  @override
  State<_NativePlayerScreen> createState() => _NativePlayerScreenState();
}

class _NativePlayerScreenState extends State<_NativePlayerScreen> {
  VideoPlayerController? _controller;
  String? _error;
  bool _controls = true;
  bool _locked = false;
  bool _subsOn = false;
  double? _seeking;
  ClosedCaptionFile? _captionFile;
  double _speed = 1.0;
  Timer? _hideTimer;
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(widget.videoUrl),
        httpHeaders: widget.headers,
      );
      _controller = controller;
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      if (widget.startAt > 0) {
        await controller.seekTo(Duration(seconds: widget.startAt));
      }
      controller.addListener(_changed);
      await controller.play();
      _scheduleHide();
      _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (!mounted) return;
        final pos = controller.value.position.inSeconds;
        if (pos > 0) widget.onProgress(pos);
      });
      if (widget.subtitleUrl.isNotEmpty) unawaited(_loadSubtitle());
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _loadSubtitle() async {
    try {
      final res = await http.get(Uri.parse(widget.subtitleUrl));
      if (res.statusCode != 200 || res.bodyBytes.length > 2 * 1024 * 1024) return;
      final text = utf8.decode(res.bodyBytes, allowMalformed: true);
      final isVtt = widget.subtitleUrl.toLowerCase().contains('.vtt') ||
          text.trimLeft().startsWith('WEBVTT');
      _captionFile = isVtt
          ? WebVTTCaptionFile(text)
          : SubRipCaptionFile(text);
      final c = _controller;
      if (c != null && mounted) {
        await c.setClosedCaptionFile(_captionFile!);
        setState(() => _subsOn = true);
      }
    } catch (_) {}
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      final c = _controller;
      if (c != null && c.value.isPlaying && !_locked && _seeking == null) {
        setState(() => _controls = false);
      }
    });
  }

  void _poke() {
    if (!_controls) {
      setState(() => _controls = true);
    }
    _scheduleHide();
  }

  Future<void> _togglePlay() async {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      await c.play();
    }
    _poke();
  }

  Future<void> _seekRelative(int seconds) async {
    final c = _controller;
    if (c == null) return;
    final total = c.value.duration.inMilliseconds;
    if (total <= 0) return;
    final target = (c.value.position + Duration(seconds: seconds))
        .clamp(Duration.zero, c.value.duration);
    await c.seekTo(target);
    _poke();
  }

  Future<void> _toggleSubs() async {
    final c = _controller;
    if (c == null || _captionFile == null) return;
    final on = !_subsOn;
    if (on) {
      await c.setClosedCaptionFile(_captionFile!);
    } else {
      await c.setClosedCaptionFile(WebVTTCaptionFile(''));
    }
    setState(() => _subsOn = on);
    _poke();
  }

  void _showSpeedSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _boxItem,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Speed', style: _headerStyle),
            ),
            for (final s in const [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
              ListTile(
                title: Text('${s}x', style: _bodyStyle),
                trailing: _speed == s
                    ? const Icon(Icons.check, color: _primary)
                    : null,
                onTap: () async {
                  Navigator.pop(ctx);
                  await _controller?.setPlaybackSpeed(s);
                  if (mounted) setState(() => _speed = s);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    final c = _controller;
    if (c != null) {
      final pos = c.value.position.inSeconds;
      if (pos > 0) widget.onProgress(pos);
      c.removeListener(_changed);
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final value = c?.value;
    final duration = value?.duration ?? Duration.zero;
    final position = value?.position ?? Duration.zero;
    final sliderMax = duration.inMilliseconds > 0
        ? duration.inMilliseconds.toDouble()
        : 1.0;
    final sliderValue = _seeking ??
        position.inMilliseconds.toDouble().clamp(0.0, sliderMax).toDouble();
    return Scaffold(
      backgroundColor: _black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: _error != null
                ? _ErrorView(message: _error!)
                : c == null || !value!.isInitialized
                    ? const SizedBox(
                        width: 50,
                        height: 50,
                        child: CircularProgressIndicator(color: _white),
                      )
                    : GestureDetector(
                        onTap: () {
                          if (_locked) return;
                          if (_controls) {
                            setState(() => _controls = false);
                          } else {
                            _poke();
                          }
                        },
                        onDoubleTap: () => _seekRelative(10),
                        child: AspectRatio(
                          aspectRatio:
                              value.aspectRatio > 0 ? value.aspectRatio : 16 / 9,
                          child: VideoPlayer(c),
                        ),
                      ),
          ),
          if (_controls && !_locked) _controlsOverlay(value, sliderValue, sliderMax),
          if (_locked)
            Positioned(
              top: 0,
              left: 0,
              child: SafeArea(
                child: IconButton(
                  icon: const Icon(Icons.lock, color: _white, size: 26),
                  onPressed: () => setState(() {
                    _locked = false;
                    _controls = true;
                    _scheduleHide();
                  }),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _controlsOverlay(VideoPlayerValue? value, double sliderValue, double sliderMax) {
    final c = _controller;
    final position = Duration(milliseconds: (_seeking ?? sliderValue).round());
    final duration = value?.duration ?? Duration.zero;
    return Stack(
      fit: StackFit.expand,
      children: [
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 130,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [_darkBar, Color(0x00121212)],
              ),
            ),
          ),
        ),
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 190,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x00121212), _darkBar],
              ),
            ),
          ),
        ),
        SafeArea(
          child: Column(
            children: [
              SizedBox(
                height: 56,
                child: Stack(
                  children: [
                    Positioned(
                      left: 4,
                      top: 0,
                      child: IconButton(
                        icon: const Icon(Icons.arrow_back, color: _white, size: 28),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                    ),
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 60, vertical: 8),
                        child: Center(
                          child: Text(widget.title,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: _white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    iconSize: 52,
                    onPressed: () => _seekRelative(-10),
                    icon: const Icon(Icons.replay_10, color: _white),
                  ),
                  const SizedBox(width: 28),
                  IconButton(
                    iconSize: 72,
                    onPressed: _togglePlay,
                    icon: Icon(
                      value?.isPlaying == true
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_filled,
                      color: _white,
                    ),
                  ),
                  const SizedBox(width: 28),
                  IconButton(
                    iconSize: 52,
                    onPressed: () => _seekRelative(10),
                    icon: const Icon(Icons.forward_10, color: _white),
                  ),
                ],
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 56,
                      child: Text(_clock(position.inSeconds.toDouble()),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _white, fontSize: 14)),
                    ),
                    Expanded(
                      child: Slider(
                        value: sliderValue.clamp(0.0, sliderMax).toDouble(),
                        max: sliderMax,
                        activeColor: _primary,
                        inactiveColor: const Color(0x66B5B5B5),
                        onChanged: (v) => setState(() => _seeking = v),
                        onChangeEnd: (v) async {
                          final target = Duration(milliseconds: v.round());
                          setState(() => _seeking = null);
                          await c?.seekTo(target);
                          _poke();
                        },
                      ),
                    ),
                    SizedBox(
                      width: 56,
                      child: Text(_clock(duration.inSeconds.toDouble()),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _white, fontSize: 14)),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 60,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    _PlayerButton(
                      icon: Icons.lock_outline,
                      label: 'Lock',
                      onTap: () => setState(() {
                        _locked = true;
                        _controls = false;
                      }),
                    ),
                    _PlayerButton(
                      icon: Icons.speed,
                      label: '${_speed}x',
                      onTap: _showSpeedSheet,
                    ),
                    if (widget.subtitleUrl.isNotEmpty)
                      _PlayerButton(
                        icon: Icons.subtitles_outlined,
                        label: 'Subtitles',
                        active: _subsOn,
                        onTap: _toggleSubs,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlayerButton extends StatelessWidget {
  const _PlayerButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        width: 72,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: active ? _primary : _white, size: 30),
            const SizedBox(height: 2),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: _white, fontSize: 10, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }
}
