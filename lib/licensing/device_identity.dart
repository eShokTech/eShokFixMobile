import 'dart:convert';

import 'package:flutter/services.dart';

class DeviceIdentity {
  const DeviceIdentity({
    required this.publicKey,
    required this.fingerprint,
    required this.metadata,
  });

  final String publicKey;
  final String fingerprint;
  final Map<String, Object?> metadata;
}

class AndroidDeviceIdentity {
  AndroidDeviceIdentity._();

  static const MethodChannel _channel =
      MethodChannel('com.eshokfix.mobile/device_identity');

  static Future<DeviceIdentity> getOrCreate() async {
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
        fingerprint.length != 64) {
      throw const DeviceIdentityException(
        'La identidad criptográfica del dispositivo está incompleta.',
      );
    }

    const metadataKeys = {
      'manufacturer',
      'model',
      'device',
      'os_version',
      'sdk_int',
      'app_version',
    };
    final metadata = <String, Object?>{};
    for (final key in metadataKeys) {
      final value = raw[key];
      if (value is String && value.trim().isNotEmpty) {
        metadata[key] = value.trim();
      }
    }
    return DeviceIdentity(
      publicKey: publicKey,
      fingerprint: fingerprint,
      metadata: metadata,
    );
  }

  static Future<String> signDocument(Map<String, Object?> document) async {
    final encoded = base64Encode(utf8.encode(_canonicalJson(document)));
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

  static String _canonicalJson(Object? value) {
    if (value is Map) {
      final keys = value.keys;
      if (keys.any((key) => key is! String)) {
        throw const FormatException('Las claves JSON deben ser texto.');
      }
      final ordered = keys.cast<String>().toList()..sort();
      return '{${ordered.map((key) => '${jsonEncode(key)}:${_canonicalJson(value[key])}').join(',')}}';
    }
    if (value is List) {
      return '[${value.map(_canonicalJson).join(',')}]';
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
