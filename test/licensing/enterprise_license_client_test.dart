import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:eshok_license_client/eshok_license_client.dart';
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

class _EnterpriseTransport implements LicenseTransport {
  _EnterpriseTransport(this.keyPair);

  final KeyPair keyPair;
  final List<String> paths = [];
  bool rejectVerify = false;

  @override
  Future<Map<String, Object?>> post(
    String path,
    Map<String, Object?> payload,
  ) async {
    paths.add(path);
    if (path == '/api/v1/licenses/verify' && rejectVerify) {
      throw const LicenseClientException('LICENSE_NOT_ACTIVE', 'Revocada.');
    }
    if (path == '/api/v1/licenses/activate-primary' ||
        path == '/api/v1/licenses/join' ||
        path == '/api/v1/licenses/verify') {
      final installationId = payload['installation_id']! as String;
      final now = DateTime.now().toUtc();
      final leasePayload = <String, Object?>{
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
        utf8.encode(canonicalLicenseJson(leasePayload)),
        keyPair: keyPair,
      );
      return {
        'activation_token': List.filled(64, 'A').join(),
        'lease': {
          'algorithm': 'Ed25519',
          'key_id': await _keyId(),
          'payload': leasePayload,
          'signature': base64Url.encode(signature.bytes).replaceAll('=', ''),
        },
      };
    }
    if (path == '/api/v1/licenses/invitations') {
      return {
        'invitation_code': 'INV-23456-23456-23456-23456',
        'branch_id': 'branch-002',
        'branch_code': 'SUC-ABC123',
        'branch_name': payload['branch_name'],
        'expires_at': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
        'expires_hours': payload['expires_hours'],
      };
    }
    throw StateError('Unexpected route: $path');
  }

  Future<String> _keyId() async {
    final publicKey = await keyPair.extractPublicKey() as SimplePublicKey;
    final digest = await Sha256().hash(publicKey.bytes);
    return digest.bytes.take(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}

Future<String> _publicKeyBase64(KeyPair pair) async {
  final key = await pair.extractPublicKey() as SimplePublicKey;
  return base64.encode(key.bytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('activates and renews using only App Manager enterprise routes', () async {
    final algorithm = Ed25519();
    final keyPair = await algorithm.newKeyPair();
    final store = _MemoryStore();
    final transport = _EnterpriseTransport(keyPair);
    final client = EnterpriseLicenseClient(
      baseUrl: 'https://app-manager.example.test',
      trustedPublicKey: await _publicKeyBase64(keyPair),
      store: store,
      transport: transport,
    );

    final activated = await client.activatePrimary(
      licenseKey: 'ESHK-2345-6789-ABCD-EFGH',
      branchName: 'Sucursal principal',
    );
    expect(activated.canUse, isTrue);
    expect(activated.subject, 'Taller de prueba');
    expect(activated.branchRole, 'primary');

    final renewed = await client.validateOnline();
    expect(renewed.canUse, isTrue);
    expect((await client.checkLocal()).canUse, isTrue);
    expect(
      transport.paths,
      [
        '/api/v1/licenses/activate-primary',
        '/api/v1/licenses/verify',
      ],
    );
    expect(transport.paths, isNot(contains('/api/v1/licenses/activate')));
    expect(transport.paths, isNot(contains('/api/v1/licenses/org-001/validate')));
  });

  test('primary device can create a one-time branch invitation', () async {
    final keyPair = await Ed25519().newKeyPair();
    final store = _MemoryStore();
    final transport = _EnterpriseTransport(keyPair);
    final client = EnterpriseLicenseClient(
      baseUrl: 'https://app-manager.example.test',
      trustedPublicKey: await _publicKeyBase64(keyPair),
      store: store,
      transport: transport,
    );

    await client.activatePrimary(
      licenseKey: 'ESHK-2345-6789-ABCD-EFGH',
      branchName: 'Sucursal principal',
    );
    final invitation = await client.createInvitation(
      branchName: 'Sucursal norte',
      expiresHours: 24,
    );

    expect(invitation['invitation_code'], 'INV-23456-23456-23456-23456');
    expect(
      transport.paths,
      [
        '/api/v1/licenses/activate-primary',
        '/api/v1/licenses/invitations',
      ],
    );
  });

  test('keeps an explicit App Manager denial blocked offline', () async {
    final keyPair = await Ed25519().newKeyPair();
    final store = _MemoryStore();
    final transport = _EnterpriseTransport(keyPair);
    final client = EnterpriseLicenseClient(
      baseUrl: 'https://app-manager.example.test',
      trustedPublicKey: await _publicKeyBase64(keyPair),
      store: store,
      transport: transport,
    );
    await client.activatePrimary(
      licenseKey: 'ESHK-2345-6789-ABCD-EFGH',
    );
    transport.rejectVerify = true;

    await expectLater(
      client.validateOnline(),
      throwsA(isA<LicenseClientException>()),
    );
    expect((await client.checkLocal()).status, LicenseStatus.revoked);
  });

  test('rejects an offline lease after device clock rollback', () async {
    final keyPair = await Ed25519().newKeyPair();
    final store = _MemoryStore();
    final client = EnterpriseLicenseClient(
      baseUrl: 'https://app-manager.example.test',
      trustedPublicKey: await _publicKeyBase64(keyPair),
      store: store,
      transport: _EnterpriseTransport(keyPair),
    );
    await client.activatePrimary(
      licenseKey: 'ESHK-2345-6789-ABCD-EFGH',
    );

    final raw = store.values['eshok.enterprise_license.state.v1']!;
    final state = jsonDecode(raw) as Map<String, Object?>;
    state['last_seen_utc'] = DateTime.now().toUtc()
        .add(const Duration(days: 2))
        .toIso8601String();
    await store.write(
      'eshok.enterprise_license.state.v1',
      jsonEncode(state),
    );

    expect((await client.checkLocal()).status, LicenseStatus.clockRollback);
  });

  test('joins an existing company using a one-time invitation route', () async {
    final keyPair = await Ed25519().newKeyPair();
    final store = _MemoryStore();
    final transport = _EnterpriseTransport(keyPair);
    final client = EnterpriseLicenseClient(
      baseUrl: 'https://app-manager.example.test',
      trustedPublicKey: await _publicKeyBase64(keyPair),
      store: store,
      transport: transport,
    );

    final joined = await client.joinWithInvitation(
      invitationCode: 'INV-23456-23456-23456-23456',
    );

    expect(joined.canUse, isTrue);
    expect(transport.paths, ['/api/v1/licenses/join']);
  });
}
