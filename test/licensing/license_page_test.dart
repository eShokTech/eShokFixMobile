import 'package:eshokfix_mobile/licensing/license_config.dart';
import 'package:eshokfix_mobile/licensing/license_page.dart';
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

class _UnusedTransport implements LicenseTransport {
  @override
  Future<Map<String, Object?>> post(
    String path,
    Map<String, Object?> payload,
  ) async {
    throw StateError('Network must not be used by this widget test.');
  }
}

const _fixturePublicKey = 'A6EHv/POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg=';
const _fixtureLicenseSignature =
    'y4bTHO+/FDlM1GfrlQ71VNaAapL6cy30PdJb4Evw6Ks3Qx5hzj6P+Og2Ob7tJaEyPS4dE2N8ZFFuip+UChYIAA==';
const _fixtureReceiptSignature =
    'DihbGeqQjbWheQfcuiBAQ1zieF60vQe3Aex5cMUx8TfeR1W0FNpfPZFcBAUgV2zGQMJ2AXekDPk90kQ9NF4KBA==';
const _fixtureActivationCode = '2345-6789-ABCD-EFGH';
const _fixtureActivationToken =
    'fixture-activation-token-012345678901234567890123456789';
const _fixtureInstallationId = '8f14e45f-ea6d-4a2f-9c31-7a6b5d4e3f20';
const _fixtureLicenseId = 'lic-test-0001';

final _fixtureLicenseDocument = <String, Object?>{
  'schema_version': 1,
  'license_id': _fixtureLicenseId,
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

final _fixtureReceipt = <String, Object?>{
  'schema_version': 1,
  'document_type': 'license_validation_receipt',
  'license_id': _fixtureLicenseId,
  'activation_id': 'activation-test-001',
  'installation_id': _fixtureInstallationId,
  'validated_at': '2026-12-01T00:00:00+00:00',
  'offline_valid_until': '2026-12-08T00:00:00+00:00',
  'key_id': '56475aa75463474c',
};

Map<String, Object?> _fixtureActivationResponse() => {
  'license_id': _fixtureLicenseId,
  'activation_id': 'activation-test-001',
  'activation_token': _fixtureActivationToken,
  'license_document': _fixtureLicenseDocument,
  'signature': _fixtureLicenseSignature,
  'public_key': _fixturePublicKey,
  'validation_receipt': _fixtureReceipt,
  'receipt_signature': _fixtureReceiptSignature,
  'server_validated_at': '2026-12-01T00:00:00+00:00',
  'offline_valid_until': '2026-12-08T00:00:00+00:00',
};

Map<String, Object?> _fixtureValidationResponse() => {
  'valid': true,
  'status': 'active',
  'license_id': _fixtureLicenseId,
  'license_document': _fixtureLicenseDocument,
  'signature': _fixtureLicenseSignature,
  'public_key': _fixturePublicKey,
  'validation_receipt': _fixtureReceipt,
  'receipt_signature': _fixtureReceiptSignature,
  'server_validated_at': '2026-12-01T00:00:00+00:00',
  'offline_valid_until': '2026-12-08T00:00:00+00:00',
};

class _LicenseTransport implements LicenseTransport {
  Map<String, Object?> activation = _fixtureActivationResponse();
  Map<String, Object?> validation = _fixtureValidationResponse();
  final List<(String, Map<String, Object?>)> requests = [];

  @override
  Future<Map<String, Object?>> post(
    String path,
    Map<String, Object?> payload,
  ) async {
    requests.add((path, Map<String, Object?>.from(payload)));
    if (path.endsWith('/activate')) return activation;
    if (path.endsWith('/validate')) return validation;
    throw StateError('Unexpected license route: $path');
  }
}

void main() {
  testWidgets('license page renders activation and verification controls', (
    tester,
  ) async {
    final store = _MemoryStore();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EShokLicensePage(
            store: store,
            clientFactory: ({
              required String baseUrl,
              required LicenseKeyValueStore store,
            }) {
              return LicenseClient(
                baseUrl: baseUrl,
                productCode: eShokLicenseProductCode,
                trustedPublicKey: eShokLicenseTrustedPublicKey,
                store: store,
                transport: _UnusedTransport(),
              );
            },
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Licenciamiento'), findsOneWidget);
    expect(find.text('Activar este dispositivo'), findsOneWidget);
    expect(find.text('SIN ACTIVAR'), findsOneWidget);
    expect(find.byKey(const Key('license.server_url')), findsNothing);
    expect(find.byKey(const Key('license.license_key')), findsOneWidget);
    expect(find.byKey(const Key('license.license_id')), findsNothing);
    expect(find.byKey(const Key('license.activation_code')), findsNothing);
    expect(find.byKey(const Key('license.server_url')), findsOneWidget);
    expect(find.text('Validar online'), findsOneWidget);
    expect(find.text('Comprobar offline'), findsOneWidget);

    final activationField = tester.widget<TextField>(
      find.byKey(const Key('license.license_key')),
    );
    expect(activationField.obscureText, isTrue);
    expect(activationField.enableSuggestions, isFalse);
  });

  testWidgets('activation verifies signatures and clears the pasted code', (
    tester,
  ) async {
    final store = _MemoryStore();
    await store.write(
      'eshok.license.installation_id.v1',
      _fixtureInstallationId,
    );
    final transport = _LicenseTransport();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EShokLicensePage(
            store: store,
            clientFactory: ({
              required String baseUrl,
              required LicenseKeyValueStore store,
            }) {
              return LicenseClient(
                baseUrl: baseUrl,
                productCode: eShokLicenseProductCode,
                trustedPublicKey: _fixturePublicKey,
                store: store,
                transport: transport,
                clock: () => DateTime.utc(2026, 12, 1, 0, 1),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('license.license_key')),
      _fixtureActivationCode,
    );
    await tester.tap(find.text('Activar licencia'));
    await tester.pumpAndSettle();

    expect(find.text('ACTIVA'), findsOneWidget);
    expect(find.text('Técnico Pérez'), findsOneWidget);
    expect(find.text(_fixtureLicenseId), findsNothing);

    final codeField = tester.widget<TextField>(
      find.byKey(const Key('license.license_key')),
    );
    expect(codeField.controller!.text, isEmpty);

    final savedData = store.values.values.join('\\n');
    expect(savedData, contains(_fixtureActivationToken));
    expect(savedData, isNot(contains(_fixtureActivationCode)));
    expect(
      transport.requests.single.$2['license_key'],
      '23456789ABCDEFGH',
    );
  });

  testWidgets('online revocation is reflected and persists offline', (
    tester,
  ) async {
    final store = _MemoryStore();
    await store.write(
      'eshok.license.installation_id.v1',
      _fixtureInstallationId,
    );
    final transport = _LicenseTransport();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EShokLicensePage(
            store: store,
            clientFactory: ({
              required String baseUrl,
              required LicenseKeyValueStore store,
            }) {
              return LicenseClient(
                baseUrl: baseUrl,
                productCode: eShokLicenseProductCode,
                trustedPublicKey: _fixturePublicKey,
                store: store,
                transport: transport,
                clock: () => DateTime.utc(2026, 12, 1, 0, 1),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('license.license_id')),
      _fixtureLicenseId,
    );
    await tester.enterText(
      find.byKey(const Key('license.activation_code')),
      _fixtureActivationCode,
    );
    await tester.tap(find.text('Activar licencia'));
    await tester.pumpAndSettle();

    transport.validation = {
      'valid': false,
      'status': 'revoked',
      'license_id': _fixtureLicenseId,
    };
    await tester.tap(find.text('Validar online'));
    await tester.pumpAndSettle();

    expect(find.text('REVOCADA'), findsOneWidget);
    await tester.tap(find.text('Comprobar offline'));
    await tester.pumpAndSettle();
    expect(find.text('REVOCADA'), findsOneWidget);
  });

}
