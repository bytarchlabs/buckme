// Errands extension: errand pings shared with friends.

# Errands (extension)

The errand-ping board of BuckMe, built as an extension: ask nearby friends
for a small hand, take a ping yourself, mark it done. Pings expire after 24
hours and travel over the peer network, rendered by the extension
interpreter.

The board now lives only here — the host app no longer ships a built-in
errands screen. Install this extension from the Marketplace to get it.

This one is **fully wired**: it reads and writes the real ping list through
the host's `social` surface, and pins the user's current location through
the `location` surface. A ping posted here is broadcast to friends exactly
like any other errand ping.

## What works

- Posting a ping with an optional place, thank-you and note.
- Attaching the current location as a map pin.
- Taking ("I'll do it"), completing and releasing pings.
- Removing your own pings; hiding other people's (locally).
- Live data: the list reloads from the host on every action.
- Shell contributions: a nav-bar icon and a Bucks card, so the board is one
  tap away without opening the Extensions tab (they disappear when the
  extension is disabled).

## Differences from the original built-in screen

- No push streams: the list reloads after each action instead of
  subscribing to the ping stream.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.errands@1.0.1` in `bytarchlabs/buckme-extensions`.
