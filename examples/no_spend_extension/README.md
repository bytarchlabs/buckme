# No-spend (extension)

The no-spend streak screen of BuckMe, built as an extension: streaks
counted from the ledger, a two-week streak calendar and the spend zones
that nudge the user when they walk into a place where they overspend,
rendered by the extension interpreter.

The screen now lives only here — the host app no longer ships a built-in
no-spend screen. Install this extension from the Marketplace to get it.

This one is **fully wired**: streaks and zones are read and written through
the host's `transactions` surface; the current position and zone distances
come through the `location` surface. The zone warning notifications
themselves stay with the host service.

## What works

- The streak card, best streak, no-spend days this month and spent today.
- The 14-day streak calendar (no-spend / spent / before ledger).
- Adding a spend zone at the current location with a warning radius;
  removing zones.
- The spend-zone warnings on/off toggle.

## Differences from the original built-in screen

- No live GPS stream: the position and distances refresh when the screen
  reloads (after each action).
- Zone notifications are raised by the host service as before; the
  extension manages the zones and the toggle.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.no-spend@1.0.0` in `bytarchlabs/buckme-extensions`.
