# Weather extension (example)

A real extension: fetches a 7-day forecast for Belize City from Open-Meteo
(a keyless, real weather API) and renders it with real Flutter widgets,
including a simple weekly bar chart built from `Container` heights (there is
no `fl_chart` bridge, so a chart is drawn with plain widgets).

## What it demonstrates

- A `StatefulWidget` with `setState`, async loading and error states.
- The `network` permission and `hostFetch` against a real API.
- `hostJsonDecode` for the response.
- The manifest, packaging and publishing flow.

## Build and publish

```bash
dart run tool/extension_cli.dart validate examples/weather_extension
dart run tool/extension_cli.dart package examples/weather_extension
# then attach build/extensions/com.example.weather@1.0.0/ as the assets of
# a GitHub release tagged com.example.weather@1.0.0 in a public repo.
```

## Install

Settings → Extensions → Marketplace → add the repo → Install. Or
Settings → Extensions → Install and pick `manifest.json` plus the two
`lib/*.dart` files.
