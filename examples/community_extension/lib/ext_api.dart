// Host API for BuckMe extensions.
//
// The real implementations are provided by the host at runtime (they are
// registered as native functions under this library URI); this stub exists
// so the extension's Dart file can be analyzed and edited standalone. It is
// never the code that runs.

// ---- core ----

Future<void> hostStorageSet(String key, String value) =>
    throw UnimplementedError();
Future<String> hostStorageGet(String key) => throw UnimplementedError();
Future<String> hostFetch(String url) => throw UnimplementedError();
Future<void> hostNotify({required String title, required String body}) =>
    throw UnimplementedError();
String get hostUserName => throw UnimplementedError();
String get hostUserHandle => throw UnimplementedError();
double get hostCheckingBalance => throw UnimplementedError();
double get hostSavingsBalance => throw UnimplementedError();
List<Map<String, dynamic>> hostRecentTransactions({int limit = 20}) =>
    throw UnimplementedError();
void hostLog(String message) => throw UnimplementedError();
String hostJsonEncode(Object value) => throw UnimplementedError();
dynamic hostJsonDecode(String source) => throw UnimplementedError();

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
Future<void> hostRemoveFriend(String peerId) => throw UnimplementedError();
Future<bool> hostNudge(String peerId) => throw UnimplementedError();
List<Map<String, dynamic>> hostConversations() => throw UnimplementedError();
List<Map<String, dynamic>> hostMessages(String peerId) =>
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
