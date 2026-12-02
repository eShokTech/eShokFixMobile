import 'package:eshokfix_mobile/licensing/license_gate.dart';
import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'enterprise_test_support.dart';

void main() {
  testWidgets('workshop is blocked when the device has no enterprise license', (
    tester,
  ) async {
    final fixture = await TestEnterpriseFixture.create();

    await tester.pumpWidget(
      MaterialApp(
        home: LicenseGate(
          store: fixture.store,
          clientFactory: ({required baseUrl, required store}) =>
              fixture.client(store: store),
          builder: (_) => const Scaffold(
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

  testWidgets('workshop unlocks after App Manager issues a signed lease', (
    tester,
  ) async {
    final fixture = await TestEnterpriseFixture.create();
    await fixture.activatePrimary();

    await tester.pumpWidget(
      MaterialApp(
        home: LicenseGate(
          store: fixture.store,
          clientFactory: ({required baseUrl, required store}) =>
              fixture.client(store: store),
          builder: (_) => const Scaffold(
            body: Center(child: Text('TALLER DESBLOQUEADO')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TALLER DESBLOQUEADO'), findsOneWidget);
    expect(fixture.transport.calls, contains('/api/v1/licenses/verify'));
    expect(
      fixture.transport.calls,
      isNot(contains('/api/v1/licenses/activate')),
    );
  });

  testWidgets('an explicit App Manager revocation locks the workshop', (
    tester,
  ) async {
    final fixture = await TestEnterpriseFixture.create();
    await fixture.activatePrimary();
    fixture.transport.rejectVerify = true;

    await tester.pumpWidget(
      MaterialApp(
        home: LicenseGate(
          store: fixture.store,
          clientFactory: ({required baseUrl, required store}) =>
              fixture.client(store: store),
          builder: (_) => const Scaffold(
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
