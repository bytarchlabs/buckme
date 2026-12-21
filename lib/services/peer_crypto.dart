// End-to-end encryption for BuckMe peer messages.
//
// Every device has a long-lived X25519 identity key pair, generated once and
// stored in the app's private files directory (mode-protected by Android from
// other apps; see the note at the bottom for what this does and doesn't give).
//
// Two peers derive the same shared secret with X25519, stretch it with
// HKDF-SHA256, and use it as an AES-GCM key. Every message carries a fresh
// 96-bit nonce, so a captured ciphertext is useless without the private key.
// The scheme is "static-static" ECDH: no round trips, no server, no trust in
// the signaling server (PeerJS only ever sees ciphertext).
//
// Forward secrecy: not provided by static-static ECDH. If a private key is
// leaked, past messages to that identity can be decrypted. This is the
// trade-off for zero-interaction key exchange; ratcheting is a later phase.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';

/// One device's identity: an X25519 key pair plus the helper to talk to peers.
class PeerIdentity {
  PeerIdentity._(this._keyPair, this.publicKeyRaw);

  final SimpleKeyPair _keyPair;

  /// Raw 32-byte public key (what we share with friends).
  final Uint8List publicKeyRaw;

  static PeerIdentity? _instance;

  /// Tests (and only tests) reset the cached identity.
  static void resetForTest() => _instance = null;

  /// Loads this device's identity, creating the key pair on first run.
  static Future<PeerIdentity> instance() async {
    final existing = _instance;
    if (existing != null) return existing;
    final stored = await _loadKeyPair();
    final pair = stored ?? await _generateAndStore();
    final raw = await pair.extractPublicKeyBytes();
    final identity = PeerIdentity._(pair, Uint8List.fromList(raw));
    _instance = identity;
    return identity;
  }

  static Future<SimpleKeyPair?> _loadKeyPair() async {
    try {
      final dir = await _keyDirectory();
      final privFile = File('${dir.path}/identity.key');
      final pubFile = File('${dir.path}/identity.pub');
      if (!await privFile.exists() || !await pubFile.exists()) return null;
      final priv = base64Decode(await privFile.readAsString());
      final pub = base64Decode(await pubFile.readAsString());
      if (priv.length != 32 || pub.length != 32) return null;
      return SimpleKeyPairData(
        priv,
        publicKey: SimplePublicKey(pub, type: KeyPairType.x25519),
        type: KeyPairType.x25519,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<SimpleKeyPair> _generateAndStore() async {
    final algorithm = X25519();
    final newPair = await algorithm.newKeyPair();
    final priv = await newPair.extractPrivateKeyBytes();
    final pub = await newPair.extractPublicKeyBytes();
    final dir = await _keyDirectory();
    // Private key never leaves this directory; Android keeps app-private
    // files unreadable to other apps and to the user without root.
    await File('${dir.path}/identity.key')
        .writeAsString(base64Encode(priv), mode: FileMode.writeOnly);
    await File('${dir.path}/identity.pub')
        .writeAsString(base64Encode(pub.bytes), mode: FileMode.writeOnly);
    return newPair;
  }

  static Future<Directory> _keyDirectory() async {
    final base = await _supportDirectory();
    final dir = Directory('${base.path}/keys');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// The app's support directory (injected in tests, path_provider in the app).
  static Directory? _supportDirOverride;

  /// Tests (and only tests) inject the real app directory.
  static set supportDirectoryOverride(Directory? dir) => _supportDirOverride = dir;

  static Future<Directory> _supportDirectory() async {
    final override = _supportDirOverride;
    if (override != null) return override;
    final base = await getApplicationSupportDirectory();
    return Directory(base.path);
  }

  /// Our public key, base64 (what goes into invite links and hello messages).
  String get publicKeyBase64 => base64Encode(publicKeyRaw);

  /// Derives the AES-GCM key shared with [peerPublicKeyBase64].
  Future<SecretKey> sharedKey(String peerPublicKeyBase64) async {
    final peerRaw = base64Decode(peerPublicKeyBase64);
    if (peerRaw.length != 32) throw ArgumentError('bad peer key length');
    final algorithm = X25519();
    final shared = await algorithm.sharedSecretKey(
      keyPair: _keyPair,
      remotePublicKey: SimplePublicKey(peerRaw, type: KeyPairType.x25519),
    );
    // HKDF-SHA256 stretches the raw X25519 output into a uniform AES key.
    final kdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    return kdf.deriveKey(
      secretKey: shared,
      nonce: const [],
      info: utf8.encode('buckme-peer-v1'),
    );
  }
}

/// One encrypted message between two peers.
class SealedMessage {
  SealedMessage({
    required this.nonce,
    required this.ciphertext,
    required this.mac,
  });

  /// 96-bit AES-GCM nonce (fresh per message, never reused with a key).
  final Uint8List nonce;

  /// AES-GCM ciphertext.
  final Uint8List ciphertext;

  /// 128-bit GCM authentication tag.
  final Uint8List mac;

  /// Wire format: base64 fields inside a small map.
  Map<String, dynamic> toWire() => {
        'n': base64Encode(nonce),
        'c': base64Encode(ciphertext),
        'm': base64Encode(mac),
      };

  static SealedMessage? fromWire(Map<String, dynamic> map) {
    try {
      final n = base64Decode(map['n']?.toString() ?? '');
      final c = base64Decode(map['c']?.toString() ?? '');
      final m = base64Decode(map['m']?.toString() ?? '');
      if (n.length != 12 || c.isEmpty || m.length != 16) return null;
      return SealedMessage(
        nonce: Uint8List.fromList(n),
        ciphertext: Uint8List.fromList(c),
        mac: Uint8List.fromList(m),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Encrypts and decrypts peer payloads with the derived shared key.
class PeerCrypto {
  PeerCrypto._();

  static const AesGcm _aes = AesGcm.with256bits();

  /// Encrypts [plaintext] (a JSON string) with [key].
  static Future<SealedMessage> seal(String plaintext, SecretKey key) async {
    final nonce = _aes.newNonce();
    final box = await _aes.encrypt(
      utf8.encode(plaintext),
      secretKey: key,
      nonce: nonce,
    );
    return SealedMessage(
      nonce: Uint8List.fromList(nonce),
      ciphertext: Uint8List.fromList(box.cipherText),
      mac: Uint8List.fromList(box.mac.bytes),
    );
  }

  /// Decrypts [sealed] with [key]. Null when tampered or not for us.
  static Future<String?> open(SealedMessage sealed, SecretKey key) async {
    try {
      final clear = await _aes.decrypt(
        SecretBox(
          sealed.ciphertext,
          nonce: sealed.nonce,
          mac: Mac(sealed.mac),
        ),
        secretKey: key,
      );
      return utf8.decode(clear);
    } catch (_) {
      return null;
    }
  }
}
