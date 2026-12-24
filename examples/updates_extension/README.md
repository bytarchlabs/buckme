# Software updates (extension)

The in-app updater of BuckMe, built as an extension: installed version,
the latest public release with its notes, and download & install, rendered
by the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the new `updates` surface: the version
and latest release come from the real updater, and install hands the
downloaded APK to Android's installer exactly like the host.

## What works

- Installed version and the latest release.
- "You are up to date" when there is nothing newer.
- Download & install, including the "install unknown apps" detour.

## Differences from the original built-in screen

- No download percentage: the host call returns when the download is done.
- No "view all releases" link (opening a URL is not part of the surface).
- No toast overlay: hints use the host snack bar.

## Publish

Tag `com.example.updates@1.0.0` in `bytarchlabs/buckme-extensions`.
