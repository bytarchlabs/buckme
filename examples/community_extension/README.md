# Community (extension)

The app's community board (`lib/screens/community_screen.dart`) rebuilt as
a BuckMe extension: the same board — announcements, discussions and events
shared with nearby BuckMe friends over the peer network — rendered by the
extension interpreter.

This one is **fully wired**: it reads and writes the real community board
through the host's `social` surface. A post made here is broadcast to
friends exactly like a post made in the app's own Community screen.

## What works

- The same two views: posts (with the announcement toggle) and events
  (with the date/time picker).
- Posting, and deleting your own posts / cancelling your own events.
- Hiding other people's posts and events (locally, like the app does).
- Live data: the board reloads from the host on every change.

## Differences from the app screen

- No pull-to-refresh (the board reloads on change instead).
- No delete confirmation dialog.

## Publish

Tag `com.example.community@1.0.0` in `bytarchlabs/buckme-extensions`.
