import 'package:eshokfix_mobile/data/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppUpdateService GitHub releases', () {
    const digest = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

    Map<String, dynamic> releasePayload({
      String tag = 'mobile-1846',
      String assetUrl =
          'https://github.com/eShokTech/eShokFixMobile/releases/download/mobile-1846/eShokFix-Mobile-release.apk',
      String assetDigest = 'sha256:$digest',
      int size = 92242191,
    }) => {
      'tag_name': tag,
      'draft': false,
      'prerelease': false,
      'body': 'Version: 0.0.1.0122',
      'assets': [
        {
          'name': 'eShokFix-Mobile-release.apk',
          'browser_download_url': assetUrl,
          'size': size,
          'digest': assetDigest,
        },
      ],
    };

    test('uses the public GitHub latest release API', () {
      expect(
        AppUpdateService.latestReleaseUri.toString(),
        'https://api.github.com/repos/eShokTech/eShokFixMobile/releases/latest',
      );
    });

    test('parses the official stable APK and its integrity digest', () {
      final release = AppUpdateService.parseLatestReleasePayload(
        releasePayload(),
      );

      expect(release, isNotNull);
      expect(release!.id, 'mobile-1846');
      expect(release.version, '0.0.1.0122');
      expect(release.versionCode, 1846);
      expect(release.assetSize, 92242191);
      expect(release.assetSha256, digest);
      expect(
        release.assetUrl,
        'https://github.com/eShokTech/eShokFixMobile/releases/download/mobile-1846/eShokFix-Mobile-release.apk',
      );
    });

    test('ignores draft and prerelease releases', () {
      expect(
        AppUpdateService.parseLatestReleasePayload({
          ...releasePayload(),
          'prerelease': true,
        }),
        isNull,
      );
      expect(
        AppUpdateService.parseLatestReleasePayload({
          ...releasePayload(),
          'draft': true,
        }),
        isNull,
      );
    });

    test('rejects a download URL outside the official GitHub release path', () {
      expect(
        () => AppUpdateService.parseLatestReleasePayload(
          releasePayload(
            assetUrl: 'https://attacker.example/payload.apk',
          ),
        ),
        throwsFormatException,
      );
    });

    test('rejects missing or malformed SHA-256 metadata', () {
      expect(
        () => AppUpdateService.parseLatestReleasePayload(
          releasePayload(assetDigest: ''),
        ),
        throwsFormatException,
      );
      expect(
        () => AppUpdateService.parseLatestReleasePayload(
          releasePayload(assetDigest: 'sha256:not-a-hash'),
        ),
        throwsFormatException,
      );
    });

    test('rejects a release tag without a numeric mobile build', () {
      expect(
        () => AppUpdateService.parseLatestReleasePayload(
          releasePayload(tag: 'latest'),
        ),
        throwsFormatException,
      );
    });
  });
}
