# Eclipsia (extension)

The Eclipsia CloudStream collection (https://codefloe.com/eclipsia/cloudstream,
https://eclipsia.dpdns.org) as BuckMe media providers: 53 sources on a shared
TMDB catalog.

- One provider, **Eclipsia**: home and search come from TMDB, a title page
  lists its episodes (or a single play entry for a movie), and each entry's
  links resolve every source in turn.
- Each source that finds streams is pushed to the open player immediately
  (`hostMediaPush`), so playback starts on the first one while the rest keep
  loading in the background; the player shows a "Skip loading (N)" chip.
- The final result carries every stream and subtitle, best first.

```
lib/main.dart               mediaOp contract + the source list screen
lib/providers.dart          the models and EclipsiaProvider
lib/eclipsia_framework.dart shared models, JS-shaped helpers, TMDB/HLS/network
lib/eclipsia_sources.dart   the kESources registry
lib/eclipsia_<id>.dart       one ported CloudStream source each
```

Sources that needed user settings or a token in the original run with their
defaults and may yield no streams; a source whose core request needs a byte
body is partially ported (noted in its file). None has been exercised against
the live sites from this repo.
