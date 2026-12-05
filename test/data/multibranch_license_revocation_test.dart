import 'package:eshokfix_mobile/data/multibranch_license_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
