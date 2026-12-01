import 'package:eshok_license_client/eshok_license_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Production key-value store backed by Android secure storage.
///
/// Activation tokens and cached signed documents are kept in the platform's
/// encrypted secure-storage facility, not in the app's SQLite database.
class FlutterSecureLicenseKeyValueStore implements LicenseKeyValueStore {
  const FlutterSecureLicenseKeyValueStore({
    this.storage = const FlutterSecureStorage(),
  });

  final FlutterSecureStorage storage;

  @override
  Future<String?> read(String key) => storage.read(key: key);

  @override
  Future<void> write(String key, String value) {
    return storage.write(key: key, value: value);
  }

  @override
  Future<void> delete(String key) => storage.delete(key: key);
}
