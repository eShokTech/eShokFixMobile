import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Android Keystore-backed storage for the license SDK.
///
/// The SDK writes only its activation token, installation ID and signed
/// authorization artifacts through this adapter. Activation codes are never
/// persisted by the SDK.
class FlutterSecureLicenseStore implements LicenseKeyValueStore {
  FlutterSecureLicenseStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) {
    return _storage.write(key: key, value: value);
  }

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}
