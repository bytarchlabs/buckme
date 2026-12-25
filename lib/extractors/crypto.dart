// Crypto and encoding helpers for the native extractors: MD5, AES-CBC,
// OpenSSL/CryptoJS EVP_BytesToKey key derivation, hex/base64/url helpers.

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

/// MD5 digest of [data].
List<int> md5Bytes(List<int> data) => crypto.md5.convert(data).bytes;

/// Lowercase hex MD5 of [text] (UTF-8).
String md5Hex(String text) => crypto.md5.convert(utf8.encode(text)).toString();

/// Decodes a hex string into bytes.
List<int> hexToBytes(String hex) {
  final clean = hex.trim();
  if (clean.length.isOdd) {
    throw ArgumentError('hex string must have an even length');
  }
  final out = <int>[];
  for (var i = 0; i < clean.length; i += 2) {
    final value = int.tryParse(clean.substring(i, i + 2), radix: 16);
    if (value == null) throw ArgumentError('invalid hex string');
    out.add(value);
  }
  return out;
}

/// Lowercase hex of [bytes].
String bytesToHex(List<int> bytes) =>
    bytes.map((b) => (b & 0xff).toRadixString(16).padLeft(2, '0')).join();

/// Base64-decoded bytes.
List<int> base64ToBytes(String text) => base64Decode(text);

/// Base64 of [bytes].
String bytesToBase64(List<int> bytes) => base64Encode(bytes);

/// URL-decodes a query component ('+' becomes space).
String urlDecode(String value) => Uri.decodeQueryComponent(value);

/// URL-encodes a component (space becomes '%20').
String urlEncode(String value) => Uri.encodeComponent(value);

AesCbc _aesCbc(List<int> key, bool padding) {
  final pad = padding ? PaddingAlgorithm.pkcs7 : PaddingAlgorithm.zero;
  switch (key.length) {
    case 16:
      return AesCbc.with128bits(
        macAlgorithm: MacAlgorithm.empty,
        paddingAlgorithm: pad,
      );
    case 24:
      return AesCbc.with192bits(
        macAlgorithm: MacAlgorithm.empty,
        paddingAlgorithm: pad,
      );
    case 32:
      return AesCbc.with256bits(
        macAlgorithm: MacAlgorithm.empty,
        paddingAlgorithm: pad,
      );
  }
  throw ArgumentError('AES key must be 16, 24 or 32 bytes');
}

List<int> _checkIv(List<int> iv) {
  if (iv.length != 16) throw ArgumentError('AES-CBC iv must be 16 bytes');
  return iv;
}

/// AES-CBC encrypts [data] with [key] and [iv]. PKCS7 padding unless
/// [padding] is false (then [data] must be whole blocks).
Future<List<int>> aesCbcEncrypt(
  List<int> data,
  List<int> key,
  List<int> iv, {
  bool padding = true,
}) async {
  final cipher = _aesCbc(key, padding);
  final box = await cipher.encrypt(
    data,
    secretKey: SecretKeyData(key),
    nonce: _checkIv(iv),
  );
  return box.cipherText;
}

/// AES-CBC decrypts [data] with [key] and [iv].
Future<List<int>> aesCbcDecrypt(
  List<int> data,
  List<int> key,
  List<int> iv, {
  bool padding = true,
}) async {
  final cipher = _aesCbc(key, padding);
  final box = SecretBox(data, nonce: _checkIv(iv), mac: Mac.empty);
  return cipher.decrypt(box, secretKey: SecretKeyData(key));
}

/// AES-GCM encrypts [data] with [key] and [iv]; the 16-byte tag is appended
/// to the ciphertext.
Future<List<int>> aesGcmEncrypt(
  List<int> data,
  List<int> key,
  List<int> iv, {
  List<int> aad = const [],
}) async {
  final cipher = _aesGcm(key);
  final box = await cipher.encrypt(
    data,
    secretKey: SecretKeyData(key),
    nonce: _checkGcmIv(iv),
    aad: aad,
  );
  return [...box.cipherText, ...box.mac.bytes];
}

/// AES-GCM decrypts [data] (ciphertext followed by the 16-byte tag) with
/// [key] and [iv].
Future<List<int>> aesGcmDecrypt(
  List<int> data,
  List<int> key,
  List<int> iv, {
  List<int> aad = const [],
}) async {
  if (data.length < 16) {
    throw ArgumentError('AES-GCM data must end with a 16-byte tag');
  }
  final cipher = _aesGcm(key);
  final box = SecretBox(
    data.sublist(0, data.length - 16),
    nonce: _checkGcmIv(iv),
    mac: Mac(data.sublist(data.length - 16)),
  );
  return cipher.decrypt(box, secretKey: SecretKeyData(key), aad: aad);
}

AesGcm _aesGcm(List<int> key) => switch (key.length) {
  16 => AesGcm.with128bits(),
  24 => AesGcm.with192bits(),
  32 => AesGcm.with256bits(),
  _ => throw ArgumentError('AES key must be 16, 24 or 32 bytes'),
};

List<int> _checkGcmIv(List<int> iv) {
  if (iv.isEmpty) throw ArgumentError('AES-GCM nonce must not be empty');
  return iv;
}

/// OpenSSL/CryptoJS EVP_BytesToKey with MD5, returning key bytes followed by
/// iv bytes.
List<int> deriveKeyAndIv(
  List<int> password,
  List<int> salt, {
  int keyLength = 32,
  int ivLength = 16,
  int iterations = 1,
}) {
  if (keyLength < 1 || ivLength < 0 || iterations < 1) {
    throw ArgumentError('invalid key derivation parameters');
  }
  final target = keyLength + ivLength;
  final generated = <int>[];
  var previous = <int>[];
  while (generated.length < target) {
    var digest = md5Bytes(<int>[...previous, ...password, ...salt]);
    for (var i = 1; i < iterations; i++) {
      digest = md5Bytes(digest);
    }
    previous = digest;
    generated.addAll(digest);
  }
  return generated.sublist(0, target);
}

/// Decrypts a CryptoJS AES ciphertext ("Salted__" + salt + ciphertext,
/// base64) with the passphrase [password].
Future<String> cryptoJsDecrypt(String password, String cipherTextBase64) async {
  final raw = base64ToBytes(cipherTextBase64);
  if (raw.length < 16) {
    throw ArgumentError('not a CryptoJS salted ciphertext');
  }
  final header = String.fromCharCodes(raw.sublist(0, 8));
  if (header != 'Salted__') {
    throw ArgumentError('not a CryptoJS salted ciphertext');
  }
  final salt = raw.sublist(8, 16);
  final body = raw.sublist(16);
  final derived = deriveKeyAndIv(utf8.encode(password), salt);
  final clear = await aesCbcDecrypt(
    body,
    derived.sublist(0, 32),
    derived.sublist(32, 48),
  );
  return utf8.decode(clear);
}

/// Encrypts [plainText] in the CryptoJS AES format with [password]. A fixed
/// [salt] (8 bytes) can be passed for deterministic results.
Future<String> cryptoJsEncrypt(
  String password,
  String plainText, {
  List<int>? salt,
}) async {
  final saltBytes =
      salt ?? List<int>.generate(8, (_) => Random.secure().nextInt(256));
  if (saltBytes.length != 8) {
    throw ArgumentError('CryptoJS salt must be 8 bytes');
  }
  final derived = deriveKeyAndIv(utf8.encode(password), saltBytes);
  final encrypted = await aesCbcEncrypt(
    utf8.encode(plainText),
    derived.sublist(0, 32),
    derived.sublist(32, 48),
  );
  final out = <int>[...utf8.encode('Salted__'), ...saltBytes, ...encrypted];
  return bytesToBase64(out);
}
