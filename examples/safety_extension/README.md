# Safety check-in (extension)

The safety timer of BuckMe, built as an extension: arm a timer before
heading out, pick trusted friends, confirm you are safe, rendered by the
extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the new `safety` surface: arming,
confirming and clearing all go through the real check-in system, so an
expired timer still alerts the chosen friends on their own phones over the
peer network.

## What works

- Armed timers with the time left and who would be alerted.
- Start a timer: minutes, note, trusted friends.
- "I'm safe" confirmation.
- Earlier check-ins (safe or expired) with dismiss.

## Differences from the original built-in screen

- No live stream or ticking clock: the list reloads after each action.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.safety@1.0.0` in `bytarchlabs/buckme-extensions`.
