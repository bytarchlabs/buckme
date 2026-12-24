# Split receipts (extension)

Splitting bills with friends in BuckMe, built as an extension: create a
split, watch who paid, mark shares settled and see what is still owed,
rendered by the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the `receipts` surface: splits are the
live ones from the split service, and creating, marking paid, deleting and
hiding all go through the real peer data channel.

## What works

- The split list with progress, totals and who has paid.
- New split: pick friends, include or exclude your share, see each share.
- Creator: mark a friend paid, delete the split.
- Participant: mark your own share paid, hide the split.

## Differences from the original built-in screen

- No live stream: the list reloads after each action.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.receipt_split@1.0.0` in `bytarchlabs/buckme-extensions`.
