# Bus Reminders (extension)

The scheduled bus reminders of BuckMe, built as an extension: inspect
every upcoming departure reminder, open its details and cancel one or all
of them, rendered by the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the new `reminders` surface: the list
comes from the real reminder store and cancelling really cancels the
scheduled notification.

## What works

- The reminder list with stop, distance, departure and notify times.
- Details sheet.
- Cancel one, cancel all, pull to refresh.

## Differences from the original built-in screen

- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.reminders@1.0.0` in `bytarchlabs/buckme-extensions`.
