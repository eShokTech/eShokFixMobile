import 'dart:convert';

import 'package:eshokfix_mobile/data/device_identity.dart';
import 'package:eshokfix_mobile/data/multibranch_license_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.eshokfix.mobile/device_identity');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('canonicalizes nested JSON keys while preserving array order', () {
    expect(
      AndroidDeviceIdentity.canonicalJson({
        'z': 1,
        'b': {'y': true, 'a': 'á'},
        'a': [3, 2, 1],
      }),
      '{"a":[3,2,1],"b":{"a":"á","y":true},"z":1}',
    );
  });

  test('rejects non-finite numbers in signed documents', () {
    expect(
      () => AndroidDeviceIdentity.canonicalJson({'value': double.nan}),
      throwsFormatException,
    );
  });

  test('reads a Keystore identity and filters device metadata', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getOrCreateIdentity');
      return {
        'device_public_key': 'cHVibGljLWtleQ==',
        'device_fingerprint': List.filled(64, 'a').join(),
        'manufacturer': 'Google',
        'model': 'Pixel test',
        'os_version': '16',
        'unexpected_secret': 'not copied',
      };
    });

    final identity = await AndroidDeviceIdentity.getOrCreate();

    expect(identity.publicKey, 'cHVibGljLWtleQ==');
    expect(identity.fingerprint, List.filled(64, 'a').join());
    expect(identity.metadata['manufacturer'], 'Google');
    expect(identity.metadata['model'], 'Pixel test');
    expect(identity.metadata.containsKey('unexpected_secret'), isFalse);
  });

  test('signs the exact canonical challenge bytes using Android Keystore', () async {
    const document = {'z': 2, 'a': 'challenge'};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'sign');
      final arguments = Map<String, dynamic>.from(call.arguments as Map);
      expect(
        utf8.decode(base64Decode(arguments['data'] as String)),
        '{"a":"challenge","z":2}',
      );
      return 'ZGV2aWNlLXNpZ25hdHVyZQ==';
    });

    final signature = await AndroidDeviceIdentity.signDocument(document);

    expect(signature, 'ZGV2aWNlLXNpZ25hdHVyZQ==');
  });

  test('derives a stable 80-bit device code from the SHA-256 fingerprint', () {
    final fingerprint = List.filled(64, 'a').join();

    expect(
      MultibranchLicenseService.deviceCodeForFingerprint(fingerprint),
      'EQ-AAAAAAAAAA-AAAAAAAAAA',
    );
  });

  test('allows an expired device lease to be renewed when the actual license is valid', () {
    final state = MultibranchLicenseState(
      serverUrl: 'https://app-manager.example',
      activationToken: List.filled(40, 'c').join(),
      deviceFingerprint: List.filled(64, 'c').join(),
      installationId: 'installation-3',
      publicKeyDerB64: 'public-key',
      keyId: 'key-id',
      lease: {
        'payload': {
          'expires_at': '2020-01-01T00:00:00Z',
          'license_expires_at': '2099-01-01T00:00:00Z',
        },
      },
      checkIntervalDays: 8,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );

    expect(state.licenseExpired, isFalse);
    expect(state.syncAuthorized, isFalse);
  });

  test('separates license expiry from the short device lease expiry', () {
    final state = MultibranchLicenseState(
      serverUrl: 'https://app-manager.example',
      activationToken: List.filled(40, 'a').join(),
      deviceFingerprint: List.filled(64, 'a').join(),
      installationId: 'installation-1',
      publicKeyDerB64: 'public-key',
      keyId: 'key-id',
      lease: {
        'payload': {
          'expires_at': '2099-01-01T00:00:00Z',
          'license_expires_at': '2020-01-01T00:00:00Z',
        },
      },
      checkIntervalDays: 8,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );

    expect(state.licenseExpired, isTrue);
    expect(state.syncAuthorized, isFalse);
  });

  test('keeps an offline lease distinct from the actual license end date', () {
    final state = MultibranchLicenseState(
      serverUrl: 'https://app-manager.example',
      activationToken: List.filled(40, 'b').join(),
      deviceFingerprint: List.filled(64, 'b').join(),
      installationId: 'installation-2',
      publicKeyDerB64: 'public-key',
      keyId: 'key-id',
      lease: {
        'payload': {
          'expires_at': '2020-01-01T00:00:00Z',
          'license_expires_at': '2099-01-01T00:00:00Z',
        },
      },
      checkIntervalDays: 8,
      lastVerifiedAt: DateTime.now().toUtc(),
      signatureValid: true,
    );

    expect(state.licenseExpired, isFalse);
    expect(state.syncAuthorized, isFalse);
  });

  test('accepts only the EQ code derived from a primary device fingerprint', () {
    final fingerprint = List.filled(64, 'a').join();
    const matchingCode = 'EQ-AAAAAAAAAA-AAAAAAAAAA';

    expect(
      MultibranchLicenseService.matchesBoundDeviceCode(
        matchingCode,
        fingerprint,
      ),
      isTrue,
    );
    expect(
      MultibranchLicenseService.matchesBoundDeviceCode(
        'EQ-BBBBBBBBBB-BBBBBBBBBB',
        fingerprint,
      ),
      isFalse,
    );
    expect(
      MultibranchLicenseService.matchesBoundDeviceCode(
        null,
        fingerprint,
      ),
      isTrue,
      reason: 'Unbound legacy leases remain compatible.',
    );
    expect(
      MultibranchLicenseService.matchesBoundDeviceCode(
        matchingCode,
        'invalid-fingerprint',
      ),
      isFalse,
    );
  });

  test('device code is normalized and independent of fingerprint letter case', () {
    final lower = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    final upper = lower.toUpperCase();

    expect(
      MultibranchLicenseService.deviceCodeForFingerprint(lower),
      MultibranchLicenseService.deviceCodeForFingerprint(upper),
    );
  });

  test('rejects malformed device fingerprints', () {
    expect(
      () => MultibranchLicenseService.deviceCodeForFingerprint('not-a-fingerprint'),
      throwsFormatException,
    );
    expect(
      () => MultibranchLicenseService.deviceCodeForFingerprint(List.filled(63, 'a').join()),
      throwsFormatException,
    );
  });

}
