import 'package:eshokfix_mobile/data/multibranch_license_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Permanent organization identity', () {
    MultibranchLicenseState stateWith(Map<String, dynamic> payload) =>
        MultibranchLicenseState(
          serverUrl: 'https://manager.example',
          activationToken: 'test-token',
          deviceFingerprint: 'fingerprint',
          installationId: 'installation-stable',
          publicKeyDerB64: 'public-key',
          keyId: 'key-id',
          lease: {'payload': payload},
          checkIntervalDays: 8,
          lastVerifiedAt: DateTime.utc(2026, 12, 31),
          signatureValid: true,
        );

    test('uses organization_id instead of the replaceable license_id', () {
      final firstLicense = stateWith({
        'organization_id': 'org-stable-uuid',
        'license_id': 'license-monthly',
      });
      final replacementLicense = stateWith({
        'organization_id': 'org-stable-uuid',
        'license_id': 'license-quarterly',
      });

      expect(firstLicense.organizationId, 'org-stable-uuid');
      expect(replacementLicense.organizationId, 'org-stable-uuid');
      expect(firstLicense.hasPermanentOrganizationId, isTrue);
      expect(replacementLicense.hasPermanentOrganizationId, isTrue);
    });

    test('keeps the legacy license identity fallback for old signed leases', () {
      final legacy = stateWith({'license_id': 'legacy-license-uuid'});
      expect(legacy.organizationId, 'legacy-license-uuid');
      expect(legacy.hasPermanentOrganizationId, isFalse);
    });
  });

  group('App Manager revocation classification', () {
    test('treats unauthorized and forbidden verification as terminal', () {
      expect(isAppManagerRevocationSignal(statusCode: 401), isTrue);
      expect(isAppManagerRevocationSignal(statusCode: 403), isTrue);
    });

    test('recognizes explicit device, branch, and license revocation codes', () {
      for (final code in [
        'DEVICE_REVOKED',
        'BRANCH_REVOKED',
        'LICENSE_REVOKED',
        'INSTALLATION_REVOKED',
        'DEVICE_NOT_AUTHORIZED',
      ]) {
        expect(isAppManagerRevocationSignal(code: code), isTrue, reason: code);
      }
    });

    test('recognizes the message App Manager may return without a code', () {
      expect(
        isAppManagerRevocationSignal(
          message: 'APP MANAGER INFORMO QUE ESTE DISPOSITIVO FUE REVOCADO',
        ),
        isTrue,
      );
    });

    test('distinguishes expiration from revocation', () {
      expect(
        isAppManagerLicenseExpirySignal(code: 'LICENSE_EXPIRED'),
        isTrue,
      );
      expect(
        isAppManagerLicenseExpirySignal(message: 'La licencia ha caducado'),
        isTrue,
      );
      expect(
        isAppManagerLicenseExpirySignal(code: 'DEVICE_REVOKED'),
        isFalse,
      );
    });

    test('does not treat network outages or temporary failures as revocation', () {
      expect(
        isAppManagerRevocationSignal(
          statusCode: 503,
          code: 'TEMPORARY_UNAVAILABLE',
          message: 'NETWORK_TIMEOUT',
        ),
        isFalse,
      );
    });
  });
}
