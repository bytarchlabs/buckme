# Streams (extension)

A media center for BuckMe, modeled on CloudStream: providers supply
titles, the app plays them, and this extension ties the two together.

## Structure (CloudStream's lifecycle, in Dart)

- `lib/providers.dart`: a `Provider` interface mirroring `MainAPI`
  (`homeItems` -> `search` -> `load` -> `loadLinks`), plus one source
  (`Internet Archive`). Each provider returns plain data (`MediaTitle`,
  `TitleDetails`, `Entry`, `StreamLinks`) and fetches with the host's
  `hostFetch`.
- `lib/ui.dart`: CloudStream's look. Its dark-theme colors
  (`app/src/main/res/values/colors.xml`), the poster cards and rails
  (`home_result_grid.xml`, `homepage_parent.xml`), the hero preview
  (`home_scroll_view.xml`), the search bar (`fragment_search.xml`), the
  title page pieces (`fragment_result.xml`) and the shared text styles.
- `lib/main.dart`: the screens, following CloudStream's navigation:
  - Home: a hero preview of the provider's catalog and poster rails
    (Continue Watching, Recent, Trending).
  - Search: the search bar with the filter chips and the search history.
  - Library: the watch-status tabs (Watching, Completed, On-Hold, Dropped,
    Plan to Watch) plus Favorites, like CloudStream's local list.
  - Title page (result): the poster banner, the metadata row, the Play
    button, the watch-status picker and the episode rows.
  - Player: the full-screen overlay (progress slider, play/pause, ±10s,
    speed, subtitle toggle, lock).

The library (favorites, watch status, resume position) and the recent
history live in this extension's private folder through the `files`
bridge.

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

Run `publish_ext.ps1 -Folder streams`: it packages every `lib/*.dart` file
as a release asset and refreshes the catalog entry.
