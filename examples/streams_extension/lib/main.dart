// Streams, a media center built as an extension.
//
// The provider interface mirrors CloudStream's MainAPI lifecycle:
//   search(query)  -> a list of titles
//   load(title)    -> the title's playable entries (episodes/channels)
//   loadLinks(entry) -> stream links (+ optional subtitle files)
// Each provider is a small Dart class in this bundle using hostFetch.
//
// Playback is the host's media bridge: the video is native, so the host
// owns the player and this UI draws its own overlay (progress, play/pause,
// seek, subtitle toggle) and polls hostVideoState.
//
// The library (watchlist, continue watching, resume position) lives in this
// extension's private folder through the host's file bridge.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'dart:async';

import 'package:flutter/material.dart';

import 'ext_api.dart';
import 'providers.dart';

void main() {}

Widget build(BuildContext context) => const StreamsScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kLine = Color(0xFF2C1D3D);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kAccent = Color(0xFF00D9C0);

const String kLibraryFile = 'library.json';

// ---- library (private files) ----

class Library {
  final List<Map<String, dynamic>> watchlist;
  final Map<String, int> resumeSeconds;

  Library({required this.watchlist, required this.resumeSeconds});

  factory Library.empty() => Library(watchlist: [], resumeSeconds: {});

  factory Library.fromJson(Map<String, dynamic> j) => Library(
        watchlist: [
          for (final e in (j['watchlist'] as List? ?? const []))
            if (e is Map) Map<String, dynamic>.from(e)
        ],
        resumeSeconds: {
          for (final e in (j['resume'] as Map? ?? const {}).entries)
            e.key.toString(): (e.value as num?)?.toInt() ?? 0
        },
      );

  Map<String, dynamic> toJson() => {
        'watchlist': watchlist,
        'resume': resumeSeconds,
      };

  bool has(String url) => watchlist.any((e) => e['url'] == url);

  Library toggle(Map<String, dynamic> entry) {
    final next = [
      for (final e in watchlist)
        if (e['url'] != entry['url']) e
    ];
    if (next.length == watchlist.length) next.insert(0, entry);
    return Library(watchlist: next, resumeSeconds: resumeSeconds);
  }

  Library withResume(String url, int seconds) => Library(
        watchlist: watchlist,
        resumeSeconds: Map.of(resumeSeconds)..[url] = seconds,
      );
}

class StreamsScreen extends StatefulWidget {
  const StreamsScreen({super.key});

  @override
  State<StreamsScreen> createState() => _StreamsScreenState();
}

class _StreamsScreenState extends State<StreamsScreen> {
  Library _library = Library.empty();
  final TextEditingController _search = TextEditingController();
  List<MediaTitle> _results = [];
  bool _busy = false;
  String? _error;
  MediaTitle? _openTitle;

  @override
  void initState() {
    super.initState();
    _loadLibrary();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadLibrary() async {
    try {
      final raw = await hostReadFile(kLibraryFile);
      if (raw == null) return;
      final decoded = hostJsonDecode(raw);
      if (decoded is Map<String, dynamic> && mounted) {
        setState(() => _library = Library.fromJson(decoded));
      }
    } catch (_) {}
  }

  Future<void> _saveLibrary(Library next) async {
    setState(() => _library = next);
    try {
      await hostWriteFile(kLibraryFile, hostJsonEncode(next.toJson()));
    } catch (_) {}
  }

  Future<void> _search_(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _results = [];
    });
    final out = <MediaTitle>[];
    final errors = <String>[];
    for (final p in kProviders) {
      try {
        out.addAll(await p.search(q));
      } catch (e) {
        errors.add('${p.name}: ${_short(e)}');
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _results = out;
      if (out.isEmpty && errors.isNotEmpty) _error = errors.join('\n');
    });
  }

  static String _short(Object e) =>
      e.toString().replaceFirst('Exception: ', '');

  @override
  Widget build(BuildContext context) {
    if (_openTitle != null) {
      return TitleScreen(
        title: _openTitle!,
        library: _library,
        onToggleLibrary: (entry) => _saveLibrary(_library.toggle(entry)),
        onResumeChanged: (url, seconds) =>
            _saveLibrary(_library.withResume(url, seconds)),
        onBack: () => setState(() => _openTitle = null),
      );
    }
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: kTextDark,
        title: const Text('Streams',
            style: TextStyle(
                color: kTextDark,
                fontSize: 20,
                fontWeight: FontWeight.w800)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: _search_,
            style: const TextStyle(color: kTextDark),
            decoration: InputDecoration(
              hintText: 'Search movies, channels, shows…',
              hintStyle: const TextStyle(color: kTextMuted),
              prefixIcon: const Icon(Icons.search, color: kTextMuted),
              filled: true,
              fillColor: kCard,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 12),
          if (_busy)
            const Center(
                child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(color: kPrimary),
            )),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!,
                  style:
                      const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
          if (!_busy && _results.isEmpty && _error == null)
            _browse(),
          for (final t in _results) _titleCard(t),
        ],
      ),
    );
  }

  Widget _browse() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_library.watchlist.isNotEmpty) ...[
          const Text('Your library',
              style: TextStyle(
                  color: kTextDark,
                  fontSize: 15,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          for (final e in _library.watchlist.take(10))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.bookmark, color: kAccent, size: 18),
              title: Text(e['name'] as String? ?? '',
                  style: const TextStyle(color: kTextDark, fontSize: 13)),
              subtitle: Text(e['provider'] as String? ?? '',
                  style:
                      const TextStyle(color: kTextMuted, fontSize: 11)),
              trailing: const Icon(Icons.chevron_right, color: kTextMuted),
              onTap: () => setState(() => _openTitle = MediaTitle(
                    name: e['name'] as String? ?? '',
                    url: e['url'] as String? ?? '',
                    providerId: e['providerId'] as String? ?? '',
                    providerName: e['provider'] as String? ?? '',
                  )),
            ),
          const SizedBox(height: 16),
        ],
        const Text('Providers',
            style: TextStyle(
                color: kTextDark,
                fontSize: 15,
                fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        for (final p in kProviders)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: kCard, borderRadius: BorderRadius.circular(12)),
            child: Row(
              children: [
                const Icon(Icons.play_circle_outline, color: kPrimary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.name,
                          style: const TextStyle(
                              color: kTextDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 13)),
                      Text(p.description,
                          style: const TextStyle(
                              color: kTextMuted, fontSize: 11)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        const Text(
          'Only public or freely licensed sources are listed. Nothing is hosted '
          'by this app.',
          style: TextStyle(color: kTextMuted, fontSize: 10.5, height: 1.4),
        ),
      ],
    );
  }

  Widget _titleCard(MediaTitle t) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: const Icon(Icons.movie_outlined, color: kPrimary),
        title: Text(t.name,
            style: const TextStyle(
                color: kTextDark,
                fontSize: 13,
                fontWeight: FontWeight.w600)),
        subtitle: Text(t.providerName,
            style: const TextStyle(color: kTextMuted, fontSize: 11)),
        trailing: const Icon(Icons.chevron_right, color: kTextMuted),
        onTap: () => setState(() => _openTitle = t),
      ),
    );
  }
}

// ---- title page ----

class TitleScreen extends StatefulWidget {
  const TitleScreen({
    super.key,
    required this.title,
    required this.library,
    required this.onToggleLibrary,
    required this.onResumeChanged,
    required this.onBack,
  });

  final MediaTitle title;
  final Library library;
  final void Function(Map<String, dynamic> entry) onToggleLibrary;
  final void Function(String url, int seconds) onResumeChanged;
  final VoidCallback onBack;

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
        _error = e.toString().replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  Future<void> _play(Entry entry) async {
    final provider = providerById(widget.title.providerId);
    if (provider == null) return;
    setState(() => _busy = true);
    StreamLinks? links;
    try {
      links = await provider.loadLinks(widget.title, entry);
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (links == null || links.videoUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No playable stream found')));
      return;
    }
    final resume = widget.library.resumeSeconds[links.videoUrl] ?? 0;
    final videoUrl = links.videoUrl;
    final subtitleUrl = links.subtitleUrl;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerScreen(
        title: widget.title.name,
        videoUrl: videoUrl,
        subtitleUrl: subtitleUrl,
        startAt: resume,
        onProgress: (seconds) => widget.onResumeChanged(videoUrl, seconds),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.title;
    final saved = widget.library.has(t.url);
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: kTextDark,
        leading: IconButton(
            onPressed: widget.onBack,
            icon: const Icon(Icons.arrow_back_ios_new, size: 20)),
        title: Text(t.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: kTextDark,
                fontSize: 17,
                fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: saved ? 'Remove from library' : 'Add to library',
            onPressed: () => widget.onToggleLibrary({
              'name': t.name,
              'url': t.url,
              'provider': t.providerName,
              'providerId': t.providerId,
            }),
            icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border,
                color: saved ? kAccent : kTextDark),
          ),
        ],
      ),
      body: _busy
          ? const Center(child: CircularProgressIndicator(color: kPrimary))
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: kTextMuted, fontSize: 13)),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if ((_details?.posterUrl ?? '').isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                            color: kCard,
                            borderRadius: BorderRadius.circular(12)),
                        child: Text(_details!.posterUrl,
                            style: const TextStyle(
                                color: kTextMuted, fontSize: 10.5)),
                      ),
                    const SizedBox(height: 12),
                    Text(_details?.description ?? '',
                        style: const TextStyle(
                            color: kTextMuted,
                            fontSize: 12.5,
                            height: 1.5)),
                    const SizedBox(height: 12),
                    for (final e in (_details?.entries ?? const <Entry>[]))
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                            color: kCard,
                            borderRadius: BorderRadius.circular(12)),
                        child: ListTile(
                          leading:
                              const Icon(Icons.play_arrow, color: kSavings),
                          title: Text(e.name,
                              style: const TextStyle(
                                  color: kTextDark, fontSize: 13)),
                          subtitle: (e.subtitle ?? '').isEmpty
                              ? null
                              : Text(e.subtitle!,
                                  style: const TextStyle(
                                      color: kTextMuted, fontSize: 11)),
                          onTap: () => _play(e),
                        ),
                      ),
                  ],
                ),
    );
  }
}

// ---- player with our own overlay ----

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.title,
    required this.videoUrl,
    required this.subtitleUrl,
    required this.startAt,
    required this.onProgress,
  });

  final String title;
  final String videoUrl;
  final String? subtitleUrl;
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
  String? _error;

  double get _position => ((_state['position'] as num?) ?? 0).toDouble();
  double get _duration => ((_state['duration'] as num?) ?? 0).toDouble();
  bool get _playing => _state['playing'] == true;

  @override
  void initState() {
    super.initState();
    // Everything here is synchronous: the player widget loads the stream on
    // its own, so no host future has to be awaited before the UI appears.
    try {
      final id = hostVideoCreate(widget.videoUrl);
      _playerId = id;
      _poll = Timer.periodic(const Duration(milliseconds: 500), (_) => _tick());
      _save = Timer.periodic(const Duration(seconds: 5), (_) {
        if (_position > 0) widget.onProgress(_position.round());
      });
    } catch (e) {
      _error = e.toString().replaceFirst('Exception: ', '');
    }
  }

  /// Runs once the first frame is up, when seeking and subtitles have a
  /// player to talk to.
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
    if (id == null) return;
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

  String _time(double seconds) {
    final s = seconds.isFinite && seconds > 0 ? seconds.toInt() : 0;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
  }

  @override
  Widget build(BuildContext context) {
    final id = _playerId;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: kTextMuted, fontSize: 13)),
                ),
              )
            : id == null
                ? const Center(
                    child: CircularProgressIndicator(color: kPrimary))
                : LayoutBuilder(builder: (context, box) {
                    final width = box.maxWidth.isFinite
                        ? box.maxWidth
                        : 360.0;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        Center(
                          child: GestureDetector(
                            onTap: () =>
                                setState(() => _controls = !_controls),
                            child: SizedBox(
                              width: width,
                              child: hostVideoPlayer(id),
                            ),
                          ),
                        ),
                        if (_controls) _overlay(),
                      ],
                    );
                  }),
      ),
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
          colors: [Color(0xCC000000), Color(0x00000000), Color(0xDD000000)],
          stops: [0, 0.5, 1],
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back, color: Colors.white),
              ),
              Expanded(
                child: Text(widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                iconSize: 32,
                onPressed: () => _seekRelative(-10),
                icon: const Icon(Icons.replay_10, color: Colors.white),
              ),
              const SizedBox(width: 16),
              IconButton(
                iconSize: 48,
                onPressed: _togglePlay,
                icon: Icon(
                    _playing
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_filled,
                    color: Colors.white),
              ),
              const SizedBox(width: 16),
              IconButton(
                iconSize: 32,
                onPressed: () => _seekRelative(10),
                icon: const Icon(Icons.forward_10, color: Colors.white),
              ),
            ],
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              children: [
                Slider(
                  value: progress,
                  activeColor: kPrimary,
                  inactiveColor: Colors.white24,
                  onChanged: (v) {
                    final id = _playerId;
                    if (id == null || _duration <= 0) return;
                    hostVideoSeek(id, v * _duration);
                  },
                ),
                Row(
                  children: [
                    Text('${_time(_position)} / ${_time(_duration)}',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 11)),
                    const Spacer(),
                    if ((widget.subtitleUrl ?? '').isNotEmpty)
                      IconButton(
                        tooltip: 'Subtitles',
                        onPressed: _toggleSubs,
                        icon: Icon(
                            _subsOn
                                ? Icons.subtitles
                                : Icons.subtitles_off,
                            color: _subsOn ? kSavings : Colors.white70,
                            size: 20),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
