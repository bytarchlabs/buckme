// Subscription access codes for extensions.
//
// A locked extension ships an Ed25519 public key in its manifest. The
// publisher signs a small payload (extension id + expiry + optional plan)
// with the matching private key, offline, and gives the resulting code to
// the customer. The app verifies the signature and the expiry on the phone:
// no server, no clock-dependent token fetching, and codes stop working by
// themselves when the subscription ends.
//
// Wire format (one line, paste friendly):
//
//     BM1.<base64url(payload JSON)>.<base64url(ed25519 signature)>
//
// The signature covers the exact payload bytes, so a code cannot be edited
// to change its extension id or expiry.

import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Prefix every access code starts with. Bumped if the format changes.
const String kAccessCodePrefix = 'BM1';

/// Why [verifyAccessCode] accepted or rejected a code.
enum AccessCodeStatus {
  valid,
  malformed,
  wrongExtension,
  expired,
  badSignature,
}

/// The signed contents of an access code.
class AccessCodePayload {
  const AccessCodePayload({
    required this.extensionId,
    required this.expiresAt,
    this.issuedAt,
    this.plan = '',
    this.subject = '',
  });

  /// The extension this code unlocks. A code for one extension never
  /// unlocks another.
  final String extensionId;

  /// When the subscription ends (UTC).
  final DateTime expiresAt;

  /// When the code was issued (UTC), informational.
  final DateTime? issuedAt;

  /// Optional plan label shown to the user ("monthly", "yearly", ...).
  final String plan;

  /// Optional customer/order reference, kept for support.
  final String subject;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'v': 1,
        'ext': extensionId,
        'exp': expiresAt.millisecondsSinceEpoch ~/ 1000,
        if (issuedAt != null) 'iat': issuedAt!.millisecondsSinceEpoch ~/ 1000,
        if (plan.isNotEmpty) 'plan': plan,
        if (subject.isNotEmpty) 'sub': subject,
      };

  static AccessCodePayload? fromJson(Map<String, dynamic> json) {
    final ext = (json['ext'] ?? '').toString().trim();
    final exp = json['exp'];
    if (ext.isEmpty || exp is! num || exp <= 0) return null;
    final iat = json['iat'];
    return AccessCodePayload(
      extensionId: ext,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        exp.toInt() * 1000,
        isUtc: true,
      ),
      issuedAt: iat is num
          ? DateTime.fromMillisecondsSinceEpoch(
              iat.toInt() * 1000,
              isUtc: true,
            )
          : null,
      plan: (json['plan'] ?? '').toString().trim(),
      subject: (json['sub'] ?? '').toString().trim(),
    );
  }
}

/// The result of checking a code. [message] is ready to show to the user.
class AccessCodeCheck {
  const AccessCodeCheck(
    this.status, {
    this.payload,
    this.message = '',
  });

  final AccessCodeStatus status;
  final AccessCodePayload? payload;
  final String message;

  bool get isValid => status == AccessCodeStatus.valid;
}

/// Cleans a pasted code: strips whitespace (codes wrap in messages), quote
/// marks and backticks. Returns null when nothing is left.
String? normalizeAccessCode(String raw) {
  var text = raw.trim();
  while (text.length >= 2) {
    final first = text[0];
    final last = text[text.length - 1];
    if ((first == '"' && last == '"') ||
        (first == "'" && last == "'") ||
        (first == '`' && last == '`')) {
      text = text.substring(1, text.length - 1).trim();
    } else {
      break;
    }
  }
  text = text.replaceAll(RegExp(r'\s+'), '');
  return text.isEmpty ? null : text;
}

String _encodeBase64(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

List<int> _decodeBase64(String text) {
  var normalized = text.trim().replaceAll(RegExp(r'\s+'), '');
  normalized = normalized
      .replaceAll('+', '-')
      .replaceAll('/', '_')
      .replaceAll('=', '');
  return base64Url.decode(base64Url.normalize(normalized));
}

/// Verifies [code] for [extensionId] against the manifest's [publicKey].
///
/// The signature is checked before the expiry, so a tampered payload cannot
/// pass by claiming a future date. [now] is injectable for tests.
Future<AccessCodeCheck> verifyAccessCode({
  required String code,
  required String extensionId,
  required String publicKey,
  DateTime? now,
}) async {
  final normalized = normalizeAccessCode(code);
  if (normalized == null) {
    return const AccessCodeCheck(
      AccessCodeStatus.malformed,
      message: 'Enter the access code from your purchase.',
    );
  }
  final parts = normalized.split('.');
  if (parts.length != 3 || parts.first != kAccessCodePrefix) {
    return const AccessCodeCheck(
      AccessCodeStatus.malformed,
      message: "That doesn't look like an access code. Check it and try again.",
    );
  }

  final List<int> payloadBytes;
  final List<int> signatureBytes;
  try {
    payloadBytes = _decodeBase64(parts[1]);
    signatureBytes = _decodeBase64(parts[2]);
  } catch (_) {
    return const AccessCodeCheck(
      AccessCodeStatus.malformed,
      message: 'This code is damaged. Paste it again from your purchase.',
    );
  }

  AccessCodePayload? payload;
  try {
    final decoded = jsonDecode(utf8.decode(payloadBytes));
    if (decoded is Map) {
      final map = <String, dynamic>{};
      decoded.forEach((key, value) => map[key.toString()] = value);
      payload = AccessCodePayload.fromJson(map);
    }
  } catch (_) {
    payload = null;
  }
  if (payload == null) {
    return const AccessCodeCheck(
      AccessCodeStatus.malformed,
      message: 'This code is damaged. Paste it again from your purchase.',
    );
  }

  var signatureValid = false;
  try {
    final keyBytes = _decodeBase64(publicKey);
    if (keyBytes.length == 32) {
      signatureValid = await Ed25519().verify(
        payloadBytes,
        signature: Signature(
          signatureBytes,
          publicKey: SimplePublicKey(keyBytes, type: KeyPairType.ed25519),
        ),
      );
    }
  } catch (_) {
    signatureValid = false;
  }
  if (!signatureValid) {
    return const AccessCodeCheck(
      AccessCodeStatus.badSignature,
      message: 'This code is not valid for this extension.',
    );
  }

  if (payload.extensionId != extensionId) {
    return const AccessCodeCheck(
      AccessCodeStatus.wrongExtension,
      message: 'This code was issued for a different extension.',
    );
  }

  final at = (now ?? DateTime.now()).toUtc();
  if (!at.isBefore(payload.expiresAt)) {
    return AccessCodeCheck(
      AccessCodeStatus.expired,
      payload: payload,
      message: 'This code expired on ${formatAccessDate(payload.expiresAt)}.',
    );
  }

  return AccessCodeCheck(AccessCodeStatus.valid, payload: payload);
}

/// Signs a new code. Used by the publisher tool (`tool/access_code.dart`)
/// and by tests; the host app never needs the private seed.
Future<String> issueAccessCode({
  required String privateKeySeed,
  required String extensionId,
  required DateTime expiresAt,
  DateTime? issuedAt,
  String plan = '',
  String subject = '',
}) async {
  final algorithm = Ed25519();
  final seed = _decodeBase64(privateKeySeed);
  if (seed.length != 32) {
    throw ArgumentError('The private seed must be 32 bytes.');
  }
  final keyPair = await algorithm.newKeyPairFromSeed(seed);
  final payload = AccessCodePayload(
    extensionId: extensionId,
    expiresAt: expiresAt.toUtc(),
    issuedAt: (issuedAt ?? DateTime.now()).toUtc(),
    plan: plan,
    subject: subject,
  );
  final payloadBytes = utf8.encode(jsonEncode(payload.toJson()));
  final signature = await algorithm.sign(payloadBytes, keyPair: keyPair);
  return '$kAccessCodePrefix.${_encodeBase64(payloadBytes)}'
      '.${_encodeBase64(signature.bytes)}';
}

/// A fresh Ed25519 key pair as base64 strings. The seed is the secret; the
/// public key goes into the extension manifest's `access.publicKey`.
Future<({String seed, String publicKey})> generateAccessKeyPair() async {
  final algorithm = Ed25519();
  final keyPair = await algorithm.newKeyPair();
  final seed = await keyPair.extractPrivateKeyBytes();
  final publicKey = await keyPair.extractPublicKey();
  return (
    seed: _encodeBase64(seed),
    publicKey: _encodeBase64(publicKey.bytes),
  );
}

const List<String> _monthNames = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "27 Dec 2026" in the phone's zone, for chips and expiry messages.
String formatAccessDate(DateTime date) {
  final local = date.toLocal();
  return '${local.day} ${_monthNames[local.month - 1]} ${local.year}';
}
