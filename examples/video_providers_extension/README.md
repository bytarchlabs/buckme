# Video Providers (extension)

A media center extension bundling five video sources as BuckMe providers:

- Dailymotion: public video API + player metadata (HLS + subtitles).
- Internet Archive: advanced search, metadata, video/audio files, playlists.
- Invidious: public instance API for popular/trending, search and streams.
- Twitch: TwitchTracker live channels/search/channel pages and the public
  stream API.
- YouTube: search/load via YouTube pages and streams via direct player
  formats or Invidious fallbacks.

The UI is a Home / Search / Library / title page / player, using the same
host bridges as Streams. Every provider uses the host's network, HTML, JSON
and URL helpers.
