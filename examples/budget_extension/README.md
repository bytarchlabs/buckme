# Budget (extension)

Budgets and recurring expenses for BuckMe, built as an extension: monthly
category limits with progress bars, and recurring bills with due dates you
mark paid or remove, rendered by the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired**: caps, recurring items and this month's spending
come from the host's `transactions` surface, and marking a bill paid writes
the ledger row and takes it from checking exactly like the app did.

## What works

- Monthly limits per category (tap the pencil; 0 clears a limit).
- Progress bars and an over-budget warning.
- Recurring expenses: add, mark paid (moves the due date one interval
  forward), remove.

## Differences from the original built-in screen

- No live notifications: the screen reloads after each action instead of
  rebuilding from the provider.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.budget@1.0.0` in `bytarchlabs/buckme-extensions`.
