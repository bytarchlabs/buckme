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
| `hostLog(message)` | â€” | Writes to the extension's own log |
| `hostJsonEncode(value)` / `hostJsonDecode(source)` | â€” | JSON helpers |
| `hostAiChat(prompt)` | `ai` | One-shot prompt through the user's local chat model (BuckMe's own system prompt) |
| `hostAiChatRaw(prompt, {system, maxTokens, temperature})` | `ai` | Raw one-shot on the selected local chat model: `system` is sent verbatim (empty = none), no tools, isolated from the AI Chat session |
| `hostAiModels()` | `ai` | The on-device Cactus models (`needle3`, `mirage`, `whistle`) with `ready` / `state` |
| `hostAiComplete(prompt, {system, toolsJson, maxTokens})` | `ai` | Raw Cactus Needle 3 completion — no BuckMe prompt, engine output returned as-is |
| `hostAiDescribeImage(imageBase64)` | `ai` | Raw Cactus Mirage run over a base64 PNG/JPEG |
| `hostAiTranscribe(wavBase64, {language})` | `ai` | Raw Cactus Whistle transcription of a 16 kHz mono WAV |
| `hostCommunityPosts()` / `hostCommunityEvents()` | `social` | The community board (posts and events) |
| `hostPostCommunityPost(text, {announcement})` | `social` | Posts on the community board (broadcast to friends) |
| `hostPostCommunityEvent({title, startAt, place, note})` | `social` | Posts a community event |
| `hostRemoveCommunityPost(id)` / `hostRemoveCommunityEvent(id)` | `social` | Removes your own post/event, hides someone else's |
| `hostFeedMoments()` / `hostPosts()` / `hostStories()` | `feed` | The public feed, posts and stories |
| `hostPublishPost(text, {photo})` / `hostDeletePost(id)` | `feed` | Publishes/deletes a public post |
| `hostPublishStory({placeName, address, lat, lng, caption, photo})` | `feed` | Publishes a story at a place |
| `hostDeleteStory(id)` | `feed` | Deletes a story |
| `hostFriends()` / `hostConversations()` / `hostMessages(peerId)` / `hostGroups()` | `chat` | Reads the friend list, threads and groups |
| `hostSendMessage(peerId, text)` / `hostSendGroupMessage(groupId, text)` | `chat` | Sends a message as the user |
| `hostAddFriend(peerId, {name})` / `hostRemoveFriend(peerId)` / `hostNudge(peerId)` | `chat` | Manages friends |
| `hostCreateGroup(name, {members, description})` / `hostLeaveGroup(groupId)` | `chat` | Manages groups |
| `hostNearbyFriends()` | `location` | Friends seen nearby in the last 30s |
| `hostLocationSnapshot()` | `location` | The last known position (`{lat, lng}` or null) |
| `hostDistanceMeters({fromLat, fromLng, toLat, toLng})` | `location` | Great-circle distance in metres |
| `hostMapView(lat, lng, {zoom, markers, showUser})` | `location` | The app's own map widget (OSM tiles + offline cache); `markers` is a list of `{lat, lng, label?, color?}`, `showUser` draws the live location blip |
| `hostOpenInMaps(lat, lng, {label})` | `navigation` | Hands a point to the phone's maps app |
| `hostClipboardGet()` / `hostClipboardSet(text)` | â€” | Read/write the system clipboard as plain text |
| `hostVibrate(durationMs)` | â€” | Short vibration burst (50–2000 ms); returns false with no vibrator |
| `hostShareText(text, {subject})` | â€” | Opens the system share sheet with plain text |
| `hostBatteryState()` | â€” | Battery level and charging/full/discharging flags |
| `hostConnectivity()` | â€” | Active network kinds (`wifi`, `mobile`, ...) |
| `hostAppInfo()` | â€” | App name, package name, version and build number |
| `hostOpenExternalUrl(url)` | `navigation` | Opens an https link in the browser |
| `hostInstallExtension(source)` | `network` | Offers to install another extension from an https manifest/catalog URL, a repo link or a `buckme://extension` link — the user confirms the permissions in the marketplace |
| `hostErrands()` / `hostPostErrand({title, place, reward, note, lat, lng})` | `social` | The errand ping list and posting |
| `hostAcceptErrand(id)` / `hostCompleteErrand(id)` / `hostReopenErrand(id)` | `social` | Takes, finishes and releases pings |
| `hostRemoveErrand(id)` | `social` | Removes your ping, hides someone else's |
| `hostCarpools()` / `hostOfferRide({fromLabel, toLabel, â€¦})` | `social` | The ride radar and offering seats |
| `hostClaimSeat(id)` / `hostReleaseSeat(id)` / `hostRemoveCarpool(id)` | `social` | Claims, releases and removes rides |
| `hostPools()` / `hostCreatePool({title, unitPrice, targetQty, â€¦})` | `social` | The bulk-buy pools and starting one |
| `hostJoinPool(id, qty)` / `hostLeavePool(id)` / `hostClosePool(id)` / `hostRemovePool(id)` | `social` | Joins, leaves, closes and removes pools |
| `hostPrices()` / `hostSharePrice({item, store, price, â€¦})` / `hostRemovePrice(id)` | `social` | The price book |
| `hostSouSous()` / `hostCreateSouSou({name, amount, members, period})` | `transactions` | The sou-sou tracker |
| `hostSetSouSouMemberPaid(id, memberId, paid)` / `hostMarkSouSouAllPaid(id)` | `transactions` | Marks members paid for the round |
| `hostRecordSouSouPayout(id)` | `transactions` | Records the pot hand-out for the next recipient |
| `hostSetSouSouArchived(id, archived)` / `hostDeleteSouSou(id)` | `transactions` | Closes/reopens and deletes a sou-sou |
| `hostNoSpendStats()` / `hostSpendZones()` / `hostAddSpendZone({name, lat, lng, radius, note})` / `hostRemoveSpendZone(id)` | `transactions` | No-spend streaks and spend zones |
| `hostSpendZoneAlerts` / `hostSetSpendZoneAlerts(on)` | `transactions` | The spend-zone warning toggle |
| `hostCommute()` / `hostLogCommuteTrip({from, to, minutes, cost})` / `hostRemoveCommuteTrip(id)` | `transactions` | The commute cost tracker |
| `hostBudgets` / `hostSetBudget(category, limit)` | `transactions` | Monthly category caps |
| `hostRecurring()` / `hostAddRecurring({title, amount, category, intervalDays})` | `transactions` | Recurring expenses |
| `hostPayRecurring(id)` / `hostRemoveRecurring(id)` | `transactions` | Pays (ledger + checking) or removes one |
| `hostChallenges()` / `hostAddChallenge({title, target, kind})` / `hostRemoveChallenge(id)` | `transactions` | Saving challenges |
| `hostWishlist()` / `hostAddWish({title, price, note})` / `hostToggleWishBought(id)` / `hostRemoveWish(id)` | `transactions` | The wishlist |
| `hostPledges()` / `hostAddPledge({name, pledged})` / `hostGivePledge(id, amount)` / `hostRemovePledge(id)` | `transactions` | Family pledges (contributions go to savings) |
| `hostRoundUp()` / `hostSetRoundUpEnabled(on)` / `hostSetRoundUpStep(step)` / `hostSweepRoundUpPot()` | `transactions` | Round-up savings |
| `hostSavingsProgress()` | `transactions` | The streak in days and the all-time saved total |
| `hostSetCheckingBalance(value, {title})` / `hostSetSavingsBalance(value, {title})` | `transactions` | Sets a balance (records a ledger row) |
| `hostSetSavingsGoal(value)` | `transactions` | Sets the Family Savings goal |
| `hostBuckYourself(amount)` | `transactions` | Moves money from checking into savings |
| `hostTips()` / `hostTipsAutoEnabled` / `hostSetTipsAuto(on)` | `tips` | The AI tip inbox and its daily toggle |
| `hostMarkTipRead(id)` / `hostRemoveTip(id)` / `hostClearTips()` | `tips` | Manages tips |
| `hostGenerateTip()` / `hostTipsModelReady` | `tips` | Asks the local model for a tip |
| `hostReceipts()` / `hostRemoveReceipt(id)` / `hostClearReceipts()` | `receipts` | The scanned-receipt archive |
| `hostReceiptImage(path, {width, height})` | `receipts` | A receipt image as a widget (the host builds it) |
| `hostSplitFriends()` | `receipts` | Friends you can split with |
| `hostReceiptSplits()` / `hostCreateReceiptSplit({merchant, total, â€¦})` | `receipts` | Receipt splits over the peer channel |
| `hostMarkReceiptSplitPaid(id, sharePeerId, paid)` / `hostRemoveReceiptSplit(id)` / `hostDismissReceiptSplit(id)` | `receipts` | Marks, deletes and hides splits |
| `hostHelpRequests()` / `hostPostHelpRequest({title, kind, detail})` | `help` | Help requests and asking for help |
| `hostOfferHelp(id)` / `hostCompleteHelp(id)` / `hostReopenHelp(id)` / `hostRemoveHelp(id)` | `help` | Answers and manages them |
| `hostSafetyCheckIns()` / `hostArmSafety({minutes, contactPeerIds, note})` | `safety` | Safety timers |
| `hostConfirmSafety(id)` / `hostClearSafety(id)` | `safety` | Confirms you are safe or clears one |
| `hostBusReminders()` / `hostCancelBusReminder(id)` / `hostCancelAllBusReminders()` | `reminders` | The scheduled bus reminders |
| `hostInstalledVersion()` / `hostLatestUpdate()` | `updates` | The installed and latest release |
| `hostDownloadUpdate()` / `hostInstallUpdate(path)` | `updates` | Downloads and installs an update |
| `hostCanInstallUpdate()` / `hostOpenUpdateSettings()` | `updates` | The "install unknown apps" detour |
| `hostPoster(url, {width, height, radius})` | `network` | A network poster as a widget (https only, with loading and error states) |
| `hostOpenUrl(url)` | `navigation` | Opens a `buckme://` deep link inside the app (never a browser) |

Every call checks the extension's granted permissions. A call without its
permission throws `ExtensionPermissionException`, which the host logs.

Deep links with `hostOpenUrl` stay inside BuckMe; http(s) links are rejected
and no browser is ever opened. Useful links:

- `buckme://media?extension=<extension-id>&provider=<provider-id>&url=<title-url>`
  opens that title in the extension's native media center. Optional
  `name`, `poster`, `type`, `score` prefill the card, and `play=1` starts the
  first playable entry. The title page's share button copies this link.
- `buckme://extension?repo=owner/name[&id=extension-id]` opens the
  marketplace for an extension install.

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

## Contributing to the app's own UI

An extension can also place itself in the app's shell, so users do not need
to open the Extensions tab first. This is opt-in: an extension without a
`contributes` block behaves exactly as before.

```json
{
  "contributes": {
    "items": [
      {"slot": "nav.item", "label": "Errands", "icon": "campaign_rounded"},
      {"slot": "bucks.card", "title": "Errands",
       "subtitle": "Ask friends for a hand", "icon": "campaign_rounded",
       "color": "#34C759"}
    ]
  }
}
```

Supported slots:

| Slot | Where it renders |
| --- | --- |
| `nav.item` | An extra icon in the home bottom navigation bar (max 3 extensions) |
| `bucks.card` | A card at the bottom of the Bucks money hub |
| `feed.appBarAction` | An icon button in the Feed header |
| `profile.action` | A tile in the profile's "Your bucks" row |

Rules:

- `items` is a list; each item needs a `slot` from the table above.
- `icon` must be a bridged icon name (see `lib/extensions/icon_names.dart`);
  an unbridged name is rejected at install.
- `nav.item` and the app-bar/action slots need a `label` (max 20 chars);
  `bucks.card` needs a `title` (max 40) and accepts a `subtitle` (max 80).
- `color` is optional and must look like `#34C759`.
- Contributions only render while the extension is installed **and
  enabled**; disabling it removes them from the shell immediately.
- Tapping a contribution opens the extension's own screen.

The install confirmation lists exactly which slots an extension will add.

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

Users add that repo in **Settings â†’ Extensions â†’ Marketplace** and install
from the listing. The host validates the manifest and entrypoint, and refuses
any release whose tag disagrees with its manifest.

Pasting the full repo link (`https://github.com/owner/name`) works anywhere
`owner/name` is accepted â€” in the marketplace's add-repo dialog and in
**Settings â†’ Extensions â†’ Install from link**.

## Installing from a link

**Settings â†’ Extensions** has an **Install from link** action that accepts a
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

**Settings â†’ Extensions â†’ Install** lets you pick `manifest.json` and the
`.dart` files together. Same manifest and entrypoint validation applies.
