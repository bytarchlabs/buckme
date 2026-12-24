# Checking (extension)

The checking account of BuckMe, built as an extension: balance, set
balance, move money to savings, and shortcuts, rendered by the extension
interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the `transactions` and `profile`
surfaces. Setting the balance records a ledger row exactly like the host,
and Buck Yourself moves real money between the two balances.

## What works

- The balance card.
- Set the balance (with the ledger row).
- Buck Yourself (move money to Family Savings).
- Shortcuts to the scanner and the extension list (Transactions lives
  there).

## Differences from the original built-in screen

- No live listener: the balance reloads after each action.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.checking@1.0.0` in `bytarchlabs/buckme-extensions`.
