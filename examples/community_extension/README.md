# Community (extension)

The community board of BuckMe, built as an extension: announcements,
discussions and events shared with nearby BuckMe friends over the peer
network, rendered by the extension interpreter.

The board now lives only here — the host app no longer ships a built-in
community screen. Install this extension from the Marketplace to get it.

This one is **fully wired**: it reads and writes the real community board
through the host's `social` surface. A post made here is broadcast to
friends exactly like any other community post.

## What works

- The same two views: posts (with the announcement toggle) and events
  (with the date/time picker).
- Posting, and deleting your own posts / cancelling your own events.
- Hiding other people's posts and events (locally).
- Live data: the board reloads from the host on every change.

## Differences from the original built-in screen

- No pull-to-refresh (the board reloads on change instead).
- No delete confirmation dialog.

## Publish

Tag `com.example.community@1.0.0` in `bytarchlabs/buckme-extensions`.
