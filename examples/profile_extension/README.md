# Profile (extension)

The profile tab of BuckMe, built as an extension: avatar, stats, your bucks
strip and a grid of your own moments, rendered by the extension interpreter.

The tab still ships in the host for now; the extension is the experimental
port that will replace it once verified on a phone.

This one is **fully wired**: identity and balances come from the `profile`
surface (editing your handle and status writes back and re-publishes
presence), moments from `feed`, the friend count from `chat`, and the
friends/safety/settings screens open through `navigation`.

## What works

- Name, handle, status and the moments/friends stats.
- The Bucks strip (checking, savings, goal).
- Your moments grid with photo tiles (through the native image bridge),
  opening the same viewers as before.
- Editing your username and availability status.
- Showing your invite link.

## Differences from the original built-in screen

- No system share sheet for the profile link (not on the extension
  surface); the invite link is shown as selectable text.
- No live push streams: the screen reloads after each action.
- No "New post" composer button yet (the post composer is not on the
  extension surface).

## Publish

Tag `com.example.profile@1.0.0` in `bytarchlabs/buckme-extensions`.
