import 'package:eshokfix_mobile/data/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppUpdateService server routing', () {
    test('builds the update endpoint on the configured App Manager host', () {
      final uri = AppUpdateService.latestEndpointFor(
        'http://192.168.1.25:8787',
      );

      expect(uri.scheme, 'http');
      expect(uri.host, '192.168.1.25');
      expect(uri.port, 8788);
      expect(uri.path, '/api/v1/apps/eshokfix/updates/latest');
      expect(uri.host, isNot('127.0.0.1'));
    });

    test('moves local desktop API addresses to the restricted gateway port', () {
      final uri = AppUpdateService.latestEndpointFor('http://127.0.0.1:8787');
      expect(uri.host, '127.0.0.1');
      expect(uri.port, 8788);
    });

    test('supports an HTTPS App Manager endpoint for remote devices', () {
      final uri = AppUpdateService.latestEndpointFor(
        'https://manager.example.com',
      );

      expect(uri.scheme, 'https');
      expect(uri.host, 'manager.example.com');
      expect(uri.path, '/api/v1/apps/eshokfix/updates/latest');
    });

    test('resolves the APK download endpoint on the configured host', () {
      final uri = AppUpdateService.downloadEndpointFor(
        'https://manager.example.com',
        '/api/v1/apps/eshokfix/updates/latest/apk',
      );

      expect(
        uri.toString(),
        'https://manager.example.com/api/v1/apps/eshokfix/updates/latest/apk',
      );
    });

    test('rejects a download route outside App Manager updates', () {
      expect(
        () => AppUpdateService.downloadEndpointFor(
          'https://manager.example.com',
          'https://attacker.example/payload.apk',
        ),
        throwsFormatException,
      );
    });

    test('rejects insecure public App Manager URLs', () {
      expect(
        () => AppUpdateService.latestEndpointFor('http://manager.example.com'),
        throwsFormatException,
      );
    });

    test('rejects loopback URLs with injected paths or credentials', () {
      expect(
        () => AppUpdateService.latestEndpointFor(
          'http://user:password@127.0.0.1:8787',
        ),
        throwsFormatException,
      );
      expect(
        () => AppUpdateService.latestEndpointFor(
          'http://127.0.0.1:8787/prefix',
        ),
        throwsFormatException,
      );
    });
  });
}
