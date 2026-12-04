import 'package:eshokfix_mobile/data/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppUpdateService GitHub releases', () {
    test('uses the public eShokFix Mobile GitHub Releases API', () {
      expect(
        AppUpdateService.latestReleaseUri.toString(),
        'https://api.github.com/repos/eShokTech/eShokFixMobile/releases/latest',
      );
    });

    test('reads version, build number and official APK asset', () {
      final release = AppUpdateService.parseLatestReleasePayload({
        'tag_name': 'mobile-558',
        'body': 'Version: 0.0.1.015\n- Correcciones y mejoras.',
        'assets': [
          {
            'name': 'source.zip',
            'browser_download_url':
                'https://github.com/eShokTech/eShokFixMobile/archive/mobile-558.zip',
            'size': 4096,
          },
          {
            'name': 'eShokFix-Mobile-release.apk',
            'browser_download_url':
                'https://github.com/eShokTech/eShokFixMobile/releases/download/mobile-558/eShokFix-Mobile-release.apk',
            'size': 123456,
          },
        ],
      });

      expect(release.version, '0.0.1.015');
      expect(release.versionCode, 558);
      expect(release.assetSize, 123456);
      expect(
        release.assetUrl,
        'https://github.com/eShokTech/eShokFixMobile/releases/download/mobile-558/eShokFix-Mobile-release.apk',
      );
    });

    test('falls back to the release tag when the body has no version line', () {
      final release = AppUpdateService.parseLatestReleasePayload({
        'tag_name': 'mobile-559',
        'body': 'Release notes',
        'assets': [
          {
            'name': 'eShokFix-Mobile-release.apk',
            'browser_download_url':
                'https://github.com/eShokTech/eShokFixMobile/releases/download/mobile-559/eShokFix-Mobile-release.apk',
            'size': 123456,
          },
        ],
      });

      expect(release.version, 'mobile-559');
      expect(release.versionCode, 559);
    });

    test('rejects a release without the expected APK asset', () {
      expect(
        () => AppUpdateService.parseLatestReleasePayload({
          'tag_name': 'mobile-560',
          'assets': [
            {'name': 'another.apk', 'size': 123456},
          ],
        }),
        throwsFormatException,
      );
    });

    test('rejects APK assets outside the official repository release path', () {
      expect(
        () => AppUpdateService.parseLatestReleasePayload({
          'tag_name': 'mobile-561',
          'assets': [
            {
              'name': 'eShokFix-Mobile-release.apk',
              'browser_download_url':
                  'https://attacker.example/payload.apk',
              'size': 123456,
            },
          ],
        }),
        throwsFormatException,
      );
    });

    test('rejects malformed release tags and undersized APK assets', () {
      expect(
        () => AppUpdateService.parseLatestReleasePayload({
          'tag_name': 'latest',
          'assets': [],
        }),
        throwsFormatException,
      );
      expect(
        () => AppUpdateService.parseLatestReleasePayload({
          'tag_name': 'mobile-562',
          'assets': [
            {
              'name': 'eShokFix-Mobile-release.apk',
              'browser_download_url':
                  'https://github.com/eShokTech/eShokFixMobile/releases/download/mobile-562/eShokFix-Mobile-release.apk',
              'size': 900,
            },
          ],
        }),
        throwsFormatException,
      );
    });
  });
}
