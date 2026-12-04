import 'dart:convert';

import 'package:flutter/services.dart';

class DeviceIdentitySnapshot {
  const DeviceIdentitySnapshot({
    required this.publicKey,
    required this.fingerprint,
    required this.metadata,
  });

  final String publicKey;
  final String fingerprint;
  final Map<String, Object?> metadata;
}

/// ECDSA P-256 device identity backed by Android Keystore.
///
/// The private key never leaves Android Keystore. Dart receives only the
/// public key, its SHA-256 fingerprint and signatures over server challenges.
class AndroidDeviceIdentity {
  AndroidDeviceIdentity._();

  static const MethodChannel _channel =
      MethodChannel('com.eshokfix.mobile/device_identity');

  static Future<DeviceIdentitySnapshot> getOrCreate() async {
    final raw = await _channel.invokeMapMethod<String, Object?>(
      'getOrCreateIdentity',
    );
    if (raw == null) {
      throw const DeviceIdentityException(
        'Android Keystore no devolvió la identidad del dispositivo.',
      );
    }
    final publicKey = raw['device_public_key'];
    final fingerprint = raw['device_fingerprint'];
    if (publicKey is! String ||
        publicKey.isEmpty ||
        fingerprint is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(fingerprint)) {
      throw const DeviceIdentityException(
        'La identidad criptográfica del dispositivo está incompleta.',
      );
    }
    const allowedMetadata = {
      'manufacturer',
      'model',
      'device',
      'os_version',
      'sdk_int',
      'app_version',
    };
    final metadata = <String, Object?>{};
    for (final key in allowedMetadata) {
      final value = raw[key];
      if (value is String && value.trim().isNotEmpty) {
        metadata[key] = value.trim();
      }
    }
    return DeviceIdentitySnapshot(
      publicKey: publicKey,
      fingerprint: fingerprint.toLowerCase(),
      metadata: metadata,
    );
  }

  static Future<String> signDocument(Map<String, Object?> document) async {
    final bytes = utf8.encode(canonicalJson(document));
    final encoded = base64Encode(bytes);
    final signature = await _channel.invokeMethod<String>(
      'sign',
      {'data': encoded},
    );
    if (signature == null || signature.isEmpty) {
      throw const DeviceIdentityException(
        'Android Keystore no pudo firmar el desafío del servidor.',
      );
    }
    return signature;
  }

  /// Canonical JSON used by App Manager for device challenges and approvals.
  static String canonicalJson(Object? value) {
    if (value is Map) {
      if (value.keys.any((key) => key is! String)) {
        throw const FormatException('Las claves JSON deben ser texto.');
      }
      final keys = value.keys.cast<String>().toList()..sort();
      return '{${keys.map((key) =>
          '${jsonEncode(key)}:${canonicalJson(value[key])}').join(',')}}';
    }
    if (value is List) {
      return '[${value.map(canonicalJson).join(',')}]';
    }
    if (value is double && !value.isFinite) {
      throw const FormatException('Los números JSON deben ser finitos.');
    }
    return jsonEncode(value);
  }
}

class DeviceIdentityException implements Exception {
  const DeviceIdentityException(this.message);

  final String message;

  @override
  String toString() => 'DeviceIdentityException: $message';
}
