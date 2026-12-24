# Spending (extension)

The spending tracker of BuckMe, built as an extension: total spending, a
per-category breakdown and your expense list with category filters, plus
quick entry for new spending, rendered by the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired**: the ledger comes from the host's
`transactions` surface and new spending is written back with
`hostAddTransaction`, so balances, round-ups and the no-spend streak stay
consistent. Budgets & recurring is still native and opens through
`hostNavigate`.

## What works

- Total spending, transaction count and the per-category breakdown with bars.
- The expense list with All / category chips.
- Adding spending: item, amount, category.
- Opening Budgets & recurring.

## Differences from the original built-in screen

- No live notifications: the list reloads after an add instead of
  rebuilding from the provider.
- No toast overlay: confirmations use the host snack bar.
- The bulk-entry screen is a separate extension (Add spending).

## Publish

Tag `com.example.spending@1.0.0` in `bytarchlabs/buckme-extensions`.
