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
    expect(find.byKey(const Key('license.server_url')), findsOneWidget);
    expect(find.byKey(const Key('license.license_id')), findsOneWidget);
    expect(find.byKey(const Key('license.activation_code')), findsOneWidget);
    expect(find.text('Validar online'), findsOneWidget);
    expect(find.text('Comprobar offline'), findsOneWidget);

    final activationField = tester.widget<TextField>(
      find.byKey(const Key('license.activation_code')),
    );
    expect(activationField.obscureText, isTrue);
    expect(activationField.enableSuggestions, isFalse);
  });
}
