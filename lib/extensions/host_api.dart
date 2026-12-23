// The host API surface extensions are allowed to call.
//
// Security model: interpreted extension code runs in our process with the
// full Flutter Material bridge, so it can build any UI we can. What it must
// NOT reach is BuckMe's private state (keys, tokens, the raw database) or
// anything outside the declared permissions. This class is the only object
// the extension can reach for host functionality, and every method checks
// the extension's granted permissions first.
//
// The extension never receives this object directly: the runtime injects
// top-level functions bound to a per-extension instance, so a compromised
// extension cannot walk to other extensions' grants or to the host's
// internals.

import 'package:http/http.dart' as http;

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/services/edge_chat_service.dart';
import 'package:buckme_savings/services/notification_service.dart';

/// One extension's view of the host. All calls are permission-checked and
/// namespaced to this extension's id.
class ExtensionHostApi {
  ExtensionHostApi({required this.extensionId, required this.grants});

  final String extensionId;
  final ExtensionGrants grants;

  /// Key-value storage, namespaced under the extension id so two extensions
  /// can never read each other's data (and never ours).
  static const _storagePrefix = 'ext_storage_';

  Future<void> storageSet(String key, String value) async {
    grants.require(ExtensionPermission.storage);
    if (key.isEmpty || key.length > 100) {
      throw ArgumentError('storage key must be 1-100 characters');
    }
    if (value.length > 10000) {
      throw ArgumentError('storage value too large (max 10000 chars)');
    }
    final prefs = AppData.instance.preferences;
    await prefs.setString('$_storagePrefix$extensionId.$key', value);
  }

  Future<String> storageGet(String key) async {
    grants.require(ExtensionPermission.storage);
    if (key.isEmpty || key.length > 100) {
      throw ArgumentError('storage key must be 1-100 characters');
    }
    return AppData.instance.preferences
            .getString('$_storagePrefix$extensionId.$key') ??
        '';
  }

  /// HTTPS GET returning the response body as a string. Only https, only
  /// GET, only with the network permission; a size cap keeps a hostile
  /// server from filling the phone's memory through an extension.
  Future<String> fetch(String url) async {
    grants.require(ExtensionPermission.network);
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.fragment.isNotEmpty) {
      throw ArgumentError('only https:// URLs are allowed');
    }
    final client = _makeClient();
    try {
      final response =
          await client.get(uri).timeout(const Duration(seconds: 15));
      final body = response.body;
      return body.length > 200000 ? body.substring(0, 200000) : body;
    } finally {
      client.close();
    }
  }

  /// A short-lived HTTP client. Injected so tests can stub the network.
  http.Client? Function() clientFactory = () => http.Client();

  http.Client _makeClient() =>
      clientFactory() ?? http.Client();

  /// Shows a local notification.
  Future<void> notify({required String title, required String body}) async {
    grants.require(ExtensionPermission.notifications);
    if (title.isEmpty) return;
    await NotificationService.instance.show(
      title: title.length > 60 ? title.substring(0, 60) : title,
      body: body.length > 150 ? body.substring(0, 150) : body,
      id: 'ext-$extensionId'.hashCode.remainder(100000),
    );
  }

  /// The user's display name (empty when unset).
  String get userName {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.userName;
  }

  /// The user's handle without the leading @ (empty when unset).
  String get userHandle {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.userHandle;
  }

  /// The checking balance, when the extension may see the profile.
  double get checkingBalance {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.checkingBalance;
  }

  /// The savings balance, when the extension may see the profile.
  double get savingsBalance {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.savingsBalance;
  }

  /// The most recent transactions, newest first, capped. Only with the
  /// transactions permission, and never the full raw store.
  List<Map<String, dynamic>> recentTransactions({int limit = 20}) {
    grants.require(ExtensionPermission.transactions);
    final capped = limit.clamp(1, 100).toInt();
    return [
      for (final t in AppData.instance.transactions.take(capped))
        {
          'title': t.title,
          'amount': t.amount,
          'positive': t.positive,
          'timestamp': t.timestamp,
        }
    ];
  }

  /// Logs a line to the extension's own log ring (for the manager screen).
  void log(String message) {
    ExtensionLog.instance.add(extensionId, message);
  }

  /// Runs a one-shot prompt through the user's selected local chat model.
  /// Only with the `ai` permission. Returns the model's answer, or throws
  /// when no model is ready (the extension shows the error, the host does
  /// not silently substitute its own text).
  Future<String> aiChat(String prompt) async {
    grants.require(ExtensionPermission.ai);
    final clean = prompt.trim();
    if (clean.isEmpty) throw ArgumentError('prompt must not be empty');
    if (clean.length > 4000) {
      throw ArgumentError('prompt too long (max 4000 chars)');
    }
    if (!await EdgeChatService.instance.chatReady) {
      throw Exception('No chat model is ready. Install one in AI Chat first.');
    }
    const system = 'You are BuckMe, a friendly, concise personal savings '
        'assistant for a savings app in Belize. Amounts are Belize dollars '
        '(BZ\$). Answer in 1-4 short sentences.';
    final buffer = StringBuffer();
    await for (final token
        in EdgeChatService.instance.answer(clean, system: system)) {
      buffer.write(token);
    }
    final text = buffer.toString().trim();
    if (text.isEmpty) throw Exception('The model returned an empty answer.');
    return text;
  }
}

/// The live [ExtensionHostApi] for each loaded extension id.
///
/// The generated host API wrapper embeds its extension id and calls one
/// stateless native dispatcher; the dispatcher uses this registry to route
/// each call to the right extension's API (and therefore its own grants).
/// Registering a new API for the same id replaces the old one; uninstalling
/// forgets it.
class ExtensionApiRegistry {
  ExtensionApiRegistry._();
  static final ExtensionApiRegistry instance = ExtensionApiRegistry._();

  final Map<String, ExtensionHostApi> _apis = {};

  void register(ExtensionHostApi api) {
    _apis[api.extensionId] = api;
  }

  ExtensionHostApi? lookup(String extensionId) => _apis[extensionId];

  void forget(String extensionId) {
    _apis.remove(extensionId);
  }
}

/// A small per-extension log ring, shown in the extension manager.
class ExtensionLog {
  ExtensionLog._();
  static final ExtensionLog instance = ExtensionLog._();

  static const int maxLinesPerExtension = 200;
  final Map<String, List<String>> _lines = {};

  void add(String extensionId, String message) {
    final list = _lines.putIfAbsent(extensionId, () => <String>[]);
    final clean = message.length > 500 ? message.substring(0, 500) : message;
    list.add(
        '${DateTime.now().toIso8601String()} $clean');
    if (list.length > maxLinesPerExtension) {
      list.removeRange(0, list.length - maxLinesPerExtension);
    }
  }

  List<String> forExtension(String extensionId) =>
      List.unmodifiable(_lines[extensionId] ?? const <String>[]);

  void clear(String extensionId) => _lines.remove(extensionId);
}
