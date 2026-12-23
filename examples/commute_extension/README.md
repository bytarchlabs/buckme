# Commute cost (extension)

The commute cost tracker of BuckMe, built as an extension: log each trip's
time and cost, then see what the daily grind really costs per trip and per
week, rendered by the extension interpreter.

The tracker now lives only here — the host app no longer ships a built-in
commute screen. Install this extension from the Marketplace to get it.

This one is **fully wired**: it reads and writes the real commute store
through the host's `transactions` surface, and each logged trip cost is
written as a normal expense transaction exactly like the app did, so the
ledger and the no-spend streak stay consistent.

## What works

- Logging a trip: from, to, minutes, cost (the cost lands in the ledger).
- The summary card: trips, total money, total time, per-trip and per-week
  estimates.
- The saved trips list, sorted by how often the trip is taken, with
  delete (totals recompute).

## Differences from the original built-in screen

- No live change notifications: the summary reloads after each action.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.commute@1.0.0` in `bytarchlabs/buckme-extensions`.
