import 'package:eshokfix_mobile/data/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppUpdateService App Manager assignments', () {
    const releaseId = '1c9d6c1a-07c7-4e63-a5ce-1d1bc7e5c17a';
    const digest = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

    test('uses the saved App Manager gateway, not the public GitHub API', () {
      expect(
        AppUpdateService.assignedReleaseUri('https://updates.example.com').toString(),
        'https://updates.example.com/api/v1/apps/eshokfix/updates/assigned',
      );
    });

    test('builds an APK URL scoped to one assigned release', () {
      expect(
        AppUpdateService.assignedDownloadUri(
          'https://updates.example.com',
          releaseId,
        ).toString(),
        'https://updates.example.com/api/v1/apps/eshokfix/updates/$releaseId/apk',
      );
    });

    test('parses an update assigned to this device', () {
      final release = AppUpdateService.parseAssignedReleasePayload({
        'update_available': true,
        'release_id': releaseId,
        'tag_name': 'mobile-1300',
        'version': '0.0.1.0122',
        'version_code': 1300,
        'asset_size': 124000,
        'sha256': digest,
        'download_url': '/api/v1/apps/eshokfix/updates/$releaseId/apk',
        'assignment_type': 'device',
      });

      expect(release, isNotNull);
      expect(release!.id, releaseId);
      expect(release.version, '0.0.1.0122');
      expect(release.versionCode, 1300);
      expect(release.assetSize, 124000);
      expect(release.assetSha256, digest);
    });

    test('returns no update when App Manager has no assignment', () {
      expect(
        AppUpdateService.parseAssignedReleasePayload({
          'update_available': false,
        }),
        isNull,
      );
    });

    test('rejects missing integrity data or a different download path', () {
      expect(
        () => AppUpdateService.parseAssignedReleasePayload({
          'update_available': true,
          'release_id': releaseId,
          'version': '0.0.1.0122',
          'version_code': 1300,
          'asset_size': 124000,
          'sha256': 'not-a-sha',
          'download_url': '/api/v1/apps/eshokfix/updates/$releaseId/apk',
        }),
        throwsFormatException,
      );
      expect(
        () => AppUpdateService.parseAssignedReleasePayload({
          'update_available': true,
          'release_id': releaseId,
          'version': '0.0.1.0122',
          'version_code': 1300,
          'asset_size': 124000,
          'sha256': digest,
          'download_url': 'https://attacker.example/payload.apk',
        }),
        throwsFormatException,
      );
    });

    test('rejects unsafe release identifiers when constructing download URLs', () {
      expect(
        () => AppUpdateService.assignedDownloadUri(
          'https://updates.example.com',
          '../latest',
        ),
        throwsFormatException,
      );
    });
  });
}
