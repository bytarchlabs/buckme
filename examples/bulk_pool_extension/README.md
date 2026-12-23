# Bulk pools (extension)

The bulk-buy pooling board of BuckMe, built as an extension: friends go in
together on a bulk order until the target quantity is reached, then the
creator marks it ordered. Pools travel over the peer network and expire
after at most 48 hours, rendered by the extension interpreter.

The board now lives only here — the host app no longer ships a built-in
bulk pool screen. Install this extension from the Marketplace to get it.

This one is **fully wired**: it reads and writes the real pools through the
host's `social` surface. A pool started here is broadcast to friends
exactly like any other pool.

## What works

- Starting a pool: item, store, bulk unit price, normal price, target
  quantity, deadline (6/12/24/48h) and note.
- Joining with a share (and changing it), leaving, marking ordered,
  removing your own pool; hiding other people's (locally).
- Progress bar, per-member shares and savings vs the solo price.

## Differences from the original built-in screen

- No push streams: the list reloads after each action instead of
  subscribing to the pool stream.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.bulk-pool@1.0.0` in `bytarchlabs/buckme-extensions`.
