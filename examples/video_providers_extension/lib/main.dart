// Video Providers, a media center extension for several public video
// providers, laid out as a modern media center.
//
// The provider lifecycle:
//   search(query)    -> a list of titles
//   load(title)      -> the title's playable entries (episodes/movies)
//   loadLinks(entry) -> stream links (+ optional subtitle files)
// Each provider is a small Dart class in this bundle using hostFetch.
//
// The UI has a Home with a hero preview and poster rails, a
// Search screen with filters, a Library with the watch-status tabs, the
// title page (result) and the full-screen player with its gesture overlay.
// The colors and pieces are in ui.dart.
//
// Playback is the host's media bridge: the video is native, so the host
// owns the player and this UI draws its own overlay and polls
// hostVideoState. The library (watchlist, watch status, resume position)
// lives in this extension's private folder through the host's file bridge.

import 'dart:async';

import 'package:flutter/material.dart';

import 'ext_api.dart';
import 'providers.dart';
import 'media_models.dart';
import 'ui.dart';

void main() {}

Widget build(BuildContext context) => const ProvidersApp();

const String kLibraryFile = 'library.json';
const String kHistoryFile = 'history.json';

/// Watch statuses, by name.
const List<String> kWatchTypes = [
  'Watching',
  'Completed',
  'On-Hold',
  'Dropped',
  'Plan to Watch',
];

// ---- library (private files) ----

class Library {
  final List<Map<String, dynamic>> favorites;
  final Map<String, int> resumeSeconds;
  // Watch status per title url ("Watching", "Completed", ...).
  final Map<String, String> watchStatus;

  Library({
    required this.favorites,
    required this.resumeSeconds,
    required this.watchStatus,
  });

  factory Library.empty() =>
      Library(favorites: [], resumeSeconds: {}, watchStatus: {});

  factory Library.fromJson(Map<String, dynamic> j) => Library(
        favorites: [
          for (final e in (j['favorites'] as List? ?? const []))
            if (e is Map) Map<String, dynamic>.from(e)
        ],
        resumeSeconds: {
          for (final e in (j['resume'] as Map? ?? const {}).entries)
            e.key.toString(): (e.value as num?)?.toInt() ?? 0
        },
        watchStatus: {
          for (final e in (j['status'] as Map? ?? const {}).entries)
            e.key.toString(): e.value.toString()
        },
      );

  Map<String, dynamic> toJson() => {
        'favorites': favorites,
        'resume': resumeSeconds,
        'status': watchStatus,
      };

  bool has(String url) => favorites.any((e) => e['url'] == url);

  String statusOf(String url) => watchStatus[url] ?? '';

  Library toggleFavorite(Map<String, dynamic> entry) {
    final next = [
      for (final e in favorites)
        if (e['url'] != entry['url']) e
    ];
    if (next.length == favorites.length) next.insert(0, entry);
    return Library(
        favorites: next,
        resumeSeconds: resumeSeconds,
        watchStatus: watchStatus);
  }

  Library withStatus(String url, String status) => Library(
        favorites: favorites,
        resumeSeconds: resumeSeconds,
        watchStatus: Map.of(watchStatus)..[url] = status,
      );

  /// Removes [entry] from the library, with its watch status and resume
  /// position: nothing is left behind for a title the user removed.
  Library without(Map<String, dynamic> entry) {
    final url = entry['url'] as String? ?? '';
    return Library(
      favorites: [
        for (final e in favorites)
          if (e['url'] != url) e
      ],
      resumeSeconds: Map.of(resumeSeconds)..remove(url),
      watchStatus: Map.of(watchStatus)..remove(url),
    );
  }

  Library withResume(String url, int seconds) => Library(
        favorites: favorites,
        resumeSeconds: Map.of(resumeSeconds)..[url] = seconds,
        watchStatus: watchStatus,
      );
}

// ---- app ----

class ProvidersApp extends StatefulWidget {
  const ProvidersApp({super.key});

  @override
  State<ProvidersApp> createState() => _ProvidersAppState();
}

class _ProvidersAppState extends State<ProvidersApp> {
  Library _library = Library.empty();
  final List<MediaTitle> _history = [];
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await hostReadFile(kLibraryFile);
      if (raw != null) {
        final decoded = hostJsonDecode(raw);
        if (decoded is Map<String, dynamic> && mounted) {
          setState(() => _library = Library.fromJson(decoded));
        }
      }
      final histRaw = await hostReadFile(kHistoryFile);
      if (histRaw != null) {
        final decoded = hostJsonDecode(histRaw);
        if (decoded is List && mounted) {
          setState(() {
            _history
              ..clear()
              ..addAll([
                for (final e in decoded)
                  if (e is Map)
                    MediaTitle(
                      name: (e['name'] ?? '').toString(),
                      url: (e['url'] ?? '').toString(),
                      providerId: (e['providerId'] ?? '').toString(),
                      providerName: (e['provider'] ?? '').toString(),
                    )
              ]);
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _saveLibrary(Library next) async {
    setState(() => _library = next);
    try {
      await hostWriteFile(kLibraryFile, hostJsonEncode(next.toJson()));
    } catch (_) {}
  }

  Future<void> _remember(MediaTitle title) async {
    setState(() {
      _history.removeWhere((e) => e.url == title.url);
      _history.insert(0, title);
      if (_history.length > 30) _history.removeLast();
    });
    try {
      await hostWriteFile(
          kHistoryFile,
          hostJsonEncode([
            for (final e in _history)
              {
                'name': e.name,
                'url': e.url,
                'providerId': e.providerId,
                'provider': e.providerName,
              }
          ]));
    } catch (_) {}
  }

  Future<void> _open(MediaTitle title) async {
    await _remember(title);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TitleScreen(
        title: title,
        library: _library,
        onToggleFavorite: (entry) => _saveLibrary(_library.toggleFavorite(entry)),
        onStatusChanged: (url, status) =>
            _saveLibrary(_library.withStatus(url, status)),
        onResumeChanged: (url, seconds) =>
            _saveLibrary(_library.withResume(url, seconds)),
      ),
    ));
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // All three pages stay alive, so
    // switching tabs only changes which one is shown, so a page is
    // never disposed and rebuilt mid-way, and search text survives.
    return Scaffold(
      backgroundColor: csGrayBackground,
      body: IndexedStack(
        index: _page,
        children: [
          HomeScreen(
            library: _library,
            history: _history,
            onOpen: _open,
          ),
          SearchScreen(onOpen: _open),
          LibraryScreen(
            library: _library,
            onOpen: _open,
            onRemove: (entry) => _saveLibrary(_library.without(entry)),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: csGrayBackground,
        indicatorColor: csPrimary,
        selectedIndex: _page,
        onDestinationSelected: (i) => setState(() => _page = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined, color: csGrayText),
              selectedIcon: Icon(Icons.home, color: csText),
              label: 'Home'),
          NavigationDestination(
              icon: Icon(Icons.search, color: csGrayText),
              selectedIcon: Icon(Icons.search, color: csText),
              label: 'Search'),
          NavigationDestination(
              icon: Icon(Icons.video_library_outlined, color: csGrayText),
              selectedIcon: Icon(Icons.video_library, color: csText),
              label: 'Library'),
        ],
      ),
    );
  }
}

// ---- home ----

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.library,
    required this.history,
    required this.onOpen,
  });

  final Library library;
  final List<MediaTitle> history;
  final void Function(MediaTitle) onOpen;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<MediaTitle> _trending = [];
  bool _busy = true;
  final int _hero = 0;
  int _provider = 0;

  @override
  void initState() {
    super.initState();
    _loadHome();
  }

  Future<void> _loadHome() async {
    final wanted = _provider;
    final out = <MediaTitle>[];
    if (wanted >= 0 && wanted < kProviders.length) {
      final p = kProviders[wanted];
      try {
        out.addAll(await p.homeItems());
      } catch (_) {}
    }
    if (!mounted || wanted != _provider) return;
    setState(() {
      _trending = out;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) return const CsPage(child: CsLoading());
    final heroItems = _trending.isEmpty ? widget.history : _trending;
    final hero = heroItems.isEmpty ? null : heroItems[_hero % heroItems.length];
    final continueWatching = [
      for (final e in widget.library.favorites)
        if ((widget.library.resumeSeconds[e['url']] ?? 0) > 0) e
    ];
    return CsPage(
      child: RefreshIndicator(
        color: csPrimary,
        onRefresh: _loadHome,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            SafeArea(
              bottom: false,
              child: CsChipRow(
                labels: kProviderNames,
                selected: _provider,
                onSelect: (i) {
                  if (i == _provider) return;
                  setState(() {
                    _provider = i;
                    _busy = true;
                    _trending = [];
                  });
                  _loadHome();
                },
              ),
            ),
            if (hero != null)
              CsHero(
                image: hostPoster(hero.posterUrl,
                    width: 480,
                    height: 480,
                    radius: 0),
                title: hero.name,
                tags: hero.providerName,
                height: 480,
                onTap: () => widget.onOpen(hero),
              ),
            if (continueWatching.isNotEmpty) ...[
              const CsRailHeader(title: 'Continue Watching'),
              _posterRail([
                for (final e in continueWatching)
                  _libraryPoster(e, progress: true),
              ]),
            ],
            if (widget.history.isNotEmpty) ...[
              const CsRailHeader(title: 'Recent'),
              _posterRail([
                for (final e in widget.history.take(12))
                  CsPoster(
                    image: hostPoster(e.posterUrl,
                        width: csPosterWidth, height: csPosterHeight),
                    title: e.name,
                    onTap: () => widget.onOpen(e),
                  ),
              ]),
            ],
            const CsRailHeader(title: 'Trending'),
            if (_trending.isEmpty)
              const Padding(
                padding: EdgeInsets.all(csPadding),
                child: Text('Nothing from the providers right now.',
                    style: csMuted),
              )
            else
              _posterRail([
                for (final e in _trending)
                  CsPoster(
                    image: hostPoster(e.posterUrl,
                        width: csPosterWidth, height: csPosterHeight),
                    title: e.name,
                    rating: e.score,
                    onTap: () => widget.onOpen(e),
                  ),
              ]),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _libraryPoster(Map<String, dynamic> e, {bool progress = false}) {
    final url = e['url'] as String? ?? '';
    final seconds = widget.library.resumeSeconds[url] ?? 0;
    return CsPoster(
      image: hostPoster((e['poster'] as String? ?? ''),
          width: csPosterWidth, height: csPosterHeight),
      title: e['name'] as String? ?? '',
      episode: progress && seconds > 0 ? csDuration(seconds.toDouble()) : null,
      onTap: () => widget.onOpen(MediaTitle(
        name: e['name'] as String? ?? '',
        url: url,
        posterUrl: e['poster'] as String? ?? '',
        providerId: e['providerId'] as String? ?? '',
        providerName: e['provider'] as String? ?? '',
      )),
    );
  }

  Widget _posterRail(List<Widget> cards) {
    return SizedBox(
      height: csPosterHeight + 6,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        children: cards,
      ),
    );
  }
}

// ---- search ----

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, required this.onOpen});

  final void Function(MediaTitle) onOpen;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _query = TextEditingController();
  final List<String> _history = [];
  List<MediaTitle> _results = [];
  bool _busy = false;
  bool _searched = false;
  String? _error;
  int _type = 0;
  int _provider = 0;
  static const List<String> _types = ['All', 'Movies', 'TV'];

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  /// Runs the search again with the current type filter, keeping the chips
  /// working after results have already arrived.
  void _rerun() {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    _search(q);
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
    final out = <MediaTitle>[];
    final errors = <String>[];
    if (_provider >= 0 && _provider < kProviders.length) {
      final p = kProviders[_provider];
      try {
        out.addAll(await p.search(q));
      } catch (e) {
        errors.add('${p.name}: ${shortError(e)}');
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _results = _filterType(out);
      if (out.isEmpty && errors.isNotEmpty) _error = errors.join('\n');
    });
  }

  /// The type filter (All / Movies / TV): a title with no type is kept.
  List<MediaTitle> _filterType(List<MediaTitle> all) {
    if (_type == 0) return all;
    final wantTv = _type == 2;
    return [
      for (final e in all)
        if (e.type.isEmpty || (e.type == 'TV') == wantTv) e
    ];
  }

  @override
  Widget build(BuildContext context) {
    return CsPage(
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            CsSearchBar(
              controller: _query,
              onSubmit: _search,
              onFilter: () {
                setState(() => _type = (_type + 1) % _types.length);
                _rerun();
              },
              hint: 'Search movies, shows, channels…',
            ),

            CsChipRow(
              labels: kProviderNames,
              selected: _provider,
              onSelect: (i) {
                if (i == _provider) return;
                setState(() => _provider = i);
                _rerun();
              },
            ),
            CsChipRow(
              labels: _types,
              selected: _type,
              onSelect: (i) {
                setState(() => _type = i);
                _rerun();
              },
            ),
            const SizedBox(height: 5),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_busy) return const CsLoading();
    if (_error != null) {
      return CsError(
        message: _error!,
        onReload: () => _search(_query.text),
        onOpenInBrowser: () {
          if (kProviders.isEmpty) return;
          final p = kProviders[_provider < kProviders.length ? _provider : 0];
          hostOpenUrl(p.siteUrl);
        },
      );
    }
    if (!_searched) {
      return ListView(
        children: [
          if (_history.isNotEmpty)
            const CsRailHeader(title: 'Search history'),
          for (final q in _history)
            ListTile(
              leading: const Icon(Icons.history, color: csGrayText),
              title: Text(q, style: csBody),
              trailing: const Icon(Icons.north_west, color: csGrayText, size: 18),
              onTap: () {
                _query.text = q;
                _search(q);
              },
            ),
        ],
      );
    }
    if (_results.isEmpty) {
      return const Center(child: Text('No results', style: csMuted));
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(8, 5, 8, 8),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: csPosterWidth + 8,
        mainAxisExtent: csPosterHeight,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
      ),
      itemCount: _results.length,
      itemBuilder: (context, i) {
        final t = _results[i];
        return CsPoster(
          image: hostPoster(t.posterUrl,
              width: csPosterWidth, height: csPosterHeight),
          title: t.name,
          episode: t.episode,
          rating: t.score,
          isDub: t.isDub,
          isSub: t.isSub,
          quality: t.quality,
          onTap: () => widget.onOpen(t),
        );
      },
    );
  }
}

// ---- library ----

/// The Library: a tab per watch status (plus Favorites), each a
/// poster grid. The first tab with something in it is selected on open, every
/// tab shows its count, and a long press removes a title.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.library,
    required this.onOpen,
    required this.onRemove,
  });

  final Library library;
  final void Function(MediaTitle) onOpen;
  final void Function(Map<String, dynamic> entry) onRemove;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with SingleTickerProviderStateMixin {
  TabController? _tabs;
  int _tabCount = 0;

  @override
  void dispose() {
    _tabs?.dispose();
    super.dispose();
  }

  /// One page per watch status, then Favorites: (label, entries).
  List<(String, List<Map<String, dynamic>>)> _pages() {
    final library = widget.library;
    return [
      for (final status in kWatchTypes)
        (
          status,
          [
            for (final e in library.favorites)
              if (library.statusOf(e['url'] as String? ?? '') == status) e
          ]
        ),
      (
        'Favorites',
        [
          for (final e in library.favorites)
            if (library.statusOf(e['url'] as String? ?? '') == '') e
        ]
      ),
    ];
  }

  /// Rebuilds the controller when the tab set changes, selecting the first
  /// non-empty tab so an empty tab is not what
  /// greets the user.
  void _syncTabs(List<(String, List<Map<String, dynamic>>)> pages) {
    if (_tabs != null && _tabCount == pages.length) return;
    _tabs?.dispose();
    _tabCount = pages.length;
    var initial = pages.indexWhere((p) => p.$2.isNotEmpty);
    if (initial < 0) initial = 0;
    _tabs = TabController(
        length: pages.length, vsync: this, initialIndex: initial);
  }

  @override
  Widget build(BuildContext context) {
    final pages = _pages();
    _syncTabs(pages);
    final total = widget.library.favorites.length;
    return CsPage(
      child: Column(
        children: [
          TabBar(
            controller: _tabs,
            isScrollable: true,
            labelColor: csText,
            unselectedLabelColor: csGrayText,
            indicatorColor: csPrimary,
            tabs: [
              for (final p in pages)
                Tab(text: p.$2.isEmpty ? p.$1 : '${p.$1} (${p.$2.length})'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                for (final p in pages)
                  p.$2.isEmpty
                      ? _empty(p.$1, total == 0)
                      : _grid(p.$2),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty(String tab, bool libraryEmpty) {
    // The first tab is where a new user lands: explain how the library fills.
    final hint = libraryEmpty
        ? 'Open a title and tap the bookmark to save it here. '
            'Its watch status (Watching, Completed, ...) sorts it into these tabs.'
        : 'Nothing in $tab.';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.video_library_outlined,
                color: csGrayText, size: 44),
            const SizedBox(height: 12),
            Text('Nothing here yet',
                style: csHeader.copyWith(color: csText)),
            const SizedBox(height: 6),
            Text(hint, textAlign: TextAlign.center, style: csSmall),
          ],
        ),
      ),
    );
  }

  Widget _grid(List<Map<String, dynamic>> entries) {
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: csPosterWidth + 8,
        mainAxisExtent: csPosterHeight,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
      ),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        final url = e['url'] as String? ?? '';
        final seconds = widget.library.resumeSeconds[url] ?? 0;
        return GestureDetector(
          onLongPress: () => widget.onRemove(e),
          child: CsPoster(
            image: hostPoster(e['poster'] as String? ?? '',
                width: csPosterWidth, height: csPosterHeight),
            title: e['name'] as String? ?? '',
            // Only a real position, not "0m" for a title never played.
            episode: seconds > 0 ? csDuration(seconds.toDouble()) : null,
            onTap: () => widget.onOpen(MediaTitle(
              name: e['name'] as String? ?? '',
              url: url,
              posterUrl: e['poster'] as String? ?? '',
              providerId: e['providerId'] as String? ?? '',
              providerName: e['provider'] as String? ?? '',
            )),
          ),
        );
      },
    );
  }
}

// ---- title page (result) ----

class TitleScreen extends StatefulWidget {
  const TitleScreen({
    super.key,
    required this.title,
    required this.library,
    required this.onToggleFavorite,
    required this.onStatusChanged,
    required this.onResumeChanged,
  });

  final MediaTitle title;
  final Library library;
  final void Function(Map<String, dynamic> entry) onToggleFavorite;
  final void Function(String url, String status) onStatusChanged;
  final void Function(String url, int seconds) onResumeChanged;

  @override
  State<TitleScreen> createState() => _TitleScreenState();
}

class _TitleScreenState extends State<TitleScreen> {
  TitleDetails? _details;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final provider = providerById(widget.title.providerId);
    if (provider == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final details = await provider.load(widget.title);
      if (!mounted) return;
      setState(() {
        _details = details;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = shortError(e);
        _busy = false;
      });
    }
  }

  Future<void> _play(Entry entry) async {
    final provider = providerById(widget.title.providerId);
    if (provider == null) return;
    final links = await _resolve(provider, entry);
    if (links == null || links.videoUrl.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No playable stream found')));
      return;
    }
    if (!mounted) return;
    final resume = widget.library.resumeSeconds[links.videoUrl] ?? 0;
    final videoUrl = links.videoUrl;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerScreen(
        title: widget.title.name,
        videoUrl: videoUrl,
        subtitleUrl: links.subtitleUrl,
        headers: links.headers,
        startAt: resume,
        onProgress: (seconds) => widget.onResumeChanged(videoUrl, seconds),
      ),
    ));
  }

  Future<StreamLinks?> _resolve(Provider provider, Entry entry) async {
    final links = await showDialog<StreamLinks>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ResolveDialog(
        title: widget.title.name,
        entry: entry.name,
        resolve: () async {
          final found = await provider.loadLinks(widget.title, entry);
          if (found != null && found.videoUrl.isNotEmpty) return found;
          // The provider only knows the host page: extract the stream from it.
          return _extract(entry);
        },
      ),
    );
    return links;
  }

  /// Asks the host to extract links from [entry]'s page and returns the best
  /// one, or null when there is none.
  Future<StreamLinks?> _extract(Entry entry) async {
    final page = entry.url.isNotEmpty ? entry.url : entry.data;
    if (page.isEmpty) return null;
    dynamic media;
    try {
      media = await hostExtractMedia(page);
    } catch (_) {
      return null;
    }
    final rawLinks = media['links'];
    final links = rawLinks is List ? rawLinks : const [];
    var best = '';
    var bestQuality = -1;
    var headers = null;
    for (final link in links) {
      final linkUrl = (link['url'] ?? '').toString();
      if (linkUrl.isEmpty) continue;
      final raw = link['quality'];
      final quality = raw == null ? 0 : raw as int;
      if (best.isEmpty || quality > bestQuality) {
        best = linkUrl;
        bestQuality = quality;
        headers = link['headers'];
      }
    }
    if (best.isEmpty) return null;
    String? subtitleUrl;
    final rawSubs = media['subtitles'];
    final subs = rawSubs is List ? rawSubs : const [];
    for (final sub in subs) {
      final subUrl = (sub['url'] ?? '').toString();
      if (subUrl.isNotEmpty) {
        subtitleUrl = subUrl;
        break;
      }
    }
    return StreamLinks(
      videoUrl: best,
      subtitleUrl: subtitleUrl,
      headers: headers is Map ? headers : null,
    );
  }

  void _changeStatus() {
    final url = widget.title.url;
    final current = widget.library.statusOf(url);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: csGrayBackground,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Watch status', style: csHeader),
            ),
            for (final status in kWatchTypes)
              ListTile(
                leading: Icon(Icons.bookmark,
                    color: status == current ? csPrimary : csGrayText),
                title: Text(status, style: csBody),
                trailing: status == current
                    ? const Icon(Icons.check, color: csPrimary)
                    : null,
                onTap: () {
                  Navigator.pop(context);
                  widget.onStatusChanged(url, status);
                  setState(() {});
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.title;
    final saved = widget.library.has(t.url);
    final status = widget.library.statusOf(t.url);
    return Scaffold(
      backgroundColor: csBlackBackground,
      appBar: AppBar(
        backgroundColor: csGrayBackground,
        elevation: 0,
        foregroundColor: csText,
        title: Text(t.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: csText, fontSize: 17, fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: saved ? 'Remove from library' : 'Add to library',
            onPressed: () => widget.onToggleFavorite({
              'name': t.name,
              'url': t.url,
              'poster': t.posterUrl,
              'provider': t.providerName,
              'providerId': t.providerId,
            }),
            icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border,
                color: saved ? csPrimary : csText),
          ),
          IconButton(
            tooltip: 'Open in browser',
            onPressed: () => hostOpenUrl(t.url),
            icon: const Icon(Icons.public, color: csText),
          ),
        ],
      ),
      body: _busy
          ? const CsLoading()
          : _error != null
              ? CsError(
                  message: _error!,
                  onReload: _load,
                  onOpenInBrowser: () => hostOpenUrl(t.url),
                )
              : _content(t, status),
    );
  }

  Widget _content(MediaTitle t, String status) {
    final details = _details;
    if (details == null) return const SizedBox.shrink();
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        // The top poster banner with the shadow (result_top_holder).
        SizedBox(
          height: 200,
          child: Stack(
            fit: StackFit.expand,
            children: [
              hostPoster(details.posterUrl.isNotEmpty
                  ? details.posterUrl
                  : t.posterUrl),
              const CsBottomShadow(height: 60),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(csPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: csTitle),
              const SizedBox(height: 5),
              CsMetaRow(
                site: t.providerName,
                items: [
                  details.type,
                  details.year,
                  if (details.score.isNotEmpty) 'Rated: ${details.score}',
                  details.status,
                ],
              ),
              const SizedBox(height: 8),
              if (details.description.isNotEmpty)
                Text(details.description, style: csBody),
              if (details.cast.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Cast: ${details.cast.join(', ')}', style: csMuted),
              ],
              if (details.tags.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    for (final tag in details.tags)
                      CsBadge(text: tag, color: csIconGray),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              // The Play button (WhiteButton in fragment_result.xml).
              if (details.entries.isNotEmpty)
                CsPrimaryButton(
                  label: details.entries.length == 1
                      ? 'Play Movie'
                      : 'Play First Episode',
                  onPressed: () => _play(details.entries.first),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: CsSecondaryButton(
                      label: status.isEmpty ? 'Watch status' : status,
                      icon: Icons.bookmark,
                      selected: status.isNotEmpty,
                      onPressed: _changeStatus,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (details.trailerUrl.isNotEmpty)
                    CsSecondaryButton(
                      label: 'Trailer',
                      icon: Icons.videocam,
                      onPressed: () => hostOpenUrl(details.trailerUrl),
                    ),
                ],
              ),
              const SizedBox(height: 15),
              Text(
                  details.entries.length == 1
                      ? '1 Episode'
                      : '${details.entries.length} Episodes',
                  style: csHeader),
              const SizedBox(height: 8),
              for (final e in details.entries)
                CsEpisodeRow(
                  name: e.name,
                  subtitle: e.subtitle,
                  onTap: () => _play(e),
                ),
              const SizedBox(height: 40),
            ],
          ),
        ),
      ],
    );
  }
}

/// The loading dialog while the links resolve.
class _ResolveDialog extends StatefulWidget {
  const _ResolveDialog({
    required this.title,
    required this.entry,
    required this.resolve,
  });

  final String title;
  final String entry;
  final Future<StreamLinks?> Function() resolve;

  @override
  State<_ResolveDialog> createState() => _ResolveDialogState();
}

class _ResolveDialogState extends State<_ResolveDialog> {
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      final links = await widget.resolve();
      if (!mounted) return;
      Navigator.of(context).pop(links);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = shortError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: csGrayBackground,
      title: Text(widget.title,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: csHeader),
      content: _error == null
          ? Row(
              children: [
                const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: csPrimary)),
                const SizedBox(width: 12),
                Expanded(
                    child: Text('Loading ${widget.entry}…', style: csBody)),
              ],
            )
          : Text(_error!, style: csBody),
      actions: [
        if (_error != null)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close', style: TextStyle(color: csText)),
          ),
      ],
    );
  }
}

// ---- player ----

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.title,
    required this.videoUrl,
    required this.subtitleUrl,
    required this.startAt,
    required this.onProgress,
    this.headers,
  });

  final String title;
  final String videoUrl;
  final String? subtitleUrl;
  final dynamic headers;
  final int startAt;
  final void Function(int seconds) onProgress;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  String? _playerId;
  Map<String, dynamic> _state = {};
  Timer? _poll;
  Timer? _save;
  bool _controls = true;
  bool _subsOn = false;
  bool _started = false;
  bool _locked = false;
  String? _error;
  double? _speed;

  double get _position => ((_state['position'] as num?) ?? 0).toDouble();
  double get _duration => ((_state['duration'] as num?) ?? 0).toDouble();
  bool get _playing => _state['playing'] == true;

  @override
  void initState() {
    super.initState();
    // Synchronous: the player widget loads the stream on its own.
    try {
      final id = hostVideoCreate(widget.videoUrl, headers: widget.headers);
      _playerId = id;
      _poll = Timer.periodic(const Duration(milliseconds: 500), (_) => _tick());
      _save = Timer.periodic(const Duration(seconds: 5), (_) {
        if (_position > 0) widget.onProgress(_position.round());
      });
    } catch (e) {
      _error = shortError(e);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final id = _playerId;
    if (id == null || _started) return;
    _started = true;
    if (widget.startAt > 0) {
      hostVideoSeek(id, widget.startAt.toDouble()).catchError((_) {});
    }
    if ((widget.subtitleUrl ?? '').isNotEmpty) {
      hostVideoSetSubtitles(id, widget.subtitleUrl!)
          .then((_) {
            if (mounted) setState(() => _subsOn = true);
          })
          .catchError((_) {});
    }
  }

  void _tick() {
    final id = _playerId;
    if (id == null || !mounted) return;
    try {
      final s = hostVideoState(id);
      setState(() => _state = s);
    } catch (_) {}
  }

  Future<void> _togglePlay() async {
    final id = _playerId;
    if (id == null) return;
    if (_playing) {
      await hostVideoPause(id);
    } else {
      await hostVideoPlay(id);
    }
    _tick();
  }

  Future<void> _seekRelative(int seconds) async {
    final id = _playerId;
    if (id == null || _duration <= 0) return;
    final target = (_position + seconds).clamp(0, _duration).toDouble();
    await hostVideoSeek(id, target);
    _tick();
  }

  Future<void> _toggleSubs() async {
    final id = _playerId;
    if (id == null) return;
    final on = !_subsOn;
    try {
      await hostVideoSetSubtitles(id, on ? (widget.subtitleUrl ?? '') : '');
      setState(() => _subsOn = on);
    } catch (_) {}
  }

  void _setSpeed(double? speed) {
    final id = _playerId;
    if (id == null) return;
    if (speed != null) {
      setState(() => _speed = speed);
      hostVideoSetSpeed(id, speed).catchError((_) {});
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: csGrayBackground,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Playback speed', style: csHeader),
            ),
            for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
              ListTile(
                title: Text('${s}x', style: csBody),
                trailing: _speed == s
                    ? const Icon(Icons.check, color: csPrimary)
                    : null,
                onTap: () {
                  Navigator.pop(context);
                  _setSpeed(s);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();
    _save?.cancel();
    final pos = _position;
    if (pos > 0) widget.onProgress(pos.round());
    final id = _playerId;
    if (id != null) hostVideoClose(id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = _playerId;
    if (_error != null) {
      return Scaffold(
        backgroundColor: csBlack,
        body: CsError(
          message: _error!,
          onReload: () {
            setState(() {
              _error = null;
              _playerId = null;
            });
            setState(() {
              try {
                _playerId =
                    hostVideoCreate(widget.videoUrl, headers: widget.headers);
              } catch (e) {
                _error = shortError(e);
              }
            });
          },
        ),
      );
    }
    if (id == null) {
      return const Scaffold(
        backgroundColor: csBlack,
        body: Center(child: CircularProgressIndicator(color: csPrimary)),
      );
    }
    return Scaffold(
      backgroundColor: csBlack,
      body: LayoutBuilder(builder: (context, box) {
        final width = box.maxWidth.isFinite ? box.maxWidth : 360.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: GestureDetector(
                onTap: () => setState(() {
                  if (!_locked) _controls = !_controls;
                }),
                onDoubleTap: () => _seekRelative(10),
                child: SizedBox(width: width, child: hostVideoPlayer(id)),
              ),
            ),
            if (_controls && !_locked) _overlay(),
            if (_locked) _lockedOverlay(),
          ],
        );
      }),
    );
  }

  Widget _overlay() {
    final progress = _duration > 0
        ? (_position / _duration).clamp(0.0, 1.0).toDouble()
        : 0.0;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [csDarkBar, Color(0x00000000), csDarkBar],
          stops: [0, 0.5, 1],
        ),
      ),
      child: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back, color: csWhite),
                ),
                Expanded(
                  child: Text(widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: csWhite,
                          fontSize: 14,
                          fontWeight: FontWeight.bold)),
                ),
                IconButton(
                  tooltip: 'Lock',
                  onPressed: () => setState(() {
                    _locked = true;
                    _controls = false;
                  }),
                  icon: const Icon(Icons.lock_open, color: csWhite),
                ),
              ],
            ),
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                iconSize: 32,
                onPressed: () => _seekRelative(-10),
                icon: const Icon(Icons.replay_10, color: csWhite),
              ),
              const SizedBox(width: 16),
              IconButton(
                iconSize: 56,
                onPressed: _togglePlay,
                icon: Icon(
                    _playing
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_filled,
                    color: csWhite),
              ),
              const SizedBox(width: 16),
              IconButton(
                iconSize: 32,
                onPressed: () => _seekRelative(10),
                icon: const Icon(Icons.forward_10, color: csWhite),
              ),
            ],
          ),
          const Spacer(),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                children: [
                  Slider(
                    value: progress,
                    activeColor: csWhite,
                    inactiveColor: const Color(0x66B5B5B5),
                    onChangeEnd: (v) {
                      final id = _playerId;
                      if (id == null || _duration <= 0) return;
                      hostVideoSeek(id, (v * _duration).clamp(0, _duration).toDouble())
                          .catchError((_) {});
                    },
                    onChanged: (_) {},
                  ),
                  Row(
                    children: [
                      Text('${csTime(_position)} / ${csTime(_duration)}',
                          style: const TextStyle(
                              color: csWhite, fontSize: 12)),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Speed',
                        onPressed: () => _setSpeed(null),
                        icon: Text(_speed == null ? '1x' : '${_speed}x',
                            style: const TextStyle(
                                color: csWhite,
                                fontWeight: FontWeight.bold)),
                      ),
                      if ((widget.subtitleUrl ?? '').isNotEmpty)
                        IconButton(
                          tooltip: 'Subtitles',
                          onPressed: _toggleSubs,
                          icon: Icon(
                              _subsOn ? Icons.subtitles : Icons.subtitles_off,
                              color: _subsOn ? csPrimary : csWhite),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _lockedOverlay() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Row(
          children: [
            IconButton(
              onPressed: () => setState(() {
                _locked = false;
                _controls = true;
              }),
              icon: const Icon(Icons.lock, color: csWhite),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- native media center data contract ----
//
// The native app's media center calls this top-level entrypoint with a JSON
// request and renders the JSON response itself. Providers stay here.

String _reqStr(Map<String, dynamic> req, String key) =>
    (req[key] ?? '').toString();

Map<String, dynamic> _titleMap(MediaTitle t) => <String, dynamic>{
      'name': t.name,
      'url': t.url,
      'providerId': t.providerId,
      'providerName': t.providerName,
      'posterUrl': t.posterUrl,
      'score': t.score,
      'episode': t.episode,
      'quality': t.quality,
      'isDub': t.isDub,
      'isSub': t.isSub,
      'type': t.type,
    };

Map<String, dynamic> _entryMap(Entry e) => <String, dynamic>{
      'name': e.name,
      'subtitle': e.subtitle ?? '',
      'data': e.data,
      'url': e.url,
    };

Future<String> mediaOp(String requestJson) async {
  final decoded = hostJsonDecode(requestJson);
  final req = <String, dynamic>{};
  if (decoded is Map) {
    for (final e in decoded.entries) req[e.key.toString()] = e.value;
  }
  final op = _reqStr(req, 'op');
  if (op == 'providers') {
    return hostJsonEncode(<String, dynamic>{
      'providers': [
        for (final p in kProviders)
          <String, dynamic>{
            'id': p.id,
            'name': p.name,
            'description': p.description,
            'siteUrl': p.siteUrl,
            'type': p.category,
          }
      ],
    });
  }
  final providerId = _reqStr(req, 'provider');
  Provider? provider;
  for (final p in kProviders) {
    if (p.id == providerId) {
      provider = p;
      break;
    }
  }
  if (provider == null) {
    return hostJsonEncode(<String, dynamic>{'error': 'Unknown provider'});
  }
  if (op == 'home') {
    final rows = await provider.homeRows();
    return hostJsonEncode(<String, dynamic>{
      'title': provider.name,
      'items': rows.isEmpty
          ? <dynamic>[]
          : [for (final t in rows.first.items) _titleMap(t)],
      'rows': <Map<String, dynamic>>[
        for (final row in rows)
          <String, dynamic>{
            'title': row.title,
            'type': row.type,
            'items': [for (final t in row.items) _titleMap(t)],
          }
      ],
    });
  }
  if (op == 'search') {
    final items = await provider.search(_reqStr(req, 'query'));
    return hostJsonEncode(<String, dynamic>{
      'items': [for (final t in items) _titleMap(t)],
    });
  }
  if (op == 'load') {
    final url = _reqStr(req, 'url');
    final title = MediaTitle(
      name: _reqStr(req, 'name').isEmpty ? url : _reqStr(req, 'name'),
      url: url,
      providerId: provider.id,
      providerName: provider.name,
      posterUrl: _reqStr(req, 'poster'),
    );
    final details = await provider.load(title);
    return hostJsonEncode(<String, dynamic>{
      'description': details.description,
      'posterUrl': details.posterUrl,
      'type': details.type,
      'year': details.year,
      'score': details.score,
      'status': details.status,
      'tags': details.tags,
      'cast': details.cast,
      'trailerUrl': details.trailerUrl,
      'entries': [for (final e in details.entries) _entryMap(e)],
    });
  }
  if (op == 'links') {
    final titleUrl = _reqStr(req, 'titleUrl');
    final title = MediaTitle(
      name: _reqStr(req, 'titleName').isEmpty
          ? titleUrl
          : _reqStr(req, 'titleName'),
      url: titleUrl,
      providerId: provider.id,
      providerName: provider.name,
      posterUrl: _reqStr(req, 'poster'),
    );
    final entry = Entry(
      name: _reqStr(req, 'entryName'),
      data: _reqStr(req, 'entryData'),
      url: _reqStr(req, 'entryUrl'),
    );
    try {
      final firstSource = req['firstSource'] == true;
      final links = firstSource
          ? await provider.loadFirstLink(title, entry)
          : await provider.loadLinks(title, entry);
      if (links != null && links.videoUrl.isNotEmpty) {
        final subUrl = links.subtitleUrl ?? '';
        final extraSources = links.sources;
        final extraSubs = links.subtitles;
        return hostJsonEncode(<String, dynamic>{
          'videoUrl': links.videoUrl,
          'subtitleUrl': subUrl,
          'headers': links.headers,
          'sources': extraSources.isNotEmpty
              ? extraSources
              : [
                  <String, dynamic>{
                    'url': links.videoUrl,
                    'label': provider.name,
                    'quality': 0,
                    'headers': links.headers,
                  }
                ],
          'subtitles': extraSubs.isNotEmpty
              ? extraSubs
              : subUrl.isEmpty
                  ? <Map<String, dynamic>>[]
                  : [
                      <String, dynamic>{
                        'url': subUrl,
                        'label': 'Default',
                        'headers': <String, String>{},
                      }
                    ],
        });
      }
    } catch (_) {}
    final page = entry.url.isNotEmpty ? entry.url : entry.data;
    if (page.isNotEmpty) {
      try {
        final media = await hostExtractMedia(page);
        final rawLinks = media['links'];
        final links = rawLinks is List ? rawLinks : const [];
        final all = <Map<String, dynamic>>[];
        var bestIndex = -1;
        var bestQuality = -1;
        var i = 0;
        for (final link in links) {
          final linkUrl = (link['url'] ?? '').toString();
          if (linkUrl.isEmpty) {
            i++;
            continue;
          }
          final raw = link['quality'];
          final quality = raw is num ? raw.toInt() : 0;
          final rawName = (link['name'] ?? '').toString();
          final rawSource = (link['source'] ?? '').toString();
          var label = rawName.isNotEmpty ? rawName : rawSource;
          if (label.isEmpty) label = 'Source ${i + 1}';
          if (quality > 0) label = '$label ${quality}p';
          all.add(<String, dynamic>{
            'url': linkUrl,
            'label': label,
            'quality': quality,
            'headers': link['headers'],
          });
          if (bestIndex < 0 || quality > bestQuality) {
            bestIndex = all.length - 1;
            bestQuality = quality;
          }
          i++;
        }
        if (bestIndex >= 0) {
          final bestMap = all[bestIndex];
          final best = (bestMap['url'] ?? '').toString();
          final headers = bestMap['headers'];
          final ordered = <Map<String, dynamic>>[];
          ordered.add(bestMap);
          var j = 0;
          for (final item in all) {
            if (j != bestIndex) ordered.add(item);
            j++;
          }
          final subsOut = <Map<String, dynamic>>[];
          var subtitleUrl = '';
          final rawSubs = media['subtitles'];
          final subs = rawSubs is List ? rawSubs : const [];
          for (final sub in subs) {
            final subUrl = (sub['url'] ?? '').toString();
            if (subUrl.isEmpty) continue;
            if (subtitleUrl.isEmpty) subtitleUrl = subUrl;
            final rawLabel = (sub['label'] ?? '').toString();
            final rawLang = (sub['language'] ?? '').toString();
            var label = rawLabel.isNotEmpty ? rawLabel : rawLang;
            if (label.isEmpty) label = 'Default';
            subsOut.add(<String, dynamic>{
              'url': subUrl,
              'label': label,
              'headers': sub['headers'],
            });
          }
          return hostJsonEncode(<String, dynamic>{
            'videoUrl': best,
            'subtitleUrl': subtitleUrl,
            'headers': headers,
            'sources': ordered,
            'subtitles': subsOut,
          });
        }
      } catch (_) {}
    }
    return hostJsonEncode(<String, dynamic>{'error': 'No playable stream found'});
  }
  return hostJsonEncode(<String, dynamic>{'error': 'Unknown operation'});
}
