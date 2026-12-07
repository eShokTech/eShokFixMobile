import 'package:eshokfix_mobile/licensing/license_config.dart';
import 'package:eshokfix_mobile/licensing/license_gate.dart';
import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter/material.dart';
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

const _publicKey = 'A6EHv/POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg=';
const _licenseSignature =
    'y4bTHO+/FDlM1GfrlQ71VNaAapL6cy30PdJb4Evw6Ks3Qx5hzj6P+Og2Ob7tJaEyPS4dE2N8ZFFuip+UChYIAA==';
const _receiptSignature =
    'DihbGeqQjbWheQfcuiBAQ1zieF60vQe3Aex5cMUx8TfeR1W0FNpfPZFcBAUgV2zGQMJ2AXekDPk90kQ9NF4KBA==';
const _key = '2345-6789-ABCD-EFGH';
const _token = 'fixture-activation-token-012345678901234567890123456789';
const _installation = '8f14e45f-ea6d-4a2f-9c31-7a6b5d4e3f20';
const _licenseId = 'lic-test-0001';

final _document = <String, Object?>{
  'schema_version': 1,
  'license_id': _licenseId,
  'product_code': 'eshokfix',
  'product_name': 'eShokFix',
  'subject': 'Técnico Pérez',
  'permissions': ['use', 'updates'],
  'max_activations': 2,
  'issued_at': '2026-12-01T00:00:00+00:00',
  'not_before': '2026-11-30T00:00:00+00:00',
  'expires_at': '2027-12-01T00:00:00+00:00',
  'offline_grace_days': 7,
  'key_id': '56475aa75463474c',
};

final _receipt = <String, Object?>{
  'schema_version': 1,
  'document_type': 'license_validation_receipt',
  'license_id': _licenseId,
  'activation_id': 'activation-test-001',
  'installation_id': _installation,
  'validated_at': '2026-12-01T00:00:00+00:00',
  'offline_valid_until': '2026-12-08T00:00:00+00:00',
  'key_id': '56475aa75463474c',
};

Map<String, Object?> _activation() => {
  'license_id': _licenseId,
  'activation_id': 'activation-test-001',
  'activation_token': _token,
  'license_document': _document,
  'signature': _licenseSignature,
  'public_key': _publicKey,
  'validation_receipt': _receipt,
  'receipt_signature': _receiptSignature,
  'server_validated_at': '2026-12-01T00:00:00+00:00',
  'offline_valid_until': '2026-12-08T00:00:00+00:00',
};

Map<String, Object?> _validation() => {
  'valid': true,
  'status': 'active',
  'license_id': _licenseId,
  'license_document': _document,
  'signature': _licenseSignature,
  'public_key': _publicKey,
  'validation_receipt': _receipt,
  'receipt_signature': _receiptSignature,
  'server_validated_at': '2026-12-01T00:00:00+00:00',
  'offline_valid_until': '2026-12-08T00:00:00+00:00',
};

class _Transport implements LicenseTransport {
  Map<String, Object?> validation = _validation();
  final List<String> calls = [];

  @override
  Future<Map<String, Object?>> post(
    String path,
    Map<String, Object?> payload,
  ) async {
    calls.add(path);
    if (path == '/api/v1/licenses/activate') return _activation();
    if (path.endsWith('/validate')) return validation;
    throw StateError('Unexpected route: $path');
  }
}

LicenseClient _client(LicenseKeyValueStore store, _Transport transport) {
  return LicenseClient(
    baseUrl: 'http://127.0.0.1:8787',
    productCode: eShokLicenseProductCode,
    trustedPublicKey: _publicKey,
    store: store,
    transport: transport,
    clock: () => DateTime.utc(2026, 12, 1, 0, 1),
  );
}

void main() {
  test('module restrictions only apply when explicitly signed', () {
    const legacy = LicenseCheckResult(status: LicenseStatus.active);
    expect(legacy.hasModuleEntitlements, isFalse);
    expect(legacy.allowsModule('pos'), isTrue);
    expect(legacy.allowsModule('inventory'), isTrue);

    const restricted = LicenseCheckResult(
      status: LicenseStatus.active,
      features: ['lectura.sync', 'module.pos', 'module.orders'],
    );
    expect(restricted.hasModuleEntitlements, isTrue);
    expect(restricted.allowsModule('pos'), isTrue);
    expect(restricted.allowsModule('orders'), isTrue);
    expect(restricted.allowsModule('inventory'), isFalse);
  });

  testWidgets('workshop is blocked when the device has no license', (tester) async {
    final store = _MemoryStore();
    final transport = _Transport();

    await tester.pumpWidget(
      MaterialApp(
        home: LicenseGate(
          store: store,
          clientFactory: ({required baseUrl, required store}) =>
              _client(store, transport),
          builder: (_, _) => const Scaffold(
            body: Center(child: Text('TALLER DESBLOQUEADO')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TALLER DESBLOQUEADO'), findsNothing);
    expect(find.text('Licenciamiento'), findsOneWidget);
    expect(find.byKey(const Key('license.license_key')), findsOneWidget);
  });

  testWidgets('workshop unlocks after a valid signed license is activated', (
    tester,
  ) async {
    final store = _MemoryStore();
    await store.write('eshok.license.installation_id.v1', _installation);
    final transport = _Transport();

    await _client(store, transport).activateWithLicenseKey(licenseKey: _key);

    await tester.pumpWidget(
      MaterialApp(
        home: LicenseGate(
          store: store,
          clientFactory: ({required baseUrl, required store}) =>
              _client(store, transport),
          builder: (_, _) => const Scaffold(
            body: Center(child: Text('TALLER DESBLOQUEADO')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TALLER DESBLOQUEADO'), findsOneWidget);
    expect(transport.calls, contains('/api/v1/licenses/$_licenseId/validate'));
  });

  testWidgets('online revocation locks the workshop again', (tester) async {
    final store = _MemoryStore();
    await store.write('eshok.license.installation_id.v1', _installation);
    final transport = _Transport();

    await _client(store, transport).activateWithLicenseKey(licenseKey: _key);
    transport.validation = {
      'valid': false,
      'status': 'revoked',
      'license_id': _licenseId,
    };

    await tester.pumpWidget(
      MaterialApp(
        home: LicenseGate(
          store: store,
          clientFactory: ({required baseUrl, required store}) =>
              _client(store, transport),
          builder: (_, _) => const Scaffold(
            body: Center(child: Text('TALLER DESBLOQUEADO')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TALLER DESBLOQUEADO'), findsNothing);
    expect(find.text('Licenciamiento'), findsOneWidget);
    expect(find.text('REVOCADA'), findsOneWidget);
  });
}
