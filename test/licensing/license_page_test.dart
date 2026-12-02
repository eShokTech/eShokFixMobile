import 'package:eshokfix_mobile/licensing/license_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'enterprise_test_support.dart';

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

    final licenseList = find.byType(ListView);
    await tester.scrollUntilVisible(
      find.text('Activar equipo principal'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Activar equipo principal'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Validar online'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Validar online'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Comprobar offline'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Comprobar offline'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('license.server_url')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('license.server_url')), findsOneWidget);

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
    await tester.tap(find.text('Activar equipo principal'));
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

    await tester.scrollUntilVisible(
      find.text('Validar online'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Validar online'));
    await tester.pumpAndSettle();
    expect(find.text('REVOCADA'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Comprobar offline'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Comprobar offline'));
    await tester.pumpAndSettle();
    expect(find.text('REVOCADA'), findsOneWidget);
  });
}
