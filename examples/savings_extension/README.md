# Family Savings (extension)

Family Savings in BuckMe, built as an extension: the locked balance
against your goal, setting the goal or balance, and moving money in from
checking, rendered by the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the `transactions` and `profile`
surfaces, including the ledger rows, the streak and the milestone
notifications the host triggers when savings grow.

## What works

- The balance card with goal progress.
- Set Goal and Set Balance.
- Buck Yourself (move money in from checking).
- A shortcut to the extension list (Transactions lives there).

## Differences from the original built-in screen

- No live listener: the numbers reload after each action.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.savings@1.0.0` in `bytarchlabs/buckme-extensions`.
