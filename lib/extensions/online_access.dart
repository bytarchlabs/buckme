// Online subscription verification for access-code extensions.
//
// The signed BM1 code proves the publisher issued it, but only the portal
// knows whether the subscription behind it is still active. A subscription
// extension therefore keeps checking in with the portal for as long as it is
// open:
//
//   * two consecutive valid answers are required before the extension is
//     treated as connected ("stable connection"),
//   * while verified, the check repeats periodically,
//   * if the portal cannot be reached the extension drops to offline mode
//     immediately (no provider calls, downloads only),
//   * while offline the app keeps retrying forever (1s, 2s, 4s, 8s, then
//     every 15s) and retries immediately when connectivity comes back,
//   * an explicit rejection (revoked/expired/disabled) locks the extension
//     but keeps retrying slowly so a re-grant unlocks it automatically.
//
// The host APIs and the media center synchronously read [isVerified] through
// this registry, so hiding UI alone is not enough to reach provider network
// calls.

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:buckme_savings/extensions/access_code.dart';
import 'package:buckme_savings/extensions/free_access.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/services/bytarch_client.dart';

/// Where a subscription extension is in its online check cycle.
enum ExtensionOnlinePhase {
  /// First check(s) in progress, or reconnecting after being offline.
  verifying,

  /// The portal confirmed the subscription twice in a row.
  verified,

  /// The portal cannot be reached. The extension must stay offline.
  offline,

  /// The portal explicitly refused the code (revoked, expired, disabled...).
  rejected,
}

/// Thrown by host APIs when a subscription extension tries to reach the
/// network without a verified online session.
class ExtensionOnlineRequiredException implements Exception {
  const ExtensionOnlineRequiredException();

  @override
  String toString() => 'Online subscription verification is required.';
}

const Duration _kValidateTimeout = Duration(seconds: 8);
const Duration _kPollInterval = Duration(seconds: 15);
const Duration _kStableGap = Duration(milliseconds: 800);
const Duration _kRejectedRetry = Duration(seconds: 30);
const List<Duration> _kRetryBackoff = <Duration>[
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
  Duration(seconds: 15),
];
const String _kDeviceIdKey = 'extension_online_device_id';

bool _noConnectivity(List<ConnectivityResult> results) =>
    results.isEmpty ||
    results.every((result) => result == ConnectivityResult.none);

/// One extension's live online-verification session.
class ExtensionOnlineSession extends ChangeNotifier {
  ExtensionOnlineSession({
    required this.manifest,
    required this.code,
  });

  final ExtensionManifest manifest;
  final String code;

  ExtensionOnlinePhase _phase = ExtensionOnlinePhase.verifying;
  String _message = 'Verifying your subscription with the portal…';
  List<String> _perks = <String>[];
  bool _knownPlan = false;
  int _consecutiveValid = 0;
  int _failures = 0;
  bool _checking = false;
  bool _recheckAfter = false;
  bool _disposed = false;
  bool _connectivityNone = false;
  bool _connectivityKnown = false;
  String? _deviceIdCache;
  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  ExtensionOnlinePhase get phase => _phase;
  String get message => _message;
  bool get isVerified => _phase == ExtensionOnlinePhase.verified;
  bool get isRejected => _phase == ExtensionOnlinePhase.rejected;

  /// Perk keys the pass includes (from the portal's last valid answer).
  List<String> get perks => List<String>.unmodifiable(_perks);

  /// False for legacy grants that are not one of the passes; those keep
  /// every perk.
  bool get knownPlan => _knownPlan;

  /// True when the verified pass includes [perk]. Only a verified session
  /// unlocks perks.
  bool allowsPerk(String perk) {
    if (!isVerified) return false;
    if (!_knownPlan) return true;
    return _perks.contains(perk);
  }

  /// Forces a phase in tests without network traffic.
  @visibleForTesting
  void debugSetPhase(ExtensionOnlinePhase phase, {String message = ''}) {
    _transition(phase, message);
  }

  void start() {
    if (_disposed) return;
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen(
        _onConnectivity,
        onError: (_) {},
      );
    } catch (_) {
      // Without connectivity events the HTTP check + retry timer still work.
    }
    unawaited(_initialCheck());
  }

  /// Manual retry / app resumed / connectivity came back: check right away.
  void recheckNow() {
    if (_disposed) return;
    if (_checking) {
      _recheckAfter = true;
      return;
    }
    _failures = 0;
    _cancelTimer();
    if (_phase == ExtensionOnlinePhase.offline) {
      _transition(
        ExtensionOnlinePhase.verifying,
        'Checking connection to the subscription server…',
      );
    }
    unawaited(_runCheck());
  }

  Future<void> _initialCheck() async {
    if (_disposed) return;
    try {
      final results = await Connectivity().checkConnectivity();
      if (_disposed) return;
      if (_connectivityKnown) {
        // A stream event already gave us a fresher answer.
        if (!_connectivityNone && _phase == ExtensionOnlinePhase.verifying) {
          unawaited(_runCheck());
        }
        return;
      }
      _connectivityKnown = true;
      _connectivityNone = _noConnectivity(results);
      if (_connectivityNone) {
        _applyNetworkFailure('No internet connection. Retrying automatically…');
        return;
      }
    } catch (_) {
      // Connectivity plugin unavailable: let the HTTP check decide.
      if (_disposed) return;
    }
    await _runCheck();
  }

  void _onConnectivity(List<ConnectivityResult> results) {
    if (_disposed) return;
    _connectivityKnown = true;
    final none = _noConnectivity(results);
    final wasNone = _connectivityNone;
    _connectivityNone = none;
    if (none) {
      _applyNetworkFailure('No internet connection. Retrying automatically…');
      return;
    }
    if (wasNone || _phase != ExtensionOnlinePhase.verified) {
      recheckNow();
    }
  }

  Future<void> _runCheck() async {
    if (_disposed || _checking) return;
    _checking = true;
    _cancelTimer();
    try {
      final access = manifest.access;
      if (access == null) {
        _applyRejected('This extension does not use online access.');
        return;
      }
      // Check the signed code on the device first: a code that has expired
      // or was tampered with must lock even if the network is down.
      final local = await verifyAccessCode(
        code: code,
        extensionId: manifest.id,
        publicKey: access.publicKey,
      );
      if (_disposed) return;
      if (!local.isValid) {
        _applyRejected(
          local.message.isNotEmpty
              ? local.message
              : 'This access code is not valid.',
        );
        return;
      }

      if (_connectivityNone) {
        var stillNone = true;
        try {
          stillNone = _noConnectivity(await Connectivity().checkConnectivity());
        } catch (_) {
          stillNone = false;
        }
        if (_disposed) return;
        _connectivityNone = stillNone;
        if (stillNone) {
          _applyNetworkFailure('No internet connection. Retrying automatically…');
          return;
        }
      }

      final did = await _deviceId();
      if (_disposed) return;
      final response = await _postValidate(did);
      if (_disposed) return;
      if (_connectivityNone) {
        _applyNetworkFailure('No internet connection. Retrying automatically…');
        return;
      }
      if (response.statusCode != 200) {
        _applyNetworkFailure(
          'Subscription server unavailable (${response.statusCode}). '
          'Retrying automatically…',
        );
        return;
      }
      Map<String, dynamic>? body;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) body = Map<String, dynamic>.from(decoded);
      } catch (_) {
        body = null;
      }
      if (body == null) {
        _applyNetworkFailure(
          'Invalid response from the subscription server. '
          'Retrying automatically…',
        );
        return;
      }
      if (body['valid'] == true) {
        _applyValid(body);
        return;
      }
      if (body['valid'] == false) {
        final message = (body['message'] ?? '').toString().trim();
        _applyRejected(
          message.isNotEmpty ? message : 'This subscription is not active.',
        );
        return;
      }
      _applyNetworkFailure(
        'Invalid response from the subscription server. '
        'Retrying automatically…',
      );
    } catch (_) {
      if (!_disposed) {
        _applyNetworkFailure(
          'No connection to the subscription server. Retrying automatically…',
        );
      }
    } finally {
      _checking = false;
      if (!_disposed && _recheckAfter) {
        _recheckAfter = false;
        // A check started before connectivity returned can fail; retry at
        // once when we are still offline, otherwise keep the scheduled gap.
        if (_phase == ExtensionOnlinePhase.offline && !_connectivityNone) {
          _scheduleCheck(Duration.zero);
        }
      }
    }
  }

  Future<http.Response> _postValidate(String did) {
    final uri = Uri.parse('${BytArchClient.baseUrl}/v1/extensions/validate');
    return http
        .post(
          uri,
          headers: const <String, String>{
            'accept': 'application/json',
            'content-type': 'application/json',
            'x-client': BytArchClient.client,
          },
          body: jsonEncode(<String, dynamic>{
            'code': code,
            'ext': manifest.id,
            'did': did,
          }),
        )
        .timeout(_kValidateTimeout);
  }

  Future<String> _deviceId() async {
    final cached = _deviceIdCache;
    if (cached != null) return cached;
    String id;
    try {
      final prefs = await SharedPreferences.getInstance();
      id = (prefs.getString(_kDeviceIdKey) ?? '').trim();
      if (id.isEmpty) {
        id = 'buckme-${const Uuid().v4()}';
        await prefs.setString(_kDeviceIdKey, id);
      }
    } catch (_) {
      id = 'buckme-${const Uuid().v4()}';
    }
    _deviceIdCache = id;
    return id;
  }

  void _applyValid(Map<String, dynamic> body) {
    _failures = 0;
    final rawPerks = body['perkKeys'];
    _perks = <String>[
      if (rawPerks is List)
        for (final value in rawPerks)
          if (value is String && value.isNotEmpty) value,
    ];
    _knownPlan = body['knownPlan'] == true;
    if (_consecutiveValid < 2) _consecutiveValid++;
    if (_phase == ExtensionOnlinePhase.verified) {
      _scheduleCheck(_kPollInterval);
      return;
    }
    if (_consecutiveValid >= 2) {
      _transition(ExtensionOnlinePhase.verified, '');
      _scheduleCheck(_kPollInterval);
      return;
    }
    // First good answer. Keep a known rejection locked until the second
    // answer confirms it; otherwise show "checking" for the short gap.
    if (_phase != ExtensionOnlinePhase.rejected) {
      _transition(
        ExtensionOnlinePhase.verifying,
        'Connection established. Confirming your subscription…',
      );
    }
    _scheduleCheck(_kStableGap);
  }

  void _applyRejected(String message) {
    _consecutiveValid = 0;
    _failures = 0;
    _transition(ExtensionOnlinePhase.rejected, message);
    _scheduleCheck(_kRejectedRetry);
  }

  void _applyNetworkFailure(String message) {
    _consecutiveValid = 0;
    _failures++;
    // A subscription the server already refused stays locked while we
    // retry; a network failure must not downgrade it to "offline downloads".
    if (_phase != ExtensionOnlinePhase.rejected) {
      _transition(ExtensionOnlinePhase.offline, message);
    }
    final index = _failures <= 1
        ? 0
        : (_failures - 1).clamp(0, _kRetryBackoff.length - 1).toInt();
    _scheduleCheck(_kRetryBackoff[index]);
  }

  void _transition(ExtensionOnlinePhase phase, String message) {
    if (_disposed) return;
    if (_phase == phase && _message == message) return;
    _phase = phase;
    _message = message;
    notifyListeners();
  }

  void _scheduleCheck(Duration delay) {
    _cancelTimer();
    if (_disposed) return;
    _timer = Timer(delay, () {
      _timer = null;
      if (!_disposed) unawaited(_runCheck());
    });
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimer();
    final sub = _connectivitySub;
    _connectivitySub = null;
    if (sub != null) unawaited(sub.cancel());
    super.dispose();
  }
}

/// Registry of live online sessions plus the synchronous gate the host API
/// consults on every provider/network call.
class ExtensionOnlineAccess {
  ExtensionOnlineAccess._();

  static final ExtensionOnlineAccess instance = ExtensionOnlineAccess._();

  final Map<String, ExtensionOnlineSession> _sessions =
      <String, ExtensionOnlineSession>{};

  bool isGated(ExtensionManifest manifest) =>
      manifest.access != null && !ExtensionFreeAccess.free;

  ExtensionOnlineSession start({
    required ExtensionManifest manifest,
    required String code,
  }) {
    final previous = _sessions.remove(manifest.id);
    previous?.dispose();
    final session = ExtensionOnlineSession(manifest: manifest, code: code);
    _sessions[manifest.id] = session;
    session.start();
    return session;
  }

  void end(String extensionId, ExtensionOnlineSession session) {
    if (identical(_sessions[extensionId], session)) {
      _sessions.remove(extensionId);
    }
    session.dispose();
  }

  ExtensionOnlineSession? sessionFor(String extensionId) =>
      _sessions[extensionId];

  /// True only after the portal confirmed the subscription twice in a row and
  /// no later check has failed. Anything else blocks provider/network access.
  bool isVerified(String extensionId) =>
      _sessions[extensionId]?.isVerified ?? false;

  /// True when the extension may use [perk] right now. Extensions without an
  /// online subscription (no session) are never gated; subscription
  /// extensions must be verified and their pass must include the perk.
  bool allowsPerk(String extensionId, String perk) {
    final session = _sessions[extensionId];
    if (session == null) return true;
    return session.allowsPerk(perk);
  }

  /// Simulates a portal answer for [extensionId] in tests without network
  /// traffic: starts a session and forces it to [phase].
  @visibleForTesting
  ExtensionOnlineSession debugForce(
    ExtensionManifest manifest,
    ExtensionOnlinePhase phase, {
    String message = '',
  }) {
    final session = ExtensionOnlineSession(
      manifest: manifest,
      code: 'BM1.debug.debug',
    );
    _sessions.remove(manifest.id)?.dispose();
    _sessions[manifest.id] = session;
    session.debugSetPhase(phase, message: message);
    return session;
  }

  /// Registers a pre-built session (tests use it to simulate a verified or
  /// offline portal without real HTTP traffic).
  @visibleForTesting
  void debugRegister(String extensionId, ExtensionOnlineSession session) {
    _sessions.remove(extensionId)?.dispose();
    _sessions[extensionId] = session;
  }

  /// Removes a session without starting or stopping anything else.
  @visibleForTesting
  void debugClear(String extensionId) {
    _sessions.remove(extensionId)?.dispose();
  }

  @visibleForTesting
  void debugClearAll() {
    final ids = _sessions.keys.toList();
    for (final id in ids) {
      _sessions.remove(id)?.dispose();
    }
  }
}
