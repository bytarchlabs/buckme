# Feed (extension)

The home feed of BuckMe, built as an extension: your savings moments and
what friends share, with the All/Friends/Public/Money filters, cheers and
the story tray, rendered by the extension interpreter.

The Feed tab still ships in the host for now (it is the app's first screen);
the extension is the experimental port that will replace it once verified on
a phone.

This one is **fully wired**: moments, story groups and cheers come from the
host's `feed` surface, and stories and public posts open in the full viewers
through the `navigation` surface.

## What works

- The moment stream with kind badges, author labels, place and age.
- The All / Friends / Public / Money filters.
- Cheering a moment (sent to its author when it is a friend's).
- The story tray, opening the full story viewer per group.
- Public posts opening the full post viewer.

## Differences from the original built-in screen

- No live push streams or the minute clock: the list reloads when you open
  it or after an action.
- No story images in the tray and no photo banners: the bridged widget set
  has no Image.memory or story image decoder yet, so cards show the kind
  banner instead.
- No create sheet (story/post composers are not on the extension surface
  yet); a public post can still be published with `hostPublishPost`.
- Moments that point at another extension show a hint instead of opening it.

## Publish

Tag `com.example.feed@1.0.0` in `bytarchlabs/buckme-extensions`.
