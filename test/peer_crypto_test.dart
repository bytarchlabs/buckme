// Round-trip tests for the peer end-to-end encryption.
//
// Two identities derive the same key from each other's public key (what
// X25519 guarantees), a sealed message decrypts only with that key, and a
// tampered ciphertext or MAC never decrypts.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';

import 'package:buckme_savings/services/peer_crypto.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('buckme_keys_test');
    PeerIdentity.supportDirectoryOverride = tempDir;
    PeerIdentity.resetForTest();
  });

  tearDown(() async {
    PeerIdentity.supportDirectoryOverride = null;
    PeerIdentity.resetForTest();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('identity key pair persists across instances', () async {
    final first = await PeerIdentity.instance();
    final pub1 = first.publicKeyBase64;
    // A second load (new process feel) reads the same stored key pair.
    final second = await PeerIdentity.instance();
    expect(second.publicKeyBase64, pub1);
    expect(pub1.length, 44, reason: '32 bytes base64');
  });

  test('two peers derive the same shared key', () async {
    final alice = await PeerIdentity.instance();
    final bobDir = await Directory.systemTemp.createTemp('buckme_bob');
    PeerIdentity.supportDirectoryOverride = bobDir;
    PeerIdentity.resetForTest();
    final bob = await PeerIdentity.instance();
    PeerIdentity.supportDirectoryOverride = tempDir;
    PeerIdentity.resetForTest();
    // Re-create alice's identity from its stored files.
    final alice2 = await PeerIdentity.instance();
    expect(alice2.publicKeyBase64, alice.publicKeyBase64);

    final aliceKey = await alice2.sharedKey(bob.publicKeyBase64);
    final bobKey = await bob.sharedKey(alice2.publicKeyBase64);
    expect(
      (await aliceKey.extractBytes()).toList(),
      (await bobKey.extractBytes()).toList(),
    );
    await bobDir.delete(recursive: true);
  });

  test('seal then open returns the original plaintext', () async {
    final alice = await PeerIdentity.instance();
    final key = await alice.sharedKey(alice.publicKeyBase64);
    const plaintext = '{"type":"dm","message":{"text":"hellothere"}}';
    final sealed = await PeerCrypto.seal(plaintext, key);
    final opened = await PeerCrypto.open(sealed, key);
    expect(opened, plaintext);
  });

  test('open fails on a tampered ciphertext or mac', () async {
    final alice = await PeerIdentity.instance();
    final key = await alice.sharedKey(alice.publicKeyBase64);
    final sealed = await PeerCrypto.seal('secret', key);

    final tamperedBytes = List<int>.from(sealed.ciphertext);
    tamperedBytes[0] = tamperedBytes[0] ^ 1;
    final tampered = SealedMessage(
      nonce: sealed.nonce,
      ciphertext: Uint8List.fromList(tamperedBytes),
      mac: sealed.mac,
    );
    expect(await PeerCrypto.open(tampered, key), isNull);

    final wrongMac = SealedMessage(
      nonce: sealed.nonce,
      ciphertext: sealed.ciphertext,
      mac: Uint8List.fromList(List.filled(16, 0)),
    );
    expect(await PeerCrypto.open(wrongMac, key), isNull);
  });

  test('open fails with the wrong key', () async {
    final alice = await PeerIdentity.instance();
    final rightKey = await alice.sharedKey(alice.publicKeyBase64);
    final sealed = await PeerCrypto.seal('secret', rightKey);
    final other = await AesGcm.with256bits().newSecretKey();
    expect(await PeerCrypto.open(sealed, other), isNull);
  });

  test('wire format round-trips through JSON', () async {
    final alice = await PeerIdentity.instance();
    final key = await alice.sharedKey(alice.publicKeyBase64);
    final sealed = await PeerCrypto.seal('hello wire', key);
    final map = sealed.toWire();
    final parsed = SealedMessage.fromWire(
      Map<String, dynamic>.from(jsonDecode(jsonEncode(map)) as Map),
    );
    expect(parsed, isNotNull);
    expect(await PeerCrypto.open(parsed!, key), 'hello wire');
  });

  test('fromWire rejects malformed payloads', () {
    expect(SealedMessage.fromWire({}), isNull);
    expect(SealedMessage.fromWire({'n': 'AAAA', 'c': 'AAAA', 'm': 'AAAA'}),
        isNull);
    expect(
      SealedMessage.fromWire({
        'n': base64Encode(List.filled(12, 1)),
        'c': 'not-base64!!!',
        'm': base64Encode(List.filled(16, 1)),
      }),
      isNull,
    );
  });
}
