# Tips (extension)

The AI money tips inbox of BuckMe, built as an extension: the tips written
by your local model, with read state, a daily auto-tip toggle and on-demand
generation, rendered by the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the new `tips` surface: reading,
marking read, deleting, clearing, the auto toggle and generating (which asks
your local model, exactly like the host).

## What works

- The tip list with unread styling and the "N new" badge.
- Generate a tip (disabled until a chat model is ready, with a hint when it
  is not).
- Daily auto-tip toggle.
- Mark read, delete one, clear all.

## Differences from the original built-in screen

- No live listener: the list reloads after each action instead of
  rebuilding from the store.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.tips@1.0.0` in `bytarchlabs/buckme-extensions`.
