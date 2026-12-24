# Add spending (extension)

Quick entry for new spending, built as an extension: one item or a bulk
list, each with a category, written straight to the ledger by the
extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired**: each item is written with `hostAddTransaction`
from the host's `transactions` surface, and the native receipt scanner
opens through `hostNavigate`.

## What works

- Single-item and bulk entry with per-item category.
- Removing items in bulk mode.
- Opening the receipt scanner.

## Differences from the original built-in screen

- No toast overlay: confirmations use the host snack bar.
- The category picker is a plain dropdown (same as before).

## Publish

Tag `com.example.add_spending@1.0.0` in `bytarchlabs/buckme-extensions`.
