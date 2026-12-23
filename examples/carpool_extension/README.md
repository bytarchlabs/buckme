# Carpool (extension)

The carpool radar of BuckMe, built as an extension: friends driving
somewhere post their empty seats, friends heading the same way claim one.
Rides expire after 8 hours and travel over the peer network, rendered by
the extension interpreter.

The radar now lives only here — the host app no longer ships a built-in
carpool screen. Install this extension from the Marketplace to get it.

This one is **fully wired**: it reads and writes the real radar through the
host's `social` surface, pins the pickup at the current location and sorts
by distance to pickup through the `location` surface.

## What works

- Offering a ride: from, to, departure (now / 30m / 1h / 2h / flexible),
  seats, note and an optional pickup pin.
- Claiming and releasing seats; cancelling your own ride.
- Hiding other people's rides (locally).
- Sorted by distance to pickup when the host has a GPS fix, otherwise by
  departure time.

## Differences from the original built-in screen

- No push streams: the radar reloads after each action instead of
  subscribing to the ride stream.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.carpool@1.0.0` in `bytarchlabs/buckme-extensions`.
