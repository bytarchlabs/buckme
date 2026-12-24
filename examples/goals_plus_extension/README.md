# Goals & Challenges (extension)

The Goals+ home of BuckMe, built as an extension: saving streak, round-up
savings, challenges, wishlist and family pledges, rendered by the extension
interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the `transactions` surface, including
pledge contributions, which move money into Family Savings exactly like the
host.

## What works

- Streak and all-time saved summary.
- Round-ups: toggle, 50¢/$1 step, sweep the pot into savings.
- Challenges: start (52-week / no-spend / custom), see progress, delete.
- Wishlist: add, toggle bought, delete.
- Family pledges: add, record a contribution, delete.

## Differences from the original built-in screen

- No goal photo: picking and storing an image file is not available to
  extensions.
- No live listener: the screen reloads after each action instead of
  rebuilding from the provider.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.goals_plus@1.0.0` in `bytarchlabs/buckme-extensions`.
