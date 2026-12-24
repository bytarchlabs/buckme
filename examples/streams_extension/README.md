# Streams (extension)

A media center for BuckMe, modeled on CloudStream: providers supply
titles, the app plays them, and this extension ties the two together.

## Structure (CloudStream's lifecycle, in Dart)

- `lib/providers.dart`: a `Provider` interface mirroring `MainAPI`
  (`search` -> `load` -> `loadLinks`), plus one source (`Internet Archive`).
  Each provider returns plain data (`Title`, `TitleDetails`, `Entry`,
  `StreamLinks`) and fetches with the host's `hostFetch`.
- `lib/main.dart`: the UI. A search page, a title page (episodes /
  channels), a library (watchlist and resume positions in this
  extension's private folder via the `files` bridge), and a player page
  with our own overlay (progress slider, play/pause, ±10s, subtitle
  toggle) driving the host's `media` bridge.

## Why the player is a bridge

Video is native. The interpreter cannot hold an ExoPlayer controller, so
the host owns it: `hostVideoCreate(url)` returns an id synchronously,
`hostVideoPlayer(id)` is the widget (it loads the stream itself, with its
own spinner and error text), `hostVideoState(id)` is the
snapshot, and the controls are separate calls. Subtitles are side-loaded
(`hostVideoSetSubtitles(id, url)`).

## Adding a provider

Add a class in `providers.dart` implementing `Provider` and append it to
`kProviders`. Keep it to public or freely licensed sources: nothing is
hosted by the app.

## Publish

Tag `com.example.streams@1.0.0` in `bytarchlabs/buckme-extensions`.
