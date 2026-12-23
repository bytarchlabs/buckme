// Host API for BuckMe extensions.
//
// The real implementations are provided by the host at runtime (they are
// registered as native functions under this library URI); this stub exists
// so the extension's Dart file can be analyzed and edited standalone. It is
// never the code that runs.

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
Future<String> hostAiChat(String prompt) => throw UnimplementedError();
