# Help requests (extension)

Asking the circle for help in BuckMe, built as an extension: post a request
(a ride, a borrowed item, a hand or a recommendation), offer to help with
someone else's, mark it done or reopen it, rendered by the extension
interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the new `help` surface: requests are
the live ones from the peer help system, and everything you do goes back
over the peer network exactly like the host.

## What works

- The request list with kind, status and who offered.
- Post a request of each kind.
- Offer to help, mark done, reopen, delete or hide.

## Differences from the original built-in screen

- No live stream: the list reloads after each action.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.help@1.0.0` in `bytarchlabs/buckme-extensions`.
