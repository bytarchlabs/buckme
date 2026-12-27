// Host API for BuckMe extensions.
//
// The real implementations are provided by the host at runtime (they are
// registered as native functions under this library URI); this stub exists
// so the extension's Dart file can be analyzed and edited standalone. It is
// never the code that runs.

import 'package:flutter/material.dart';

// ---- core ----

Future<void> hostStorageSet(String key, String value) =>
    throw UnimplementedError();
Future<String> hostStorageGet(String key) => throw UnimplementedError();
Future<String> hostFetch(String url,
        {Map<String, String>? headers,
        String? referer,
        String method = 'GET',
        String body = ''}) =>
    throw UnimplementedError();
// Rich https request returning a map with url (after redirects), status,
// headers, cookies and body. Supports GET/POST/HEAD, custom headers and
// cookies; requires the network permission.
Future<Map<String, dynamic>> hostHttp(String url,
        {String method = 'GET',
        Map<String, String>? headers,
        Map<String, String>? cookies,
        String body = '',
        bool followRedirects = true}) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostPostForm(String url,
        Map<String, String> fields,
        {Map<String, String>? headers}) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostPostJson(String url, Object? value,
        {Map<String, String>? headers}) =>
    throw UnimplementedError();
// Loads a page in a headless WebView and returns the first .m3u8 request it
// makes as {url, headers}, or null. For embeds whose stream url is built by
// JavaScript; requires the network permission.
Future<Map<String, dynamic>?> hostSniffStream(String url,
        {String? referer, int timeoutMs = 20000}) =>
    throw UnimplementedError();
// Loads a page in a headless WebView, running its JavaScript (so a Cloudflare
// challenge is solved), and returns {url, body} with the final HTML, or null
// on timeout. Requires the network permission.
Future<Map<String, dynamic>?> hostWebFetch(String url,
        {String? referer, int timeoutMs = 30000}) =>
    throw UnimplementedError();
Future<void> hostNotify({required String title, required String body}) =>
    throw UnimplementedError();
String get hostUserName => throw UnimplementedError();
String get hostUserHandle => throw UnimplementedError();
double get hostCheckingBalance => throw UnimplementedError();
double get hostSavingsBalance => throw UnimplementedError();
double get hostSavingsGoal => throw UnimplementedError();
Future<void> hostSetUserHandle(String handle) => throw UnimplementedError();
Future<void> hostSetUserName(String name) => throw UnimplementedError();
String get hostAvailability => throw UnimplementedError();
Future<void> hostSetAvailability(String availability) =>
    throw UnimplementedError();
String get hostInviteLink => throw UnimplementedError();
List<Map<String, dynamic>> hostRecentTransactions({int limit = 20}) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostAddTransaction(
        {required String title,
        required double amount,
        String category = 'other'}) =>
    throw UnimplementedError();
void hostLog(String message) => throw UnimplementedError();
String hostJsonEncode(Object value) => throw UnimplementedError();
dynamic hostJsonDecode(String source) => throw UnimplementedError();

// ---- video host extraction ----

// Runs the host's extractor for a page URL. Returns a map with `links`
// (best quality first; each has source, name, url, quality, referer, headers
// and isM3u8) and `subtitles` (each has url, label, language, kind, referer
// and headers).
Future<Map<String, dynamic>> hostExtractMedia(String url) =>
    throw UnimplementedError();

// Runs the host's extractor for every URL of urls, a few at a time, and
// returns the same maps as hostExtractMedia in order (empty results for the
// URLs that fail).
Future<List<Map<String, dynamic>>> hostExtractMediaAll(List<String> urls) =>
    throw UnimplementedError();

// Sends source updates to the media player that is showing this extension's
// media call, before that call returns: json is
// {"type":"sources","sources":[{"url","label","quality","headers"}],
//  "subtitles":[{"url","label","headers"}]}.
// Lets a provider start playback on the first source and keep adding the rest
// while it still loads them. A host without the channel ignores it, so the
// final return value must always carry the complete result too.
void hostMediaPush(String json) => throw UnimplementedError();

// ---- html / js / crypto / url helpers ----
//
// DOM nodes are host-side ids: parse html, select nodes, then read attrs/text
// /html from each id. Call hostHtmlClear() when done with a large document.

String hostHtmlParse(String html) => throw UnimplementedError();
List<String> hostHtmlSelect(String nodeId, String selector) =>
    throw UnimplementedError();
String hostHtmlAttr(String nodeId, String name) => throw UnimplementedError();
String hostHtmlText(String nodeId) => throw UnimplementedError();
String hostHtmlOwnText(String nodeId) => throw UnimplementedError();
String hostHtmlInnerHtml(String nodeId) => throw UnimplementedError();
String hostHtmlOuterHtml(String nodeId) => throw UnimplementedError();
String hostHtmlTag(String nodeId) => throw UnimplementedError();
String? hostHtmlParent(String nodeId) => throw UnimplementedError();
void hostHtmlClear() => throw UnimplementedError();
Map<String, String> hostFormFields(String html) => throw UnimplementedError();
String hostFormQuery(Map<String, String> fields) => throw UnimplementedError();
List<String> hostEmbeddedUrls(String html, String base) =>
    throw UnimplementedError();
// P.A.C.K.E.R. script helpers.
String hostUnpackJs(String script) => throw UnimplementedError();
String? hostGetPacked(String script) => throw UnimplementedError();
String? hostUnpackPacker(String script) => throw UnimplementedError();
// Crypto helpers; hostAesCbc* take base64 data and a hex or base64 key/iv
// (encoding: 'hex' or 'base64').
Future<String> hostCryptoJsDecrypt(String password, String cipherText) =>
    throw UnimplementedError();
Future<String> hostCryptoJsEncrypt(String password, String plainText) =>
    throw UnimplementedError();
Future<String> hostAesCbcDecrypt(String data, String key, String iv,
        {bool padding = true, String encoding = 'hex'}) =>
    throw UnimplementedError();
Future<String> hostAesCbcEncrypt(String text, String key, String iv,
        {bool padding = true, String encoding = 'hex'}) =>
    throw UnimplementedError();
String hostMd5(String text) => throw UnimplementedError();
String hostBase64Encode(String text) => throw UnimplementedError();
String hostBase64Decode(String data) => throw UnimplementedError();
String hostHexEncode(String text) => throw UnimplementedError();
String hostHexDecode(String hex) => throw UnimplementedError();
String hostUrlEncode(String text) => throw UnimplementedError();
String hostUrlDecode(String text) => throw UnimplementedError();
String hostFixUrl(String url, String base) => throw UnimplementedError();
int? hostQualityFromName(String label) => throw UnimplementedError();
String hostQualityLabel(int quality) => throw UnimplementedError();
String hostNormalizeLanguage(String label) => throw UnimplementedError();
String hostLanguageName(String code) => throw UnimplementedError();
Map<String, dynamic> hostParseHls(String text, String base) =>
    throw UnimplementedError();
List<Map<String, dynamic>> hostManifestLinks(String json) =>
    throw UnimplementedError();
String hostExtractJson(String source, String marker) =>
    throw UnimplementedError();

// ---- ai ----

Future<String> hostAiChat(String prompt) => throw UnimplementedError();

// ---- social (community board) ----

List<Map<String, dynamic>> hostCommunityPosts() => throw UnimplementedError();
List<Map<String, dynamic>> hostCommunityEvents() =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostPostCommunityPost(String text,
        {bool announcement = false}) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostPostCommunityEvent(
        {required String title,
        required int startAt,
        String place = '',
        String note = ''}) =>
    throw UnimplementedError();
Future<void> hostRemoveCommunityPost(String id) => throw UnimplementedError();
Future<void> hostRemoveCommunityEvent(String id) =>
    throw UnimplementedError();

// ---- feed (public posts and stories) ----

List<Map<String, dynamic>> hostFeedMoments() => throw UnimplementedError();
Map<String, List<Map<String, dynamic>>> hostFeedStoryGroups() =>
    throw UnimplementedError();
bool hostIsMomentCheered(String momentId) => throw UnimplementedError();
int hostMomentCheerCount(String momentId) => throw UnimplementedError();
Future<bool> hostToggleCheer(String momentId) => throw UnimplementedError();
Widget hostStoryImage(String base64, {double? width, double? height}) =>
    throw UnimplementedError();
List<Map<String, dynamic>> hostPosts() => throw UnimplementedError();
Future<int> hostPublishPost(String text, {String? photo}) =>
    throw UnimplementedError();
Future<void> hostDeletePost(String id) => throw UnimplementedError();
List<Map<String, dynamic>> hostStories() => throw UnimplementedError();
Future<int> hostPublishStory(
        {required String placeName,
        required String address,
        required double lat,
        required double lng,
        required String caption,
        String? photo}) =>
    throw UnimplementedError();
Future<void> hostDeleteStory(String id) => throw UnimplementedError();

// ---- chat (friends, direct messages, groups) ----

List<Map<String, dynamic>> hostFriends() => throw UnimplementedError();
Future<bool> hostAddFriend(String peerId, {String? name}) =>
    throw UnimplementedError();
String get hostMyPeerId => throw UnimplementedError();
List<Map<String, dynamic>> hostNearbyPeers() => throw UnimplementedError();
List<Map<String, dynamic>> hostFriendPresence() => throw UnimplementedError();
Future<void> hostProbeFriends() => throw UnimplementedError();
int get hostRelayPending => throw UnimplementedError();
Future<void> hostLoadRelay() => throw UnimplementedError();
Future<void> hostRemoveFriend(String peerId) => throw UnimplementedError();
Future<bool> hostNudge(String peerId) => throw UnimplementedError();
List<Map<String, dynamic>> hostConversations() => throw UnimplementedError();
List<Map<String, dynamic>> hostMessages(String peerId) =>
    throw UnimplementedError();
List<Map<String, dynamic>> hostGroupMessages(String groupId) =>
    throw UnimplementedError();
Future<bool> hostSendMessage(String peerId, String text) =>
    throw UnimplementedError();
List<Map<String, dynamic>> hostGroups() => throw UnimplementedError();
Future<Map<String, dynamic>> hostCreateGroup(String name,
        {List<String> members = const [], String description = ''}) =>
    throw UnimplementedError();
Future<bool> hostSendGroupMessage(String groupId, String text) =>
    throw UnimplementedError();
Future<void> hostLeaveGroup(String groupId) => throw UnimplementedError();

// ---- location ----

List<Map<String, dynamic>> hostNearbyFriends() => throw UnimplementedError();
Future<bool> hostNavigate(String route) => throw UnimplementedError();
Future<bool> hostOpenChat({String peerId = '', String groupId = ''}) =>
    throw UnimplementedError();
Future<bool> hostOpenStoryViewer(String groupKey) => throw UnimplementedError();
Future<bool> hostOpenPostViewer(String postId) => throw UnimplementedError();
Future<Map<String, dynamic>?> hostLocationSnapshot() =>
    throw UnimplementedError();
double hostDistanceMeters(
        {required double fromLat,
        required double fromLng,
        required double toLat,
        required double toLng}) =>
    throw UnimplementedError();

// ---- errands ----

List<Map<String, dynamic>> hostErrands() => throw UnimplementedError();
Future<Map<String, dynamic>> hostPostErrand(
        {required String title,
        String place = '',
        double reward = 0,
        String note = '',
        double? lat,
        double? lng}) =>
    throw UnimplementedError();
Future<bool> hostAcceptErrand(String id) => throw UnimplementedError();
Future<bool> hostCompleteErrand(String id) => throw UnimplementedError();
Future<bool> hostReopenErrand(String id) => throw UnimplementedError();
Future<void> hostRemoveErrand(String id) => throw UnimplementedError();

// ---- carpool ----

List<Map<String, dynamic>> hostCarpools() => throw UnimplementedError();
Future<Map<String, dynamic>> hostOfferRide(
        {required String fromLabel,
        required String toLabel,
        double? fromLat,
        double? fromLng,
        double? toLat,
        double? toLng,
        int? departAt,
        int seats = 3,
        String note = ''}) =>
    throw UnimplementedError();
Future<bool> hostClaimSeat(String id) => throw UnimplementedError();
Future<bool> hostReleaseSeat(String id) => throw UnimplementedError();
Future<void> hostRemoveCarpool(String id) => throw UnimplementedError();

// ---- bulk pools ----

List<Map<String, dynamic>> hostPools() => throw UnimplementedError();
Future<Map<String, dynamic>> hostCreatePool(
        {required String title,
        required double unitPrice,
        required int targetQty,
        String store = '',
        String unit = 'unit',
        double? soloPrice,
        int? deadline,
        String note = ''}) =>
    throw UnimplementedError();
Future<bool> hostJoinPool(String id, int qty) => throw UnimplementedError();
Future<bool> hostLeavePool(String id) => throw UnimplementedError();
Future<bool> hostClosePool(String id) => throw UnimplementedError();
Future<void> hostRemovePool(String id) => throw UnimplementedError();

// ---- price compare ----

List<Map<String, dynamic>> hostPrices() => throw UnimplementedError();
Future<Map<String, dynamic>> hostSharePrice(
        {required String item,
        required String store,
        required double price,
        String size = '',
        String note = ''}) =>
    throw UnimplementedError();
Future<void> hostRemovePrice(String id) => throw UnimplementedError();

// ---- sou-sou ----

List<Map<String, dynamic>> hostSouSous() => throw UnimplementedError();
Future<Map<String, dynamic>> hostCreateSouSou(
        {required String name,
        required double amount,
        required List<String> members,
        String period = 'weekly'}) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostSetSouSouMemberPaid(
        String id, String memberId, bool paid) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostMarkSouSouAllPaid(String id) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostRecordSouSouPayout(String id) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostSetSouSouArchived(String id, bool archived) =>
    throw UnimplementedError();
Future<void> hostDeleteSouSou(String id) => throw UnimplementedError();

// ---- no-spend ----

Map<String, dynamic> hostNoSpendStats() => throw UnimplementedError();
List<Map<String, dynamic>> hostSpendZones() => throw UnimplementedError();
bool get hostSpendZoneAlerts => throw UnimplementedError();
Future<void> hostSetSpendZoneAlerts(bool on) => throw UnimplementedError();
Future<Map<String, dynamic>> hostAddSpendZone(
        {required String name,
        required double lat,
        required double lng,
        double radius = 200,
        String note = ''}) =>
    throw UnimplementedError();
Future<void> hostRemoveSpendZone(String id) => throw UnimplementedError();

// ---- commute ----

Map<String, dynamic> hostCommute() => throw UnimplementedError();
Future<Map<String, dynamic>> hostLogCommuteTrip(
        {required String from,
        required String to,
        required double minutes,
        required double cost}) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostRemoveCommuteTrip(String id) =>
    throw UnimplementedError();
Map<String, double> get hostBudgets => throw UnimplementedError();
Future<void> hostSetBudget(String category, double limit) =>
    throw UnimplementedError();
List<Map<String, dynamic>> hostRecurring() => throw UnimplementedError();
Future<Map<String, dynamic>> hostAddRecurring(
        {required String title,
        required double amount,
        String category = 'bills',
        int intervalDays = 30}) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostPayRecurring(String id) =>
    throw UnimplementedError();
Future<void> hostRemoveRecurring(String id) => throw UnimplementedError();
List<Map<String, dynamic>> hostChallenges() => throw UnimplementedError();
Future<Map<String, dynamic>> hostAddChallenge(
        {required String title,
        required double target,
        String kind = 'custom'}) =>
    throw UnimplementedError();
Future<void> hostRemoveChallenge(String id) => throw UnimplementedError();
List<Map<String, dynamic>> hostWishlist() => throw UnimplementedError();
Future<Map<String, dynamic>> hostAddWish(
        {required String title, double price = 0, String note = ''}) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostToggleWishBought(String id) =>
    throw UnimplementedError();
Future<void> hostRemoveWish(String id) => throw UnimplementedError();
List<Map<String, dynamic>> hostPledges() => throw UnimplementedError();
Future<Map<String, dynamic>> hostAddPledge(
        {required String name, required double pledged}) =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostGivePledge(String id, double amount) =>
    throw UnimplementedError();
Future<void> hostRemovePledge(String id) => throw UnimplementedError();
Map<String, dynamic> hostRoundUp() => throw UnimplementedError();
Future<void> hostSetRoundUpEnabled(bool on) => throw UnimplementedError();
Future<void> hostSetRoundUpStep(double step) => throw UnimplementedError();
Future<double> hostSweepRoundUpPot() => throw UnimplementedError();
Map<String, dynamic> hostSavingsProgress() => throw UnimplementedError();
Future<void> hostSetCheckingBalance(double value, {String? title}) =>
    throw UnimplementedError();
Future<void> hostSetSavingsBalance(double value, {String? title}) =>
    throw UnimplementedError();
Future<void> hostSetSavingsGoal(double value) => throw UnimplementedError();
Future<double> hostBuckYourself(double amount) => throw UnimplementedError();
List<Map<String, dynamic>> hostTips() => throw UnimplementedError();
bool get hostTipsAutoEnabled => throw UnimplementedError();
Future<void> hostSetTipsAuto(bool on) => throw UnimplementedError();
Future<void> hostMarkTipRead(int id) => throw UnimplementedError();
Future<void> hostRemoveTip(int id) => throw UnimplementedError();
Future<void> hostClearTips() => throw UnimplementedError();
Future<String> hostGenerateTip() => throw UnimplementedError();
Future<bool> get hostTipsModelReady => throw UnimplementedError();
Future<List<Map<String, dynamic>>> hostReceipts() =>
    throw UnimplementedError();
Widget hostReceiptImage(String imagePath,
        {double? width, double? height}) =>
    throw UnimplementedError();
Future<void> hostRemoveReceipt(String id) => throw UnimplementedError();
Future<void> hostClearReceipts() => throw UnimplementedError();
List<Map<String, dynamic>> hostReceiptSplits() => throw UnimplementedError();
List<Map<String, dynamic>> hostSplitFriends() =>
    throw UnimplementedError();
Future<Map<String, dynamic>?> hostCreateReceiptSplit(
        {required String merchant,
        required double total,
        String receiptId = '',
        String note = '',
        bool includeMe = true,
        required List<String> friendPeerIds}) =>
    throw UnimplementedError();
Future<bool> hostMarkReceiptSplitPaid(
        String id, String sharePeerId, bool paid) =>
    throw UnimplementedError();
Future<bool> hostRemoveReceiptSplit(String id) => throw UnimplementedError();
Future<void> hostDismissReceiptSplit(String id) => throw UnimplementedError();
List<Map<String, dynamic>> hostHelpRequests() =>
    throw UnimplementedError();
Future<Map<String, dynamic>> hostPostHelpRequest(
        {required String title,
        String kind = 'assist',
        String detail = ''}) =>
    throw UnimplementedError();
Future<bool> hostOfferHelp(String id) => throw UnimplementedError();
Future<bool> hostCompleteHelp(String id) => throw UnimplementedError();
Future<bool> hostReopenHelp(String id) => throw UnimplementedError();
Future<void> hostRemoveHelp(String id) => throw UnimplementedError();
List<Map<String, dynamic>> hostSafetyCheckIns() =>
    throw UnimplementedError();
Future<Map<String, dynamic>?> hostArmSafety(
        {required int minutes,
        required List<String> contactPeerIds,
        String note = ''}) =>
    throw UnimplementedError();
Future<bool> hostConfirmSafety(String id) => throw UnimplementedError();
Future<void> hostClearSafety(String id) => throw UnimplementedError();
Future<List<Map<String, dynamic>>> hostBusReminders() =>
    throw UnimplementedError();
Future<void> hostCancelBusReminder(int id) => throw UnimplementedError();
Future<void> hostCancelAllBusReminders() => throw UnimplementedError();
Future<Map<String, dynamic>> hostInstalledVersion() =>
    throw UnimplementedError();
Future<Map<String, dynamic>?> hostLatestUpdate() => throw UnimplementedError();
Future<String> hostDownloadUpdate() => throw UnimplementedError();
Future<bool> hostCanInstallUpdate() => throw UnimplementedError();
Future<void> hostOpenUpdateSettings() => throw UnimplementedError();
Future<void> hostInstallUpdate(String path) => throw UnimplementedError();
String hostVideoCreate(String url, {Map<String, dynamic>? headers}) =>
    throw UnimplementedError();
Widget hostVideoPlayer(String playerId, {double? aspectRatio}) =>
    throw UnimplementedError();
Map<String, dynamic> hostVideoState(String playerId) =>
    throw UnimplementedError();
Future<void> hostVideoPlay(String playerId) => throw UnimplementedError();
Future<void> hostVideoPause(String playerId) => throw UnimplementedError();
Future<void> hostVideoSeek(String playerId, double seconds) =>
    throw UnimplementedError();
Future<void> hostVideoSetSpeed(String playerId, double speed) =>
    throw UnimplementedError();
Future<void> hostVideoSetVolume(String playerId, double volume) =>
    throw UnimplementedError();
Future<void> hostVideoSetSubtitles(String playerId, String url) =>
    throw UnimplementedError();
Future<void> hostVideoClose(String playerId) => throw UnimplementedError();

// ---- network images ----
//
// The interpreter builds widgets but cannot construct Image.network itself,
// so the host builds a network image: only https URLs are accepted.

Widget hostPoster(String url, {double? width, double? height, double radius = 0}) =>
    throw UnimplementedError();

// ---- links ----

// Opens a buckme:// deep link inside the app (never a browser). true when it opened.
Future<bool> hostOpenUrl(String url) => throw UnimplementedError();

Future<List<Map<String, dynamic>>> hostListFiles() =>
    throw UnimplementedError();
Future<String?> hostReadFile(String name) => throw UnimplementedError();
Future<void> hostWriteFile(String name, String contents) =>
    throw UnimplementedError();
Future<bool> hostDeleteFile(String name) => throw UnimplementedError();
