import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class AppUpdateRelease {
  const AppUpdateRelease({
    required this.id,
    required this.version,
    required this.assetUrl,
    required this.assetSize,
    required this.versionCode,
    required this.assetSha256,
  });

  final String id;
  final String version;
  final String assetUrl;
  final int assetSize;
  final int versionCode;
  final String assetSha256;
}

class AppUpdateService {
  static const MethodChannel _channel = MethodChannel(
    'com.eshokfix.mobile/app_updates',
  );
  static const String _releaseApi =
      'https://api.github.com/repos/eShokTech/eShokFixMobile/releases/latest';
  static const String _assetName = 'eShokFix-Mobile-release.apk';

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

  /// Reads the public stable GitHub Release directly. App Manager is not part
  /// of the mobile update-discovery or APK-download path.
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

    for (final asset in assets) {
      if (asset is! Map || asset['name'] != _assetName) continue;

      final url = asset['browser_download_url'];
      final size = asset['size'];
      final rawDigest = asset['digest'];
      final uri = url is String ? Uri.tryParse(url) : null;
      final digest = rawDigest is String && rawDigest.startsWith('sha256:')
          ? rawDigest.substring('sha256:'.length).toLowerCase()
          : '';
      if (uri == null ||
          !_isTrustedAssetUri(uri) ||
          size is! num ||
          size <= 1024 ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
        throw const FormatException(
          'El APK publicado tiene datos incompletos o una dirección/hash no válido.',
        );
      }

      final releaseBody = payload['body'] is String
          ? payload['body'] as String
          : '';
      final version = RegExp(
        r'Version:\\s*([^\\r\\n]+)',
        caseSensitive: false,
      ).firstMatch(releaseBody)?.group(1)?.trim();

      return AppUpdateRelease(
        id: tag,
        version: version == null || version.isEmpty ? tag : version,
        assetUrl: uri.toString(),
        assetSize: size.toInt(),
        versionCode: versionCode,
        assetSha256: digest,
      );
    }

    throw const FormatException(
      'La última publicación no contiene eShokFix-Mobile-release.apk.',
    );
  }

  Future<int> installedVersionCode() async =>
      await _channel.invokeMethod<int>('getInstalledVersionCode') ?? 0;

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
          'GitHub respondió HTTP ${response.statusCode} al consultar actualizaciones. '
          '${body.isEmpty ? '' : body}',
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('La respuesta de GitHub no es válida.');
      }
      return parseLatestReleasePayload(decoded);
    } finally {
      client.close(force: true);
    }
  }

  Future<File> download(
    AppUpdateRelease release, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final uri = Uri.tryParse(release.assetUrl);
    if (uri == null || !_isTrustedAssetUri(uri)) {
      throw const FormatException(
        'La dirección del APK no pertenece a las publicaciones oficiales de eShokFix.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'eShokFix-Mobile-Updater',
      );
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        final detail = await response.transform(utf8.decoder).join();
        throw HttpException(
          'No se pudo descargar el APK desde GitHub (HTTP ${response.statusCode}). '
          '${detail.isEmpty ? '' : detail}',
        );
      }

      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/eShokFix-update.apk');
      if (await file.exists()) await file.delete();
      final sink = file.openWrite();
      final totalBytes = response.contentLength > 0
          ? response.contentLength
          : release.assetSize;
      var receivedBytes = 0;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          onProgress?.call(receivedBytes, totalBytes);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      final actualSize = await file.length();
      if (actualSize != release.assetSize || actualSize < 1024) {
        await file.delete();
        throw const FileSystemException('El APK descargado está incompleto.');
      }

      final header = await file.open();
      final magic = await header.read(4);
      await header.close();
      if (magic.length != 4 || magic[0] != 0x50 || magic[1] != 0x4b) {
        await file.delete();
        throw const FormatException('El archivo descargado no es un APK válido.');
      }

      final digest = await sha256.bind(file.openRead()).first;
      if (digest.toString() != release.assetSha256) {
        await file.delete();
        throw const FileSystemException(
          'La verificación SHA-256 del APK falló. No se instalará el archivo.',
        );
      }
      onProgress?.call(actualSize, release.assetSize);
      return file;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> canInstallPackages() async =>
      await _channel.invokeMethod<bool>('canInstallPackages') ?? false;

  Future<void> requestInstallPermission() =>
      _channel.invokeMethod<void>('requestInstallPermission');

  Future<void> install(File apk) =>
      _channel.invokeMethod<void>('installApk', {'path': apk.path});
}
