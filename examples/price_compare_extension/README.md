# Price compare (extension)

The crowdsourced price book of BuckMe, built as an extension: what you and
your friends paid for everyday items, grouped by item with the latest price
per store, cheapest first. Prices travel over the peer network, rendered by
the extension interpreter.

The price book now lives only here — the host app no longer ships a
built-in price compare screen. Install this extension from the Marketplace
to get it.

This one is **fully wired**: it reads and writes the real price book
through the host's `social` surface. A price recorded here is broadcast to
friends exactly like any other price.

## What works

- Recording a price: item, store, price, pack size, note.
- Search across item and store.
- Grouping by item, latest price per store wins, cheapest first with the
  "Best" badge and the saving label.
- Removing your own prices; hiding other people's (locally).

## Differences from the original built-in screen

- No push streams: the book reloads after each action instead of
  subscribing to the price stream.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.price-compare@1.0.0` in `bytarchlabs/buckme-extensions`.
