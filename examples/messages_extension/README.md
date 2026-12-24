# Messages (extension)

The private message list of BuckMe, built as an extension: your threads
with friends and groups, searchable, rendered by the extension interpreter.

This screen still ships in the host for now (the Friends tab and the Feed
header open it); the extension is the experimental port that will replace
it once verified on a phone.

This one is **fully wired**: threads are read through the host's `chat`
surface, and tapping a thread opens the native chat screen through the
`navigation` surface (`hostOpenChat`), so scrolling, attachments and read
receipts stay exactly as before.

## What works

- The thread list: direct conversations and groups, newest first, with
  unread badges and the latest message preview.
- Search across thread names and message text.
- Opening a thread in the native chat screen.

## Differences from the original built-in screen

- No live push streams: the list reloads when you come back from a chat
  instead of subscribing to incoming messages.
- No "new group" button in this port yet (the host API can create groups,
  the UI is not built).

## Publish

Tag `com.example.messages@1.0.0` in `bytarchlabs/buckme-extensions`.
