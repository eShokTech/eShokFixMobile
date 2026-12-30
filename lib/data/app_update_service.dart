import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'bsdiff40_applier.dart';

class AppUpdateRelease {
  const AppUpdateRelease({
    required this.id,
    required this.version,
    required this.assetUrl,
    required this.assetSize,
    required this.versionCode,
    required this.assetSha256,
    this.deltaFromVersionCode,
    this.deltaFromApkSha256,
    this.deltaAssetUrl,
    this.deltaAssetSize,
    this.deltaAssetSha256,
  });

  final String id;
  final String version;
  final String assetUrl;
  final int assetSize;
  final int versionCode;
  final String assetSha256;
  final int? deltaFromVersionCode;
  final String? deltaFromApkSha256;
  final String? deltaAssetUrl;
  final int? deltaAssetSize;
  final String? deltaAssetSha256;

  bool get hasDelta =>
      deltaFromVersionCode != null &&
      deltaFromVersionCode! > 0 &&
      deltaFromApkSha256 != null &&
      RegExp(r'^[a-f0-9]{64}$').hasMatch(deltaFromApkSha256!) &&
      deltaAssetUrl != null &&
      deltaAssetSize != null &&
      deltaAssetSize! > 0 &&
      deltaAssetSha256 != null &&
      RegExp(r'^[a-f0-9]{64}$').hasMatch(deltaAssetSha256!);
}

class AppUpdateService {
  static const MethodChannel _channel = MethodChannel(
    'com.eshokfix.mobile/app_updates',
  );
  static const String _releaseApi =
      'https://api.github.com/repos/eShokTech/eShokFixMobile/releases/latest';
  static const String _assetName = 'eShokFix-Mobile-release.apk';
  static const String _deltaAssetName = 'eShokFix-Mobile-update.bsdiff';

  static Uri get latestReleaseUri => Uri.parse(_releaseApi);

  static bool _isTrustedAssetUri(Uri uri) {
    return uri.scheme == 'https' &&
        uri.host == 'github.com' &&
        uri.userInfo.isEmpty &&
        uri.path.startsWith(
          '/eShokTech/eShokFixMobile/releases/download/',
        ) &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }

  static String? _releaseField(String body, String field) {
    final match = RegExp(
      '${RegExp.escape(field)}:[ \\t]*(.*?)[ \\t]*\$',
      multiLine: true,
    ).firstMatch(body);
    final value = match?.group(1)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  /// Reads the signed release metadata. Delta metadata is optional so older
  /// releases and unsupported base versions continue to use the full APK.
  static AppUpdateRelease? parseLatestReleasePayload(
    Map<String, dynamic> payload,
  ) {
    if (payload['draft'] == true || payload['prerelease'] == true) return null;
    final assets = payload['assets'];
    if (assets is! List) {
      throw const FormatException('La publicación no contiene archivos APK.');
    }

    final tag = payload['tag_name'];
    if (tag is! String || !tag.startsWith('mobile-')) {
      throw const FormatException(
        'La publicación tiene una etiqueta de versión no válida.',
      );
    }
    final versionCode = int.tryParse(tag.substring('mobile-'.length));
    if (versionCode == null || versionCode <= 0) {
      throw FormatException(
        'La publicación tiene una etiqueta de versión no válida: $tag',
      );
    }

    Map<String, dynamic>? apkAsset;
    Map<String, dynamic>? deltaAsset;
    for (final asset in assets) {
      if (asset is! Map) continue;
      if (asset['name'] == _assetName) {
        apkAsset = Map<String, dynamic>.from(asset);
      } else if (asset['name'] == _deltaAssetName) {
        deltaAsset = Map<String, dynamic>.from(asset);
      }
    }
    if (apkAsset == null) {
      throw const FormatException(
        'La última publicación no contiene el paquete de actualización.',
      );
    }

    final url = apkAsset['browser_download_url'];
    final size = apkAsset['size'];
    final rawDigest = apkAsset['digest'];
    final uri = url is String ? Uri.tryParse(url) : null;
    final digest = rawDigest is String && rawDigest.startsWith('sha256:')
        ? rawDigest.substring('sha256:'.length).toLowerCase()
        : '';
    if (uri == null ||
        !_isTrustedAssetUri(uri) ||
        size is! num ||
        size <= 1024 ||
        size > 512 * 1024 * 1024 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException(
        'El paquete publicado tiene datos incompletos o no válidos.',
      );
    }

    final releaseBody = payload['body'] is String
        ? payload['body'] as String
        : '';
    final version = _releaseField(releaseBody, 'Version') ?? tag;

    int? deltaFromVersionCode;
    String? deltaFromApkSha256;
    String? deltaUrl;
    int? deltaSize;
    String? deltaDigest;

    final rawBaseCode = _releaseField(
      releaseBody,
      'Delta-From-Version-Code',
    );
    final rawBaseSha = _releaseField(
      releaseBody,
      'Delta-From-APK-SHA256',
    );
    final rawDeltaName = _releaseField(
      releaseBody,
      'Delta-Asset-Name',
    );
    final baseCode = rawBaseCode == null ? null : int.tryParse(rawBaseCode);
    final deltaRawUrl = deltaAsset?['browser_download_url'];
    final deltaUri = deltaRawUrl is String ? Uri.tryParse(deltaRawUrl) : null;
    final deltaRawSize = deltaAsset?['size'];
    final deltaRawDigest = deltaAsset?['digest'];
    final parsedDeltaDigest =
        deltaRawDigest is String && deltaRawDigest.startsWith('sha256:')
        ? deltaRawDigest.substring('sha256:'.length).toLowerCase()
        : '';

    if (baseCode != null &&
        baseCode > 0 &&
        baseCode < versionCode &&
        rawBaseSha != null &&
        RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(rawBaseSha) &&
        rawDeltaName == _deltaAssetName &&
        deltaUri != null &&
        _isTrustedAssetUri(deltaUri) &&
        deltaUri.path.endsWith('/$tag/$_deltaAssetName') &&
        deltaRawSize is num &&
        deltaRawSize > 0 &&
        deltaRawSize < size &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(parsedDeltaDigest)) {
      deltaFromVersionCode = baseCode;
      deltaFromApkSha256 = rawBaseSha.toLowerCase();
      deltaUrl = deltaUri.toString();
      deltaSize = deltaRawSize.toInt();
      deltaDigest = parsedDeltaDigest;
    }

    return AppUpdateRelease(
      id: tag,
      version: version,
      assetUrl: uri.toString(),
      assetSize: size.toInt(),
      versionCode: versionCode,
      assetSha256: digest,
      deltaFromVersionCode: deltaFromVersionCode,
      deltaFromApkSha256: deltaFromApkSha256,
      deltaAssetUrl: deltaUrl,
      deltaAssetSize: deltaSize,
      deltaAssetSha256: deltaDigest,
    );
  }

  Future<int> installedVersionCode() async =>
      await _channel.invokeMethod<int>('getInstalledVersionCode') ?? 0;

  Future<String?> installedApkPath() =>
      _channel.invokeMethod<String>('getInstalledApkPath');

  Future<AppUpdateRelease?> latestRelease() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(latestReleaseUri);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile-Updater');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'El servicio de actualizaciones respondió con un error (HTTP ${response.statusCode}).',
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('La respuesta de actualización no es válida.');
      }
      return parseLatestReleasePayload(decoded);
    } finally {
      client.close(force: true);
    }
  }

  /// Prefer a binary delta when the installed APK exactly matches its base.
  /// Any mismatch or patch failure safely falls back to the signed full APK.
  Future<File> download(
    AppUpdateRelease release, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final deltaUrl = release.deltaAssetUrl;
    final deltaSize = release.deltaAssetSize;
    final deltaDigest = release.deltaAssetSha256;
    if (release.hasDelta &&
        deltaUrl != null &&
        deltaSize != null &&
        deltaDigest != null) {
      File? patch;
      File? rebuilt;
      try {
        final installedCode = await installedVersionCode();
        final installedPath = await installedApkPath();
        if (installedCode == release.deltaFromVersionCode &&
            installedPath != null &&
            installedPath.isNotEmpty) {
          final baseFile = File(installedPath);
          if (await baseFile.exists()) {
            final baseDigest = await sha256.bind(baseFile.openRead()).first;
            if (baseDigest.toString() == release.deltaFromApkSha256) {
              patch = await _downloadVerifiedAsset(
                url: deltaUrl,
                expectedSize: deltaSize,
                expectedSha256: deltaDigest,
                fileName: 'eShokFix-update.bsdiff',
                onProgress: onProgress,
              );
              final directory = await getTemporaryDirectory();
              rebuilt = File('${directory.path}/eShokFix-update-delta.apk');
              if (await rebuilt.exists()) await rebuilt.delete();
              await Bsdiff40Applier.apply(
                oldFile: baseFile,
                patchFile: patch,
                outputFile: rebuilt,
              );
              await _verifyApkFile(
                rebuilt,
                expectedSize: release.assetSize,
                expectedSha256: release.assetSha256,
                requireApkSignature: true,
              );
              await patch.delete();
              return rebuilt;
            }
          }
        }
      } catch (_) {
        // A damaged, incompatible or interrupted patch never replaces the
        // full package path. The complete signed APK remains the safe fallback.
      } finally {
        if (patch != null && await patch.exists()) {
          try {
            await patch.delete();
          } catch (_) {}
        }
      }
      if (rebuilt != null && await rebuilt.exists()) {
        try {
          await rebuilt.delete();
        } catch (_) {}
      }
    }

    return _downloadVerifiedAsset(
      url: release.assetUrl,
      expectedSize: release.assetSize,
      expectedSha256: release.assetSha256,
      fileName: 'eShokFix-update.apk',
      onProgress: onProgress,
      requireApkSignature: true,
    );
  }

  Future<File> _downloadVerifiedAsset({
    required String url,
    required int expectedSize,
    required String expectedSha256,
    required String fileName,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    bool requireApkSignature = false,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !_isTrustedAssetUri(uri)) {
      throw const FormatException(
        'La dirección del archivo de actualización no es válida.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    File? file;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'eShokFix-Mobile-Updater',
      );
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException(
          'No se pudo descargar el archivo de actualización (HTTP ${response.statusCode}).',
        );
      }

      final directory = await getTemporaryDirectory();
      file = File('${directory.path}/$fileName');
      if (await file.exists()) await file.delete();
      final sink = file.openWrite();
      final totalBytes = response.contentLength > 0
          ? response.contentLength
          : expectedSize;
      var receivedBytes = 0;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          onProgress?.call(receivedBytes, totalBytes);
          if (receivedBytes > expectedSize) {
            throw const FileSystemException('El archivo descargado supera el tamaño publicado.');
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      await _verifyApkFile(
        file,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
        requireApkSignature: requireApkSignature,
      );
      onProgress?.call(expectedSize, expectedSize);
      return file;
    } catch (_) {
      if (file != null && await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _verifyApkFile(
    File file, {
    required int expectedSize,
    required String expectedSha256,
    bool requireApkSignature = false,
  }) async {
    final actualSize = await file.length();
    if (actualSize != expectedSize || actualSize < 1024) {
      throw const FileSystemException('El archivo descargado está incompleto.');
    }

    if (requireApkSignature) {
      final header = await file.open();
      final magic = await header.read(4);
      await header.close();
      if (magic.length != 4 ||
          magic[0] != 0x50 ||
          magic[1] != 0x4b) {
        throw const FormatException('El archivo descargado no es un APK válido.');
      }
    }

    final digest = await sha256.bind(file.openRead()).first;
    if (digest.toString() != expectedSha256) {
      throw const FileSystemException(
        'La verificación SHA-256 del archivo descargado falló.',
      );
    }
  }

  Future<bool> canInstallPackages() async =>
      await _channel.invokeMethod<bool>('canInstallPackages') ?? false;

  Future<void> requestInstallPermission() =>
      _channel.invokeMethod<void>('requestInstallPermission');

  Future<void> install(File apk) =>
      _channel.invokeMethod<void>('installApk', {'path': apk.path});
}
,
      multiLine: true,
    ).firstMatch(body);
    final value = match?.group(1)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  /// Reads the signed release metadata. Delta metadata is optional so older
  /// releases and unsupported base versions continue to use the full APK.
  static AppUpdateRelease? parseLatestReleasePayload(
    Map<String, dynamic> payload,
  ) {
    if (payload['draft'] == true || payload['prerelease'] == true) return null;
    final assets = payload['assets'];
    if (assets is! List) {
      throw const FormatException('La publicación no contiene archivos APK.');
    }

    final tag = payload['tag_name'];
    if (tag is! String || !tag.startsWith('mobile-')) {
      throw const FormatException(
        'La publicación tiene una etiqueta de versión no válida.',
      );
    }
    final versionCode = int.tryParse(tag.substring('mobile-'.length));
    if (versionCode == null || versionCode <= 0) {
      throw FormatException(
        'La publicación tiene una etiqueta de versión no válida: $tag',
      );
    }

    Map<String, dynamic>? apkAsset;
    Map<String, dynamic>? deltaAsset;
    for (final asset in assets) {
      if (asset is! Map) continue;
      if (asset['name'] == _assetName) {
        apkAsset = Map<String, dynamic>.from(asset);
      } else if (asset['name'] == _deltaAssetName) {
        deltaAsset = Map<String, dynamic>.from(asset);
      }
    }
    if (apkAsset == null) {
      throw const FormatException(
        'La última publicación no contiene el paquete de actualización.',
      );
    }

    final url = apkAsset['browser_download_url'];
    final size = apkAsset['size'];
    final rawDigest = apkAsset['digest'];
    final uri = url is String ? Uri.tryParse(url) : null;
    final digest = rawDigest is String && rawDigest.startsWith('sha256:')
        ? rawDigest.substring('sha256:'.length).toLowerCase()
        : '';
    if (uri == null ||
        !_isTrustedAssetUri(uri) ||
        size is! num ||
        size <= 1024 ||
        size > 512 * 1024 * 1024 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException(
        'El paquete publicado tiene datos incompletos o no válidos.',
      );
    }

    final releaseBody = payload['body'] is String
        ? payload['body'] as String
        : '';
    final version = _releaseField(releaseBody, 'Version') ?? tag;

    int? deltaFromVersionCode;
    String? deltaFromApkSha256;
    String? deltaUrl;
    int? deltaSize;
    String? deltaDigest;

    final rawBaseCode = _releaseField(
      releaseBody,
      'Delta-From-Version-Code',
    );
    final rawBaseSha = _releaseField(
      releaseBody,
      'Delta-From-APK-SHA256',
    );
    final rawDeltaName = _releaseField(
      releaseBody,
      'Delta-Asset-Name',
    );
    final baseCode = rawBaseCode == null ? null : int.tryParse(rawBaseCode);
    final deltaRawUrl = deltaAsset?['browser_download_url'];
    final deltaUri = deltaRawUrl is String ? Uri.tryParse(deltaRawUrl) : null;
    final deltaRawSize = deltaAsset?['size'];
    final deltaRawDigest = deltaAsset?['digest'];
    final parsedDeltaDigest =
        deltaRawDigest is String && deltaRawDigest.startsWith('sha256:')
        ? deltaRawDigest.substring('sha256:'.length).toLowerCase()
        : '';

    if (baseCode != null &&
        baseCode > 0 &&
        baseCode < versionCode &&
        rawBaseSha != null &&
        RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(rawBaseSha) &&
        rawDeltaName == _deltaAssetName &&
        deltaUri != null &&
        _isTrustedAssetUri(deltaUri) &&
        deltaUri.path.endsWith('/$tag/$_deltaAssetName') &&
        deltaRawSize is num &&
        deltaRawSize > 0 &&
        deltaRawSize < size &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(parsedDeltaDigest)) {
      deltaFromVersionCode = baseCode;
      deltaFromApkSha256 = rawBaseSha.toLowerCase();
      deltaUrl = deltaUri.toString();
      deltaSize = deltaRawSize.toInt();
      deltaDigest = parsedDeltaDigest;
    }

    return AppUpdateRelease(
      id: tag,
      version: version,
      assetUrl: uri.toString(),
      assetSize: size.toInt(),
      versionCode: versionCode,
      assetSha256: digest,
      deltaFromVersionCode: deltaFromVersionCode,
      deltaFromApkSha256: deltaFromApkSha256,
      deltaAssetUrl: deltaUrl,
      deltaAssetSize: deltaSize,
      deltaAssetSha256: deltaDigest,
    );
  }

  Future<int> installedVersionCode() async =>
      await _channel.invokeMethod<int>('getInstalledVersionCode') ?? 0;

  Future<String?> installedApkPath() =>
      _channel.invokeMethod<String>('getInstalledApkPath');

  Future<AppUpdateRelease?> latestRelease() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(latestReleaseUri);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile-Updater');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'El servicio de actualizaciones respondió con un error (HTTP ${response.statusCode}).',
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('La respuesta de actualización no es válida.');
      }
      return parseLatestReleasePayload(decoded);
    } finally {
      client.close(force: true);
    }
  }

  /// Prefer a binary delta when the installed APK exactly matches its base.
  /// Any mismatch or patch failure safely falls back to the signed full APK.
  Future<File> download(
    AppUpdateRelease release, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final deltaUrl = release.deltaAssetUrl;
    final deltaSize = release.deltaAssetSize;
    final deltaDigest = release.deltaAssetSha256;
    if (release.hasDelta &&
        deltaUrl != null &&
        deltaSize != null &&
        deltaDigest != null) {
      File? patch;
      File? rebuilt;
      try {
        final installedCode = await installedVersionCode();
        final installedPath = await installedApkPath();
        if (installedCode == release.deltaFromVersionCode &&
            installedPath != null &&
            installedPath.isNotEmpty) {
          final baseFile = File(installedPath);
          if (await baseFile.exists()) {
            final baseDigest = await sha256.bind(baseFile.openRead()).first;
            if (baseDigest.toString() == release.deltaFromApkSha256) {
              patch = await _downloadVerifiedAsset(
                url: deltaUrl,
                expectedSize: deltaSize,
                expectedSha256: deltaDigest,
                fileName: 'eShokFix-update.bsdiff',
                onProgress: onProgress,
              );
              final directory = await getTemporaryDirectory();
              rebuilt = File('${directory.path}/eShokFix-update-delta.apk');
              if (await rebuilt.exists()) await rebuilt.delete();
              await Bsdiff40Applier.apply(
                oldFile: baseFile,
                patchFile: patch,
                outputFile: rebuilt,
              );
              await _verifyApkFile(
                rebuilt,
                expectedSize: release.assetSize,
                expectedSha256: release.assetSha256,
                requireApkSignature: true,
              );
              await patch.delete();
              return rebuilt;
            }
          }
        }
      } catch (_) {
        // A damaged, incompatible or interrupted patch never replaces the
        // full package path. The complete signed APK remains the safe fallback.
      } finally {
        if (patch != null && await patch.exists()) {
          try {
            await patch.delete();
          } catch (_) {}
        }
      }
      if (rebuilt != null && await rebuilt.exists()) {
        try {
          await rebuilt.delete();
        } catch (_) {}
      }
    }

    return _downloadVerifiedAsset(
      url: release.assetUrl,
      expectedSize: release.assetSize,
      expectedSha256: release.assetSha256,
      fileName: 'eShokFix-update.apk',
      onProgress: onProgress,
      requireApkSignature: true,
    );
  }

  Future<File> _downloadVerifiedAsset({
    required String url,
    required int expectedSize,
    required String expectedSha256,
    required String fileName,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    bool requireApkSignature = false,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !_isTrustedAssetUri(uri)) {
      throw const FormatException(
        'La dirección del archivo de actualización no es válida.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    File? file;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'eShokFix-Mobile-Updater',
      );
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException(
          'No se pudo descargar el archivo de actualización (HTTP ${response.statusCode}).',
        );
      }

      final directory = await getTemporaryDirectory();
      file = File('${directory.path}/$fileName');
      if (await file.exists()) await file.delete();
      final sink = file.openWrite();
      final totalBytes = response.contentLength > 0
          ? response.contentLength
          : expectedSize;
      var receivedBytes = 0;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          onProgress?.call(receivedBytes, totalBytes);
          if (receivedBytes > expectedSize) {
            throw const FileSystemException('El archivo descargado supera el tamaño publicado.');
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      await _verifyApkFile(
        file,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
        requireApkSignature: requireApkSignature,
      );
      onProgress?.call(expectedSize, expectedSize);
      return file;
    } catch (_) {
      if (file != null && await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _verifyApkFile(
    File file, {
    required int expectedSize,
    required String expectedSha256,
    bool requireApkSignature = false,
  }) async {
    final actualSize = await file.length();
    if (actualSize != expectedSize || actualSize < 1024) {
      throw const FileSystemException('El archivo descargado está incompleto.');
    }

    if (requireApkSignature) {
      final header = await file.open();
      final magic = await header.read(4);
      await header.close();
      if (magic.length != 4 ||
          magic[0] != 0x50 ||
          magic[1] != 0x4b) {
        throw const FormatException('El archivo descargado no es un APK válido.');
      }
    }

    final digest = await sha256.bind(file.openRead()).first;
    if (digest.toString() != expectedSha256) {
      throw const FileSystemException(
        'La verificación SHA-256 del archivo descargado falló.',
      );
    }
  }

  Future<bool> canInstallPackages() async =>
      await _channel.invokeMethod<bool>('canInstallPackages') ?? false;

  Future<void> requestInstallPermission() =>
      _channel.invokeMethod<void>('requestInstallPermission');

  Future<void> install(File apk) =>
      _channel.invokeMethod<void>('installApk', {'path': apk.path});
}
,
      multiLine: true,
    ).firstMatch(body);
    final value = match?.group(1)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  /// Reads the signed release metadata. Delta metadata is optional so older
  /// releases and unsupported base versions continue to use the full APK.
  static AppUpdateRelease? parseLatestReleasePayload(
    Map<String, dynamic> payload,
  ) {
    if (payload['draft'] == true || payload['prerelease'] == true) return null;
    final assets = payload['assets'];
    if (assets is! List) {
      throw const FormatException('La publicación no contiene archivos APK.');
    }

    final tag = payload['tag_name'];
    if (tag is! String || !tag.startsWith('mobile-')) {
      throw const FormatException(
        'La publicación tiene una etiqueta de versión no válida.',
      );
    }
    final versionCode = int.tryParse(tag.substring('mobile-'.length));
    if (versionCode == null || versionCode <= 0) {
      throw FormatException(
        'La publicación tiene una etiqueta de versión no válida: $tag',
      );
    }

    Map<String, dynamic>? apkAsset;
    Map<String, dynamic>? deltaAsset;
    for (final asset in assets) {
      if (asset is! Map) continue;
      if (asset['name'] == _assetName) {
        apkAsset = Map<String, dynamic>.from(asset);
      } else if (asset['name'] == _deltaAssetName) {
        deltaAsset = Map<String, dynamic>.from(asset);
      }
    }
    if (apkAsset == null) {
      throw const FormatException(
        'La última publicación no contiene el paquete de actualización.',
      );
    }

    final url = apkAsset['browser_download_url'];
    final size = apkAsset['size'];
    final rawDigest = apkAsset['digest'];
    final uri = url is String ? Uri.tryParse(url) : null;
    final digest = rawDigest is String && rawDigest.startsWith('sha256:')
        ? rawDigest.substring('sha256:'.length).toLowerCase()
        : '';
    if (uri == null ||
        !_isTrustedAssetUri(uri) ||
        size is! num ||
        size <= 1024 ||
        size > 512 * 1024 * 1024 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException(
        'El paquete publicado tiene datos incompletos o no válidos.',
      );
    }

    final releaseBody = payload['body'] is String
        ? payload['body'] as String
        : '';
    final version = _releaseField(releaseBody, 'Version') ?? tag;

    int? deltaFromVersionCode;
    String? deltaFromApkSha256;
    String? deltaUrl;
    int? deltaSize;
    String? deltaDigest;

    final rawBaseCode = _releaseField(
      releaseBody,
      'Delta-From-Version-Code',
    );
    final rawBaseSha = _releaseField(
      releaseBody,
      'Delta-From-APK-SHA256',
    );
    final rawDeltaName = _releaseField(
      releaseBody,
      'Delta-Asset-Name',
    );
    final baseCode = rawBaseCode == null ? null : int.tryParse(rawBaseCode);
    final deltaRawUrl = deltaAsset?['browser_download_url'];
    final deltaUri = deltaRawUrl is String ? Uri.tryParse(deltaRawUrl) : null;
    final deltaRawSize = deltaAsset?['size'];
    final deltaRawDigest = deltaAsset?['digest'];
    final parsedDeltaDigest =
        deltaRawDigest is String && deltaRawDigest.startsWith('sha256:')
        ? deltaRawDigest.substring('sha256:'.length).toLowerCase()
        : '';

    if (baseCode != null &&
        baseCode > 0 &&
        baseCode < versionCode &&
        rawBaseSha != null &&
        RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(rawBaseSha) &&
        rawDeltaName == _deltaAssetName &&
        deltaUri != null &&
        _isTrustedAssetUri(deltaUri) &&
        deltaUri.path.endsWith('/$tag/$_deltaAssetName') &&
        deltaRawSize is num &&
        deltaRawSize > 0 &&
        deltaRawSize < size &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(parsedDeltaDigest)) {
      deltaFromVersionCode = baseCode;
      deltaFromApkSha256 = rawBaseSha.toLowerCase();
      deltaUrl = deltaUri.toString();
      deltaSize = deltaRawSize.toInt();
      deltaDigest = parsedDeltaDigest;
    }

    return AppUpdateRelease(
      id: tag,
      version: version,
      assetUrl: uri.toString(),
      assetSize: size.toInt(),
      versionCode: versionCode,
      assetSha256: digest,
      deltaFromVersionCode: deltaFromVersionCode,
      deltaFromApkSha256: deltaFromApkSha256,
      deltaAssetUrl: deltaUrl,
      deltaAssetSize: deltaSize,
      deltaAssetSha256: deltaDigest,
    );
  }

  Future<int> installedVersionCode() async =>
      await _channel.invokeMethod<int>('getInstalledVersionCode') ?? 0;

  Future<String?> installedApkPath() =>
      _channel.invokeMethod<String>('getInstalledApkPath');

  Future<AppUpdateRelease?> latestRelease() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(latestReleaseUri);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile-Updater');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'El servicio de actualizaciones respondió con un error (HTTP ${response.statusCode}).',
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('La respuesta de actualización no es válida.');
      }
      return parseLatestReleasePayload(decoded);
    } finally {
      client.close(force: true);
    }
  }

  /// Prefer a binary delta when the installed APK exactly matches its base.
  /// Any mismatch or patch failure safely falls back to the signed full APK.
  Future<File> download(
    AppUpdateRelease release, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final deltaUrl = release.deltaAssetUrl;
    final deltaSize = release.deltaAssetSize;
    final deltaDigest = release.deltaAssetSha256;
    if (release.hasDelta &&
        deltaUrl != null &&
        deltaSize != null &&
        deltaDigest != null) {
      File? patch;
      File? rebuilt;
      try {
        final installedCode = await installedVersionCode();
        final installedPath = await installedApkPath();
        if (installedCode == release.deltaFromVersionCode &&
            installedPath != null &&
            installedPath.isNotEmpty) {
          final baseFile = File(installedPath);
          if (await baseFile.exists()) {
            final baseDigest = await sha256.bind(baseFile.openRead()).first;
            if (baseDigest.toString() == release.deltaFromApkSha256) {
              patch = await _downloadVerifiedAsset(
                url: deltaUrl,
                expectedSize: deltaSize,
                expectedSha256: deltaDigest,
                fileName: 'eShokFix-update.bsdiff',
                onProgress: onProgress,
              );
              final directory = await getTemporaryDirectory();
              rebuilt = File('${directory.path}/eShokFix-update-delta.apk');
              if (await rebuilt.exists()) await rebuilt.delete();
              await Bsdiff40Applier.apply(
                oldFile: baseFile,
                patchFile: patch,
                outputFile: rebuilt,
              );
              await _verifyApkFile(
                rebuilt,
                expectedSize: release.assetSize,
                expectedSha256: release.assetSha256,
                requireApkSignature: true,
              );
              await patch.delete();
              return rebuilt;
            }
          }
        }
      } catch (_) {
        // A damaged, incompatible or interrupted patch never replaces the
        // full package path. The complete signed APK remains the safe fallback.
      } finally {
        if (patch != null && await patch.exists()) {
          try {
            await patch.delete();
          } catch (_) {}
        }
      }
      if (rebuilt != null && await rebuilt.exists()) {
        try {
          await rebuilt.delete();
        } catch (_) {}
      }
    }

    return _downloadVerifiedAsset(
      url: release.assetUrl,
      expectedSize: release.assetSize,
      expectedSha256: release.assetSha256,
      fileName: 'eShokFix-update.apk',
      onProgress: onProgress,
      requireApkSignature: true,
    );
  }

  Future<File> _downloadVerifiedAsset({
    required String url,
    required int expectedSize,
    required String expectedSha256,
    required String fileName,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    bool requireApkSignature = false,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !_isTrustedAssetUri(uri)) {
      throw const FormatException(
        'La dirección del archivo de actualización no es válida.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    File? file;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'eShokFix-Mobile-Updater',
      );
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException(
          'No se pudo descargar el archivo de actualización (HTTP ${response.statusCode}).',
        );
      }

      final directory = await getTemporaryDirectory();
      file = File('${directory.path}/$fileName');
      if (await file.exists()) await file.delete();
      final sink = file.openWrite();
      final totalBytes = response.contentLength > 0
          ? response.contentLength
          : expectedSize;
      var receivedBytes = 0;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          onProgress?.call(receivedBytes, totalBytes);
          if (receivedBytes > expectedSize) {
            throw const FileSystemException('El archivo descargado supera el tamaño publicado.');
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      await _verifyApkFile(
        file,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
        requireApkSignature: requireApkSignature,
      );
      onProgress?.call(expectedSize, expectedSize);
      return file;
    } catch (_) {
      if (file != null && await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _verifyApkFile(
    File file, {
    required int expectedSize,
    required String expectedSha256,
    bool requireApkSignature = false,
  }) async {
    final actualSize = await file.length();
    if (actualSize != expectedSize || actualSize < 1024) {
      throw const FileSystemException('El archivo descargado está incompleto.');
    }

    if (requireApkSignature) {
      final header = await file.open();
      final magic = await header.read(4);
      await header.close();
      if (magic.length != 4 ||
          magic[0] != 0x50 ||
          magic[1] != 0x4b) {
        throw const FormatException('El archivo descargado no es un APK válido.');
      }
    }

    final digest = await sha256.bind(file.openRead()).first;
    if (digest.toString() != expectedSha256) {
      throw const FileSystemException(
        'La verificación SHA-256 del archivo descargado falló.',
      );
    }
  }

  Future<bool> canInstallPackages() async =>
      await _channel.invokeMethod<bool>('canInstallPackages') ?? false;

  Future<void> requestInstallPermission() =>
      _channel.invokeMethod<void>('requestInstallPermission');

  Future<void> install(File apk) =>
      _channel.invokeMethod<void>('installApk', {'path': apk.path});
}
,
      multiLine: true,
    ).firstMatch(body);
    final value = match?.group(1)?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  /// Reads the signed release metadata. Delta metadata is optional so older
  /// releases and unsupported base versions continue to use the full APK.
  static AppUpdateRelease? parseLatestReleasePayload(
    Map<String, dynamic> payload,
  ) {
    if (payload['draft'] == true || payload['prerelease'] == true) return null;
    final assets = payload['assets'];
    if (assets is! List) {
      throw const FormatException('La publicación no contiene archivos APK.');
    }

    final tag = payload['tag_name'];
    if (tag is! String || !tag.startsWith('mobile-')) {
      throw const FormatException(
        'La publicación tiene una etiqueta de versión no válida.',
      );
    }
    final versionCode = int.tryParse(tag.substring('mobile-'.length));
    if (versionCode == null || versionCode <= 0) {
      throw FormatException(
        'La publicación tiene una etiqueta de versión no válida: $tag',
      );
    }

    Map<String, dynamic>? apkAsset;
    Map<String, dynamic>? deltaAsset;
    for (final asset in assets) {
      if (asset is! Map) continue;
      if (asset['name'] == _assetName) {
        apkAsset = Map<String, dynamic>.from(asset);
      } else if (asset['name'] == _deltaAssetName) {
        deltaAsset = Map<String, dynamic>.from(asset);
      }
    }
    if (apkAsset == null) {
      throw const FormatException(
        'La última publicación no contiene el paquete de actualización.',
      );
    }

    final url = apkAsset['browser_download_url'];
    final size = apkAsset['size'];
    final rawDigest = apkAsset['digest'];
    final uri = url is String ? Uri.tryParse(url) : null;
    final digest = rawDigest is String && rawDigest.startsWith('sha256:')
        ? rawDigest.substring('sha256:'.length).toLowerCase()
        : '';
    if (uri == null ||
        !_isTrustedAssetUri(uri) ||
        size is! num ||
        size <= 1024 ||
        size > 512 * 1024 * 1024 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException(
        'El paquete publicado tiene datos incompletos o no válidos.',
      );
    }

    final releaseBody = payload['body'] is String
        ? payload['body'] as String
        : '';
    final version = _releaseField(releaseBody, 'Version') ?? tag;

    int? deltaFromVersionCode;
    String? deltaFromApkSha256;
    String? deltaUrl;
    int? deltaSize;
    String? deltaDigest;

    final rawBaseCode = _releaseField(
      releaseBody,
      'Delta-From-Version-Code',
    );
    final rawBaseSha = _releaseField(
      releaseBody,
      'Delta-From-APK-SHA256',
    );
    final rawDeltaName = _releaseField(
      releaseBody,
      'Delta-Asset-Name',
    );
    final baseCode = rawBaseCode == null ? null : int.tryParse(rawBaseCode);
    final deltaRawUrl = deltaAsset?['browser_download_url'];
    final deltaUri = deltaRawUrl is String ? Uri.tryParse(deltaRawUrl) : null;
    final deltaRawSize = deltaAsset?['size'];
    final deltaRawDigest = deltaAsset?['digest'];
    final parsedDeltaDigest =
        deltaRawDigest is String && deltaRawDigest.startsWith('sha256:')
        ? deltaRawDigest.substring('sha256:'.length).toLowerCase()
        : '';

    if (baseCode != null &&
        baseCode > 0 &&
        baseCode < versionCode &&
        rawBaseSha != null &&
        RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(rawBaseSha) &&
        rawDeltaName == _deltaAssetName &&
        deltaUri != null &&
        _isTrustedAssetUri(deltaUri) &&
        deltaUri.path.endsWith('/$tag/$_deltaAssetName') &&
        deltaRawSize is num &&
        deltaRawSize > 0 &&
        deltaRawSize < size &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(parsedDeltaDigest)) {
      deltaFromVersionCode = baseCode;
      deltaFromApkSha256 = rawBaseSha.toLowerCase();
      deltaUrl = deltaUri.toString();
      deltaSize = deltaRawSize.toInt();
      deltaDigest = parsedDeltaDigest;
    }

    return AppUpdateRelease(
      id: tag,
      version: version,
      assetUrl: uri.toString(),
      assetSize: size.toInt(),
      versionCode: versionCode,
      assetSha256: digest,
      deltaFromVersionCode: deltaFromVersionCode,
      deltaFromApkSha256: deltaFromApkSha256,
      deltaAssetUrl: deltaUrl,
      deltaAssetSize: deltaSize,
      deltaAssetSha256: deltaDigest,
    );
  }

  Future<int> installedVersionCode() async =>
      await _channel.invokeMethod<int>('getInstalledVersionCode') ?? 0;

  Future<String?> installedApkPath() =>
      _channel.invokeMethod<String>('getInstalledApkPath');

  Future<AppUpdateRelease?> latestRelease() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(latestReleaseUri);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile-Updater');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'El servicio de actualizaciones respondió con un error (HTTP ${response.statusCode}).',
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('La respuesta de actualización no es válida.');
      }
      return parseLatestReleasePayload(decoded);
    } finally {
      client.close(force: true);
    }
  }

  /// Prefer a binary delta when the installed APK exactly matches its base.
  /// Any mismatch or patch failure safely falls back to the signed full APK.
  Future<File> download(
    AppUpdateRelease release, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final deltaUrl = release.deltaAssetUrl;
    final deltaSize = release.deltaAssetSize;
    final deltaDigest = release.deltaAssetSha256;
    if (release.hasDelta &&
        deltaUrl != null &&
        deltaSize != null &&
        deltaDigest != null) {
      File? patch;
      File? rebuilt;
      try {
        final installedCode = await installedVersionCode();
        final installedPath = await installedApkPath();
        if (installedCode == release.deltaFromVersionCode &&
            installedPath != null &&
            installedPath.isNotEmpty) {
          final baseFile = File(installedPath);
          if (await baseFile.exists()) {
            final baseDigest = await sha256.bind(baseFile.openRead()).first;
            if (baseDigest.toString() == release.deltaFromApkSha256) {
              patch = await _downloadVerifiedAsset(
                url: deltaUrl,
                expectedSize: deltaSize,
                expectedSha256: deltaDigest,
                fileName: 'eShokFix-update.bsdiff',
                onProgress: onProgress,
              );
              final directory = await getTemporaryDirectory();
              rebuilt = File('${directory.path}/eShokFix-update-delta.apk');
              if (await rebuilt.exists()) await rebuilt.delete();
              await Bsdiff40Applier.apply(
                oldFile: baseFile,
                patchFile: patch,
                outputFile: rebuilt,
              );
              await _verifyApkFile(
                rebuilt,
                expectedSize: release.assetSize,
                expectedSha256: release.assetSha256,
                requireApkSignature: true,
              );
              await patch.delete();
              return rebuilt;
            }
          }
        }
      } catch (_) {
        // A damaged, incompatible or interrupted patch never replaces the
        // full package path. The complete signed APK remains the safe fallback.
      } finally {
        if (patch != null && await patch.exists()) {
          try {
            await patch.delete();
          } catch (_) {}
        }
      }
      if (rebuilt != null && await rebuilt.exists()) {
        try {
          await rebuilt.delete();
        } catch (_) {}
      }
    }

    return _downloadVerifiedAsset(
      url: release.assetUrl,
      expectedSize: release.assetSize,
      expectedSha256: release.assetSha256,
      fileName: 'eShokFix-update.apk',
      onProgress: onProgress,
      requireApkSignature: true,
    );
  }

  Future<File> _downloadVerifiedAsset({
    required String url,
    required int expectedSize,
    required String expectedSha256,
    required String fileName,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    bool requireApkSignature = false,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !_isTrustedAssetUri(uri)) {
      throw const FormatException(
        'La dirección del archivo de actualización no es válida.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    File? file;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'eShokFix-Mobile-Updater',
      );
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException(
          'No se pudo descargar el archivo de actualización (HTTP ${response.statusCode}).',
        );
      }

      final directory = await getTemporaryDirectory();
      file = File('${directory.path}/$fileName');
      if (await file.exists()) await file.delete();
      final sink = file.openWrite();
      final totalBytes = response.contentLength > 0
          ? response.contentLength
          : expectedSize;
      var receivedBytes = 0;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          onProgress?.call(receivedBytes, totalBytes);
          if (receivedBytes > expectedSize) {
            throw const FileSystemException('El archivo descargado supera el tamaño publicado.');
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      await _verifyApkFile(
        file,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
        requireApkSignature: requireApkSignature,
      );
      onProgress?.call(expectedSize, expectedSize);
      return file;
    } catch (_) {
      if (file != null && await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _verifyApkFile(
    File file, {
    required int expectedSize,
    required String expectedSha256,
    bool requireApkSignature = false,
  }) async {
    final actualSize = await file.length();
    if (actualSize != expectedSize || actualSize < 1024) {
      throw const FileSystemException('El archivo descargado está incompleto.');
    }

    if (requireApkSignature) {
      final header = await file.open();
      final magic = await header.read(4);
      await header.close();
      if (magic.length != 4 ||
          magic[0] != 0x50 ||
          magic[1] != 0x4b) {
        throw const FormatException('El archivo descargado no es un APK válido.');
      }
    }

    final digest = await sha256.bind(file.openRead()).first;
    if (digest.toString() != expectedSha256) {
      throw const FileSystemException(
        'La verificación SHA-256 del archivo descargado falló.',
      );
    }
  }

  Future<bool> canInstallPackages() async =>
      await _channel.invokeMethod<bool>('canInstallPackages') ?? false;

  Future<void> requestInstallPermission() =>
      _channel.invokeMethod<void>('requestInstallPermission');

  Future<void> install(File apk) =>
      _channel.invokeMethod<void>('installApk', {'path': apk.path});
}
