# Sou-sou (extension)

The sou-sou tracker of BuckMe, built as an extension: rotating savings
clubs where each member contributes the same amount every round and one
member takes the whole pot in turn, rendered by the extension interpreter.

The tracker now lives only here — the host app no longer ships a built-in
sou-sou screen. Install this extension from the Marketplace to get it.

This one is **fully wired**: it reads and writes the same sou-sou store the
old screen used, through the host's `transactions` surface. Clubs created
before the switch show up here unchanged.

## What works

- Creating a sou-sou: name, amount each member pays, how often (weekly /
  every 2 weeks / monthly), members typed in or picked from friends.
- The round sheet: mark members paid (individually, all, or clear), record
  the pot payout for the next recipient, close/reopen, delete.
- Payout history, cycle and round numbers, due labels.

## Differences from the original built-in screen

- No live change notifications: the list reloads after each action instead
  of listening to the store.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.sou_sou@1.0.0` in `bytarchlabs/buckme-extensions`.
