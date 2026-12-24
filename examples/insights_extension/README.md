# Insights (extension)

The money insights screen of BuckMe, built as an extension: the savings
goal forecast, the savings simulator and the 18-week spending heatmap,
all derived from your ledger by the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired**: the ledger comes from the host's
`transactions` surface and the savings balance/goal from `profile`.

## What works

- The forecast ETA from the last 90 days of savings deposits.
- The simulator sliders (extra per week / per month) with the new ETA.
- The spending heatmap with its legend.

## Differences from the original built-in screen

- The ledger is read as the newest 100 rows, so the 90-day average and the
  heatmap cover that window rather than the full history.
- No emoji in the copy (the interpreter renders text only).

## Publish

Tag `com.example.insights@1.0.0` in `bytarchlabs/buckme-extensions`.
