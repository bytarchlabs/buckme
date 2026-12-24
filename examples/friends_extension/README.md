# Friends (extension)

The friends tab of BuckMe, built as an extension: your friend code, nearby
people on the same network, live presence and your friend list, rendered by
the extension interpreter.

The tab still ships in the host for now; the extension is the experimental
port that will replace it once verified on a phone.

This one is **fully wired**: friends, identity, presence and nearby peers
come from the host's `chat` surface; adding, nudging and removing friends
write to the real peer network, and a friend's chat opens the native chat
screen through the `navigation` surface.

## What works

- Your friend code and invite link (selectable text).
- Adding a friend by code, or from the nearby-on-Wi-Fi list.
- Live presence per friend: online dot, availability, activity, battery,
  no-spend streak.
- Messaging, nudging and removing friends.

## Differences from the original built-in screen

- No QR code and no system share sheet (not on the extension surface); the
  invite is shown as selectable text instead.
- No push streams: the screen reloads after each action instead of
  subscribing to the friend/status streams.

## Publish

Tag `com.example.friends@1.0.0` in `bytarchlabs/buckme-extensions`.
