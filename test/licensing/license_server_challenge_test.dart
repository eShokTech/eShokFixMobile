import 'dart:convert';

import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore implements LicenseKeyValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

Object? _sortJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return {
      for (final key in keys) key: _sortJson(value[key]),
    };
  }
  if (value is List) {
    return value.map(_sortJson).toList();
  }
  return value;
}

String _canonicalJson(Map<String, Object?> value) {
  return jsonEncode(_sortJson(value));
}

class _ChallengeTransport implements LicenseTransport {
  _ChallengeTransport(this.keyPair, this.publicKey);

  final KeyPair keyPair;
  final SimplePublicKey publicKey;

  @override
  Future<Map<String, Object?>> post(
    String path,
    Map<String, Object?> payload,
  ) async {
    if (path != '/api/v1/licensing/challenge') {
      throw StateError('Unexpected route: $path');
    }

    final publicBytes = publicKey.bytes;
    final digest = await Sha256().hash(publicBytes);
    final keyId = digest.bytes
        .take(8)
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    final challenge = <String, Object?>{
      'schema_version': 1,
      'document_type': 'license_server_challenge',
      'nonce': payload['nonce'],
      'issued_at': DateTime.now().toUtc().toIso8601String(),
      'key_id': keyId,
    };
    final signature = await Ed25519().sign(
      utf8.encode(_canonicalJson(challenge)),
      keyPair: keyPair,
    );
    return {
      'challenge': challenge,
      'signature': base64Encode(signature.bytes),
      'public_key': base64Encode(publicBytes),
    };
  }
}

void main() {
  test('server challenge verifies only with the pinned Ed25519 key', () async {
    final algorithm = Ed25519();
    final keyPair = await algorithm.newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    final store = _MemoryStore();

    final client = LicenseClient(
      baseUrl: 'https://license.example.test',
      productCode: 'eshokfix',
      trustedPublicKey: base64Encode(publicKey.bytes),
      store: store,
      transport: _ChallengeTransport(keyPair, publicKey),
    );

    await expectLater(client.verifyServer(), completes);
  });

  test('remote cleartext HTTP is rejected before sending license data', () {
    expect(
      () => LicenseClient(
        baseUrl: 'http://license.example.test',
        productCode: 'eshokfix',
        trustedPublicKey: base64Encode(List<int>.filled(32, 1)),
        store: _MemoryStore(),
      ),
      throwsArgumentError,
    );
  });
}
