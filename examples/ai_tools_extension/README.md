# AI Tools (extension)

AI extras built as a BuckMe extension: three cards — Savings coach, Budget
Snap, smart receipt parsing — with the same layout and colors as the rest of
the app, rendered by the extension interpreter.

The AI Tools UI now lives only here — the host app no longer ships a built-in
AI Tools screen. Install this extension from the Marketplace to get it.

The coach and the receipt parse are **real**: they call `hostAiChat`, which
runs the prompt through the user's selected local chat model. This is the
first extension to use the `ai` permission.

## What works

- All three cards render with the app's layout and theme colors.
- **Get this week's tip** asks the local model for a weekly savings tip and
  posts it as a notification.
- **Snap a price** uses a sample price tag (the camera is not reachable
  from the sandbox) and asks the model for a savings plan.
- **Parse a receipt** uses sample OCR text and asks the model to return
  structured fields (merchant, total, category, line items); the raw text
  is expandable.

## What does not

- No camera or gallery: the sandbox has no ImagePicker, so sample text
  stands in for the photo.
- "Add as expense" is disabled: writing transactions needs the
  `transactions` permission, which this build does not request.
- The model answers with the data it is given in the prompt; it does not
  read your real transactions.

## Publish

Tag `com.example.aitools@1.0.0` in `bytarchlabs/buckme-extensions`.
