import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Shared configuration for all eShokFix secure-storage access.
///
/// Keep migrations crash-recoverable and fail closed: encrypted values that
/// cannot be read must not be silently deleted while an upgrade is diagnosed.
const FlutterSecureStorage appSecureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(
    migrateOnAlgorithmChange: true,
    migrateWithBackup: true,
    resetOnError: false,
  ),
);
