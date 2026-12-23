# BuckMe Extensions

Extensions are small Dart programs that run **inside** BuckMe with the
permissions you approve. They build real Flutter widgets, can call a small
permission-gated host API, and are distributed as plain source bundles.

## How it works (and the one big limitation)

BuckMe is AOT-compiled: there is no Dart VM in the shipped app, so a
downloaded `.dart` file or compiled library cannot be executed the way a
script runs in a browser. Extensions therefore run on an **embedded Dart
interpreter** (`tom_d4rt_flutter`) that ships inside the app.

What that gives you:

- Real Dart source executed at runtime, with a full Flutter Material
  bridge: `Scaffold`, `Column`, `ElevatedButton`, `TextField`, `StatefulWidget`,
  `ListView`, `AnimatedContainer`, `Theme.of(context)`, and so on. The
  result is a genuine `Widget` rendered by BuckMe.
- Async/await, `Future`, `Timer`, `dart:math`, `dart:convert`.
- No second app to install, no APK, no Android package visibility dance.

What it does **not** give you:

- **No arbitrary pub.dev packages.** An extension can use the Flutter
  Material surface (bridged) and the host API below. A package like
  `fl_chart` or `geolocator` is not bridged, so it cannot be imported.
- **No native plugins.** There is no way to load a native plugin into the
  running host process.
- **No `dart:io`, no sockets, no isolates, no filesystem.** Network access
  goes through the host's `hostFetch` (https GET only), and storage goes
  through `hostStorage*`.
- **Performance.** Interpreted code is slower than compiled Dart; keep
  per-frame loops bounded (no tight `while` loops in `build`).

## The host API

Extensions import the API from `package:ext_api/ext_api.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:ext_api/ext_api.dart';

Widget build(BuildContext context) {
  return Text('Hello, $hostUserName');
}
```

The weather example keeps a local copy of the same contract at
`lib/ext_api.dart` so it analyzes standalone and imports it relatively
(`import 'ext_api.dart';`). Both forms work at runtime: when loading, the
host replaces the stub with a generated wrapper bound to that extension's
id, and the stub's throwing bodies never run. Relative imports resolve
against the importing file's folder (`lib/main.dart` + `ext_api.dart` ->
`lib/ext_api.dart`); absolute paths and `..` are rejected.

| Function | Permission | What it does |
| --- | --- | --- |
| `hostStorageSet(key, value)` / `hostStorageGet(key)` | `storage` | Per-extension key-value store, namespaced under the extension id |
| `hostFetch(url)` | `network` | HTTPS GET, returns the body as a string (capped at 200 KB) |
| `hostNotify({title, body})` | `notifications` | Shows a local notification |
| `hostUserName`, `hostUserHandle`, `hostCheckingBalance`, `hostSavingsBalance` | `profile` | Read-only profile fields |
| `hostRecentTransactions({limit})` | `transactions` | The newest transactions (max 100) |
| `hostLog(message)` | — | Writes to the extension's own log |
| `hostJsonEncode(value)` / `hostJsonDecode(source)` | — | JSON helpers |

Every call checks the extension's granted permissions. A call without its
permission throws `ExtensionPermissionException`, which the host logs.

## The manifest

`manifest.json` at the root of the bundle:

```json
{
  "id": "com.example.weather",
  "name": "Weather",
  "version": "1.0.0",
  "description": "Weather forecasts and charts.",
  "publisher": "Example Developer",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["network"]
}
```

Validation (both at package time and at install time):

- `id`: reverse-domain, lowercase (`com.example.weather`), unique per install.
- `version`: `major.minor.patch`.
- `entrypoint`: relative path inside the bundle, no `..`, no leading `/`.
- `extensionApiVersion`: must equal the host's (currently `1`).
- `permissions`: only names from the table above; an unknown name is an
  error, never silently ignored.

## Building and publishing

From the repo root:

```bash
dart run tool/extension_cli.dart validate examples/weather_extension
dart run tool/extension_cli.dart package examples/weather_extension
```

`package` writes `build/extensions/<id>@<version>/` containing
`manifest.json` and the source files with `/` encoded as `__` in the asset
names. Attach that folder as the assets of a GitHub release tagged
`<id>@<version>` (for example `com.example.weather@1.0.0`) in a public repo.

Users add that repo in **Settings → Extensions → Marketplace** and install
from the listing. The host validates the manifest and entrypoint, and refuses
any release whose tag disagrees with its manifest.

Pasting the full repo link (`https://github.com/owner/name`) works anywhere
`owner/name` is accepted — in the marketplace's add-repo dialog and in
**Settings → Extensions → Install from link**.

## Installing from a link

**Settings → Extensions** has an **Install from link** action that accepts a
GitHub repo link or a `buckme://extension` deep link:

```
https://github.com/bytarchlabs/buckme-extensions
buckme://extension?repo=bytarchlabs/buckme-extensions
buckme://extension?url=https://github.com/bytarchlabs/buckme-extensions
buckme://extension/bytarchlabs/buckme-extensions
```

If the repo publishes one extension, the marketplace offers to install it
(a confirmation shows the version, publisher and permissions). If it
publishes several, add `&id=<extension-id>` to pick one; otherwise the list
is shown and you choose. The `buckme://extension` link is also registered as
an Android intent, so tapping it from a browser, chat or `adb` opens the
marketplace directly.

```bash
adb shell am start -a android.intent.action.VIEW \
  -d "buckme://extension?repo=bytarchlabs/buckme-extensions"
```

## Installing from files (no marketplace)

**Settings → Extensions → Install** lets you pick `manifest.json` and the
`.dart` files together. Same manifest and entrypoint validation applies.
