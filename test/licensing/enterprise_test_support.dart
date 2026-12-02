import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:eshok_license_client/eshok_license_client.dart';

class TestMemoryLicenseStore implements LicenseKeyValueStore {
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

class TestEnterpriseTransport implements LicenseTransport {
  TestEnterpriseTransport(this.keyPair);

  final KeyPair keyPair;
  final List<String> calls = [];
  bool rejectVerify = false;

  @override
  Future<Map<String, Object?>> post(
    String path,
    Map<String, Object?> payload,
  ) async {
    calls.add(path);
    if (path == '/api/v1/licenses/verify' && rejectVerify) {
      throw const LicenseClientException(
        'LICENSE_NOT_ACTIVE',
        'App Manager informó que la licencia ya no está activa.',
      );
    }
    if (path == '/api/v1/licenses/activate-primary' ||
        path == '/api/v1/licenses/join' ||
        path == '/api/v1/licenses/verify') {
      final installationId = payload['installation_id']! as String;
      return _signedResponse(installationId);
    }
    if (path == '/api/v1/licenses/invitations') {
      return {
        'invitation_code': 'INV-23456-23456-23456-23456',
        'branch_id': 'branch-002',
        'branch_code': 'SUC-ABC123',
        'branch_name': payload['branch_name'],
        'expires_at': DateTime.now().toUtc()
            .add(const Duration(hours: 24))
            .toIso8601String(),
        'expires_hours': payload['expires_hours'],
      };
    }
    throw StateError('Unexpected route: $path');
  }

  Future<Map<String, Object?>> _signedResponse(String installationId) async {
    final now = DateTime.now().toUtc();
    final payload = <String, Object?>{
      'schema_version': 1,
      'document_type': 'eshok_enterprise_device_lease',
      'product': 'eshokfix',
      'organization_id': 'org-001',
      'organization_name': 'Taller de prueba',
      'license_id': 'org-001',
      'branch_id': 'branch-001',
      'branch_code': 'PRI-ABC123',
      'branch_name': 'Sucursal principal',
      'branch_role': 'primary',
      'device_id': 'device-001',
      'device_label': 'eShokFix Mobile',
      'device_fingerprint': installationId,
      'installation_id': installationId,
      'branch_limit': 2,
      'devices_per_branch': 2,
      'license_expires_at': null,
      'issued_at': now.toIso8601String(),
      'expires_at': now.add(const Duration(days: 9)).toIso8601String(),
      'check_interval_days': 8,
    };
    final signature = await Ed25519().sign(
      utf8.encode(canonicalLicenseJson(payload)),
      keyPair: keyPair,
    );
    final publicKey = await keyPair.extractPublicKey() as SimplePublicKey;
    final digest = await Sha256().hash(publicKey.bytes);
    final keyId = digest.bytes
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return {
      'activation_token': List.filled(64, 'A').join(),
      'lease': {
        'algorithm': 'Ed25519',
        'key_id': keyId,
        'payload': payload,
        'signature': base64Url.encode(signature.bytes).replaceAll('=', ''),
      },
    };
  }
}

class TestEnterpriseFixture {
  TestEnterpriseFixture._(this.keyPair, this.publicKey, this.store, this.transport);

  final KeyPair keyPair;
  final String publicKey;
  final TestMemoryLicenseStore store;
  final TestEnterpriseTransport transport;

  static Future<TestEnterpriseFixture> create() async {
    final keyPair = await Ed25519().newKeyPair();
    final public = await keyPair.extractPublicKey() as SimplePublicKey;
    return TestEnterpriseFixture._(
      keyPair,
      base64.encode(public.bytes),
      TestMemoryLicenseStore(),
      TestEnterpriseTransport(keyPair),
    );
  }

  EnterpriseLicenseClient client({LicenseKeyValueStore? store}) {
    return EnterpriseLicenseClient(
      baseUrl: 'https://app-manager.example.test',
      trustedPublicKey: publicKey,
      store: store ?? this.store,
      transport: transport,
    );
  }

  Future<void> activatePrimary() async {
    await client().activatePrimary(
      licenseKey: 'ESHK-2345-6789-ABCD-EFGH',
      branchName: 'Sucursal principal',
    );
  }
}
