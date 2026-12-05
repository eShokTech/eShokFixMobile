import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:eshokfix_mobile/data/enterprise_identity_service.dart';
import 'package:eshokfix_mobile/data/multibranch_license_service.dart';

MultibranchLicenseState _license({required String deviceRole}) {
  return MultibranchLicenseState(
    serverUrl: 'https://app-manager.example.ts.net',
    activationToken: 'test-activation-token',
    deviceFingerprint: 'fingerprint',
    installationId: 'installation-$deviceRole',
    publicKeyDerB64: 'public-key',
    keyId: 'key-id',
    lease: {
      'payload': {
        'license_id': 'license-one',
        'organization_id': 'license-one',
        'device_role': deviceRole,
        'branch_role': 'primary',
      },
      'signature': 'signature',
    },
    checkIntervalDays: 8,
    lastVerifiedAt: DateTime.utc(2026, 12, 5),
    signatureValid: true,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
  });

  tearDown(() async {
    await db.close();
  });

  group('EnterpriseIdentityService device authority', () {
    test('only signed primary device is allowed to administer users', () {
      final primary = EnterpriseIdentityService(
        db: db,
        license: _license(deviceRole: 'primary'),
      );
      final secondary = EnterpriseIdentityService(
        db: db,
        license: _license(deviceRole: 'member'),
      );

      expect(primary.isPrimaryDevice, isTrue);
      expect(secondary.isPrimaryDevice, isFalse);
    });

    test('secondary cannot bootstrap another administrator', () async {
      final service = EnterpriseIdentityService(
        db: db,
        license: _license(deviceRole: 'member'),
      );

      await expectLater(
        service.bootstrapInitialAdmin(
          username: 'admin-sucursal',
          displayName: 'Administrador de sucursal',
          pinSalt: 'AAAAAAAAAAAAAAAAAAAAAA==',
          pinHash: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        ),
        throwsA(
          isA<EnterpriseIdentityException>().having(
            (error) => error.code,
            'code',
            'PRIMARY_DEVICE_REQUIRED',
          ),
        ),
      );
      await service.close();
    });

    test('secondary cannot create an employee account', () async {
      final service = EnterpriseIdentityService(
        db: db,
        license: _license(deviceRole: 'member'),
      );

      await expectLater(
        service.createUser(
          username: 'recepcion',
          displayName: 'Recepción',
          role: 'ENCARGADO',
          pinSalt: 'AAAAAAAAAAAAAAAAAAAAAA==',
          pinHash: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        ),
        throwsA(
          isA<EnterpriseIdentityException>().having(
            (error) => error.code,
            'code',
            'PRIMARY_DEVICE_REQUIRED',
          ),
        ),
      );
      await service.close();
    });
  });
}
