# Extension architecture

## The constraint that shaped everything

A Flutter release app is AOT-compiled to native ARM machine code. There is
no Dart VM in the shipped app, so a downloaded `.dart` file, `.dill` or
compiled library cannot be executed at runtime. `Isolate.spawnUri` does not
work in release mode, and there is no supported dynamic-loading path for
Dart code in an AOT build.

Given that, there are three realistic designs for an extension system:

1. **Embedded interpreter** — ship a Dart interpreter in the app and run
   extension source through it. The extension's UI is built from the same
   Flutter widgets the host uses, via a bridge.
2. **Server-driven UI** — the extension declares UI as JSON and the host
   renders it with its own widget set. No extension code runs at all.
3. **Standalone extension apps** — each extension is a full Flutter app
   installed separately and launched via intents. Full pub.dev and native
   plugin access, but a separate install, icon and process.

BuckMe uses **option 1**: `tom_d4rt_flutter`, a Dart interpreter with a
generated Flutter Material bridge. The interpreter is itself AOT-compiled
into the host, so it runs in release builds; the extension's source is data
to it.

## What the interpreter model gives and costs

Given:

- Real Dart source at runtime (a bundle of `.dart` files plus a manifest).
- Real Flutter widgets: `StatefulWidget`, `setState`, `ListView`,
  `TextField`, animations, `Theme.of(context)` — the Material bridge
  surface, rendered natively by the host.
- No second app to install. The extension is a screen inside BuckMe.

Costs (documented, not hidden):

- **No arbitrary pub.dev packages.** Only the bridged API surface (Flutter
  Material) and the host API below. A package like `fl_chart` or
  `geolocator` cannot be imported; an extension that needs one is not
  supportable in this model.
- **No native plugins.** Nothing can be loaded into the host process after
  compilation.
- **No `dart:io`, sockets, processes or isolates.** The interpreter's own
  sandbox denies these by default; network and storage go through the host
  API.
- **Performance.** Interpreted code allocates far more per unit of work
  than compiled Dart; tight loops can trigger stop-the-world GC pauses.
  Extensions should keep per-frame work bounded.
- **Icon tree-shaking.** Because widgets are built dynamically, the AOT
  compiler cannot prove which `IconData` constants are used, so the app
  builds with `--no-tree-shake-icons` (a size cost, paid once).

## Security model

Two rings, both enforced in the host:

1. **The interpreter's sandbox.** By default, interpreted code has no
   filesystem access, no network, no process execution, no isolates. A
   script that tries `dart:io` gets a runtime error, not host data.
2. **The host API's permission checks.** The only host functionality an
   extension can reach is the documented host API
   (`package:ext_api/ext_api.dart`, or a bundled copy of the stub it imports
   relatively). At load time the host replaces the stub with a generated
   wrapper whose functions call one stateless native dispatcher
   (`buckmeHostCall`) with the extension id. The dispatcher looks up that
   extension's own host API instance, and every call checks the extension's
   granted permissions first. The extension never receives a host object it
   could walk, and because the dispatcher is stateless and routed by id, one
   extension's calls can never reach another extension's grants. Bundles
   that try to import the dispatcher library directly are rejected at load.
   Each build also gets fresh interpreter module environments, so interpreted
   state does not carry between extensions.

Permissions (`lib/extensions/permissions.dart`): `network`, `notifications`,
`storage`, `profile`, `transactions`, `navigation`, `ai`, `social`, `feed`,
`chat`, `location`. Declared in the manifest, shown at install, revocable
per permission in the extension details sheet. A revoked permission is
removed from the effective grants (persisted separately from the manifest),
and the next host-API call fails with `ExtensionPermissionException`.

Contributions (`lib/extensions/manifest.dart`): an extension may declare
named-slot entries (`nav.item`, `bucks.card`, `feed.appBarAction`,
`profile.action`) that the shell renders while it is installed and enabled.
The manifest is data, so the host resolves icon names through the bridged
allowlist (`lib/extensions/icon_names.dart`) and `ExtensionManager.revision`
notifies the shell to rebuild when the installed set changes.

What extensions can never reach: the app's private keys, the peer identity,
tokens, the raw SQLite database, other extensions' storage. Extension
storage is namespaced under the extension id inside shared_preferences.

## Install validation

A bundle is a set of source files plus a manifest. At install, the host
requires:

- A valid manifest (id, version, entrypoint path, API version, known
  permissions).
- The entrypoint named in the manifest exists.

A release whose tag disagrees with its manifest id/version is not listed in
the marketplace at all. Extensions are trusted source code: the user chooses
which repos and bundles to install, and the permission grants still apply
after install.

## Data flow

```
extension bundle (manifest.json + .dart files)
        │ install: validate manifest and entrypoint
        ▼
ExtensionManager (shared_preferences: manifest, sources, enabled, revocations)
        │ open: resolve relative imports, substitute host API wrapper
        ▼
ExtensionRuntime (SourceFlutterD4rt: Material bridge + native dispatcher)
        │ build(BuildContext) → Widget
        ▼
ExtensionScreen (hosts the widget; errors become an error card, never a crash)
```

## Marketplace

Extensions are published as GitHub Releases in public repos. A release is
tagged `<id>@<version>`, carries `manifest.json` and the sources as release
assets (asset names encode `/` as `__`), and the marketplace lists releases
from repos the user has added. No server of ours is involved, and nothing is
hardcoded: the user chooses which repos to trust.

Users can add a repo as `owner/name` or as a GitHub link
(`https://github.com/owner/name`), or open a `buckme://extension` deep link
(`?repo=owner/name`, `?url=<repo link>`, or `/owner/name`, with an optional
`&id=<extension-id>`). The marketplace adds the repo, fetches its listings,
and offers to install the single matching extension.

## Developer workflow

```
my_extension/
  manifest.json
  lib/main.dart        # Widget build(BuildContext context) { ... }
  lib/ext_api.dart     # the host API stub (analyzable, never runs)
```

```bash
dart run tool/extension_cli.dart validate my_extension
dart run tool/extension_cli.dart package my_extension
# attach build/extensions/<id>@<version>/ as the assets of a GitHub release
```

The packager runs the same structural checks the host applies at install
time, so a bundle that packages cleanly installs cleanly.

## Known limitations (summary)

- Only bridged APIs; no arbitrary pub.dev packages.
- No native plugins, no `dart:io`, no isolates.
- Interpreted performance is materially slower than compiled Dart.
- The Material bridge is generated against a specific Flutter version
  (3.47.x); a Flutter upgrade that changes bridged APIs requires
  regenerating the bridge surface.
- The interpreter is a third-party package (`tom_d4rt_flutter`) with a
  single-digit number of pub.dev likes; if it is abandoned, the extension
  system's runtime needs a replacement or a freeze on the Flutter version.
