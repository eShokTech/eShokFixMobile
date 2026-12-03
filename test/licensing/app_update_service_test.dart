import 'package:eshokfix_mobile/licensing/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppUpdateService URL validation', () {
    test('builds the endpoint on saved HTTPS server', () {
      expect(AppUpdateService.latestEndpointFor('https://manager.example.com').toString(),
        'https://manager.example.com/api/v1/apps/eshokfix/updates/latest');
    });
    test('allows loopback HTTP for local development', () {
      expect(AppUpdateService.latestEndpointFor('http://127.0.0.1:8788').port, 8788);
    });
    test('rejects public HTTP', () {
      expect(() => AppUpdateService.latestEndpointFor('http://manager.example.com'), throwsFormatException);
    });
    test('rejects credentials and path injection', () {
      expect(() => AppUpdateService.latestEndpointFor('https://user:pass@manager.example.com'), throwsFormatException);
      expect(() => AppUpdateService.latestEndpointFor('https://manager.example.com/prefix'), throwsFormatException);
    });
    test('only accepts the App Manager APK route', () {
      expect(AppUpdateService.downloadEndpointFor('https://manager.example.com',
        '/api/v1/apps/eshokfix/updates/latest/apk').path, '/api/v1/apps/eshokfix/updates/latest/apk');
      expect(() => AppUpdateService.downloadEndpointFor('https://manager.example.com',
        'https://attacker.example/payload.apk'), throwsFormatException);
    });
  });
}
