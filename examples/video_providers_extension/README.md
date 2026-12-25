# Video Providers (extension)

A media center extension bundling video sources as BuckMe providers:

- Dailymotion: public video API + player metadata (HLS + subtitles).
- Internet Archive: advanced search, metadata, video/audio files, playlists.
- Invidious: public instance API for popular/trending, search and streams.
- Twitch: TwitchTracker live channels/search/channel pages and the public
  stream API.
- YouTube: search/load via YouTube pages and streams via direct player
  formats or Invidious fallbacks.
- Eclipsia: 53 sources ported from the Eclipsia CloudStream collection
  (https://codefloe.com/eclipsia/cloudstream, https://eclipsia.dpdns.org).

The UI is a Home / Search / Library / title page / player, using the same
host bridges as Streams. Every provider uses the host's network, HTML, JSON
and URL helpers.

## Eclipsia sources

The Eclipsia plugins are stream resolvers keyed by TMDB id, so they appear as
one provider, **Eclipsia**, whose catalog (home, search, title details, seasons
and episodes) comes from TMDB and whose `loadLinks` resolves the 53 sources:

```
lib/eclipsia_framework.dart   shared models (EQuery, EStream, ESource),
                             JS-shaped helpers, network/HLS/TMDB helpers
lib/eclipsia_sources.dart    the kESources registry (one class per source)
lib/eclipsia_<id>.dart        one ported source each
```

Sources are resolved one after another. Each hit is pushed to the open player
with `hostMediaPush`, so playback starts on the first source while the rest
keep loading in the background; the call's final result carries everything.
The player shows a "Skip loading (N)" chip while that runs.

Ports keep the original endpoints, headers, parsing, filtering, sorting and
fallbacks. Known limits:

- Sources that need user settings or a token in the original (for example a
  ShowBox token) run with the defaults and may yield no streams.
- Byte-body requests are not possible through the host API, so a source
  whose core request needs one is partially ported (documented in its file).
- No source has been exercised against the live sites from this repo; run the
  media center on a device to check one.
