# Ask BuckMe (extension)

The AI savings coach of BuckMe, built as an extension: a text chat with
your local BuckMe model about your spending and savings, rendered by the
extension interpreter. The model runs entirely on the phone; nothing you
say leaves it.

The coach now lives only here — the host app no longer ships a built-in
Ask Buck screen. Install this extension from the Marketplace to get it.

This one is **fully wired** for text: questions go through the host's `ai`
surface to the same local model the old screen used, and the conversation
is kept in the extension's own storage (`storage` permission) with a clear
button.

## What works

- Text chat with suggestion chips on the welcome screen.
- Conversation history persisted in the extension's own storage.
- Clear-chat confirmation.

## Differences from the original built-in screen

- **Text only.** Voice input, streaming replies, the blinking cursor, the
  model picker, tool traces and markdown rendering rely on host services
  that are not part of the extension surface yet. Answers arrive as one
  block of plain text.
- No context meter or compaction controls: each question is answered from
  the model's own context, not a growing conversation window.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.ask_buck@1.0.0` in `bytarchlabs/buckme-extensions`.
