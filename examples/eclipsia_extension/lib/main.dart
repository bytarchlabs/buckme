// Eclipsia: the media center contract and a small home screen.
//
// The native media center calls mediaOp(json) for the catalog and streams;
// the build() screen lists the sources and where they come from.

import 'package:flutter/material.dart';

import 'eclipsia_framework.dart';
import 'eclipsia_sources.dart';
import 'ext_api.dart';
import 'providers.dart';

void main() {}

Widget build(BuildContext context) => const EclipsiaHome();

class EclipsiaHome extends StatelessWidget {
  const EclipsiaHome({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Eclipsia')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Text(
              '${kESources.length} sources for the BuckMe media center. '
              'Open the media center and pick Eclipsia to browse or search.',
            ),
          ),
          for (final source in kESources)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(source.name,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600)),
                  if (source.siteUrl.isNotEmpty)
                    Text(source.siteUrl,
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF9BA0A4))),
                ],
              ),
            ),
        ],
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
    final items = await provider.homeItems();
    return hostJsonEncode(<String, dynamic>{
      'title': provider.name,
      'items': [for (final t in items) _titleMap(t)],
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
      final links = await provider.loadLinks(title, entry);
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
