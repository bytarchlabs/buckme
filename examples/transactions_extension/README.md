# Transactions (extension)

The transaction ledger of BuckMe, built as an extension: every spend and
income row with its category and date, plus quick entry for a new
transaction, rendered by the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired**: rows come from the host's `transactions`
surface and new rows are written back with `hostAddTransaction`, so they
feed the no-spend streak, the feed and the balances exactly like the app's
own entries.

## What works

- The ledger list (up to 100 newest rows) with category-aware subtitles.
- Adding a transaction: title, amount, category, spend/received toggle.
  The sign decides income vs spend, so a spend cannot be recorded as
  income by mistake.
- Round-ups and balances are handled by the host, as always.

## Differences from the original built-in screen

- No live notifications: the list reloads after an add instead of
  rebuilding from the provider.
- No per-row detail sheet (the original had none either).
- The add dialog lives here instead of the host's quick-add sheet.

## Publish

Tag `com.example.transactions@1.0.0` in `bytarchlabs/buckme-extensions`.
