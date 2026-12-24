# Receipt Box (extension)

The scanned-receipt archive of BuckMe, built as an extension: search,
open a receipt full-size, split it with friends or delete it, rendered by
the extension interpreter.

The screen still ships in the host for now; the extension is the
experimental port that will replace it once verified on a phone.

This one is **fully wired** through the new `receipts` surface: the archive
and deletes come from the real store, thumbnails and the full-size view are
real images built by the host (`hostReceiptImage`), scanning opens the host
scanner, and splitting creates a real split over the peer data channel.

## What works

- The receipt list with thumbnails, search, pull to refresh.
- Open a receipt (full image and details).
- Delete a receipt.
- Split a receipt with friends.
- Jump to the scanner.

## Differences from the original built-in screen

- The image is rendered by the host, not by the extension.
- No toast overlay: confirmations use the host snack bar.

## Publish

Tag `com.example.receipt_box@1.0.0` in `bytarchlabs/buckme-extensions`.
