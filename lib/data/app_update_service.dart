import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'multibranch_license_service.dart';

class AppUpdateRelease {
  const AppUpdateRelease({
    required this.id,
    required this.version,
    required this.assetSize,
    required this.versionCode,
    required this.assetSha256,
  });

  final String id;
  final String version;
  final int assetSize;
  final int versionCode;
  final String assetSha256;
}

class AppUpdateService {
  static const MethodChannel _channel = MethodChannel(
    'com.eshokfix.mobile/app_updates',
  );
  static const String _assignedPath = '/api/v1/apps/eshokfix/updates/assigned';
  static const String _assetName = 'eShokFix-update.apk';

  static Uri assignedReleaseUri(String serverUrl) {
    final base = Uri.parse(serverUrl);
    return base.replace(path: _assignedPath, query: null, fragment: null);
  }

  static Uri assignedDownloadUri(String serverUrl, String releaseId) {
    if (!RegExp(r'^[A-Za-z0-9-]{16,64}$').hasMatch(releaseId)) {
      throw const FormatException('El identificador de la versión no es válido.');
    }
    final base = Uri.parse(serverUrl);
    return base.replace(
      path: '/api/v1/apps/eshokfix/updates/$releaseId/apk',
      query: null,
      fragment: null,
    );
  }

  static AppUpdateRelease? parseAssignedReleasePayload(
    Map<String, dynamic> payload,
  ) {
    if (payload['update_available'] == false) return null;
    final releaseId = payload['release_id'];
    final version = payload['version'];
    final versionCode = payload['version_code'];
    final assetSize = payload['asset_size'];
    final digest = payload['sha256'];
    final downloadPath = payload['download_url'];
    if (releaseId is! String ||
        !RegExp(r'^[A-Za-z0-9-]{16,64}$').hasMatch(releaseId) ||
        version is! String ||
        version.trim().isEmpty ||
        versionCode is! num ||
        versionCode <= 0 ||
        assetSize is! num ||
        assetSize <= 1024 ||
        digest is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest) ||
        downloadPath != '/api/v1/apps/eshokfix/updates/$releaseId/apk') {
      throw const FormatException(
        'App Manager devolvió datos incompletos para la actualización asignada.',
      );
    }
    return AppUpdateRelease(
      id: releaseId,
      version: version.trim(),
      versionCode: versionCode.toInt(),
      assetSize: assetSize.toInt(),
      assetSha256: digest.toLowerCase(),
    );
  }

  Future<int> installedVersionCode() async =>
      await _channel.invokeMethod<int>('getInstalledVersionCode') ?? 0;

  Future<AppUpdateRelease?> latestRelease() async {
    final state = await MultibranchLicenseService.shared.restore();
    if (state == null ||
        !state.signatureValid ||
        state.remoteRevoked ||
        state.licenseExpired) {
      throw const FormatException(
        'Se necesita una licencia empresarial activa para consultar actualizaciones.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(assignedReleaseUri(state.serverUrl));
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set(HttpHeaders.authorizationHeader, 'Bearer ${state.activationToken}')
        ..set('X-ESHOK-Installation-ID', state.installationId)
        ..set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile-Updater');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'App Manager respondió HTTP ${response.statusCode} al consultar la versión asignada.',
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('App Manager devolvió una respuesta no válida.');
      }
      return parseAssignedReleasePayload(decoded);
    } finally {
      client.close(force: true);
    }
  }

  Future<File> download(
    AppUpdateRelease release, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final state = await MultibranchLicenseService.shared.restore();
    if (state == null ||
        !state.signatureValid ||
        state.remoteRevoked ||
        state.licenseExpired) {
      throw const FormatException(
        'La licencia empresarial debe estar activa para descargar esta actualización.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final uri = assignedDownloadUri(state.serverUrl, release.id);
      final request = await client.getUrl(uri);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.android.package-archive')
        ..set(HttpHeaders.authorizationHeader, 'Bearer ${state.activationToken}')
        ..set('X-ESHOK-Installation-ID', state.installationId)
        ..set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile-Updater');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        final detail = await response.transform(utf8.decoder).join();
        throw HttpException(
          'App Manager respondió HTTP ${response.statusCode} al descargar el APK. '
          '${detail.isEmpty ? '' : detail}',
        );
      }

      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/$_assetName');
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
