import 'package:eshokfix_mobile/licensing/license_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'enterprise_test_support.dart';

Future<void> _scrollTo(
  WidgetTester tester,
  Finder target, {
  required double delta,
}) async {
  final scrollable = find.byType(Scrollable).first;
  await tester.scrollUntilVisible(
    target,
    delta,
    scrollable: scrollable,
    maxScrolls: 40,
  );
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('license page renders enterprise activation and remote controls', (
    tester,
  ) async {
    final fixture = await TestEnterpriseFixture.create();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EShokLicensePage(
            store: fixture.store,
            clientFactory: ({required baseUrl, required store}) =>
                fixture.client(store: store),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Licenciamiento'), findsOneWidget);
    expect(find.text('Activar este dispositivo'), findsOneWidget);
    expect(find.text('SIN ACTIVAR'), findsOneWidget);
    expect(find.byKey(const Key('license.license_key')), findsOneWidget);
    expect(find.byKey(const Key('license.branch_name')), findsOneWidget);
    expect(find.byKey(const Key('license.invitation_code')), findsOneWidget);
    final activationField = tester.widget<TextField>(
      find.byKey(const Key('license.license_key')),
    );
    expect(activationField.obscureText, isTrue);
    expect(activationField.enableSuggestions, isFalse);

    final serverUrl = find.byKey(const Key('license.server_url'));
    await _scrollTo(tester, serverUrl, delta: 350);
    expect(serverUrl, findsOneWidget);
  });

  testWidgets('primary activation stores and verifies the signed enterprise lease', (
    tester,
  ) async {
    final fixture = await TestEnterpriseFixture.create();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EShokLicensePage(
            store: fixture.store,
            clientFactory: ({required baseUrl, required store}) =>
                fixture.client(store: store),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('license.license_key')),
      'ESHK-2345-6789-ABCD-EFGH',
    );
    final activateButton = find.text('Activar equipo principal');
    await _scrollTo(tester, activateButton, delta: 250);
    await tester.tap(activateButton);
    await tester.pumpAndSettle();

    expect(find.text('ACTIVA'), findsOneWidget);
    expect(find.text('Taller de prueba'), findsOneWidget);

    final codeField = tester.widget<TextField>(
      find.byKey(const Key('license.license_key')),
    );
    expect(codeField.controller!.text, isEmpty);

    final savedData = fixture.store.values.values.join('\\n');
    expect(savedData, contains(List.filled(64, 'A').join()));
    expect(savedData, isNot(contains('ESHK-2345-6789-ABCD-EFGH')));
    expect(
      fixture.transport.calls,
      contains('/api/v1/licenses/activate-primary'),
    );
    expect(
      fixture.transport.calls,
      isNot(contains('/api/v1/licenses/activate')),
    );
  });

  testWidgets('explicit online revocation remains blocked offline', (
    tester,
  ) async {
    final fixture = await TestEnterpriseFixture.create();
    await fixture.activatePrimary();
    fixture.transport.rejectVerify = true;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EShokLicensePage(
            store: fixture.store,
            clientFactory: ({required baseUrl, required store}) =>
                fixture.client(store: store),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final validateOnline = find.text('Validar online');
    await _scrollTo(tester, validateOnline, delta: 350);
    await tester.tap(validateOnline);
    await tester.pumpAndSettle();

    final revokedStatus = find.text('REVOCADA');
    await _scrollTo(tester, revokedStatus, delta: -350);
    expect(revokedStatus, findsOneWidget);

    final checkOffline = find.text('Comprobar offline');
    await _scrollTo(tester, checkOffline, delta: 350);
    await tester.tap(checkOffline);
    await tester.pumpAndSettle();

    await _scrollTo(tester, revokedStatus, delta: -350);
    expect(revokedStatus, findsOneWidget);
  });
}
