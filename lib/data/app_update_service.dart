import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class AppUpdateRelease {
  const AppUpdateRelease({
    required this.version,
    required this.assetUrl,
    required this.assetSize,
    required this.versionCode,
  });

  final String version;
  final String assetUrl;
  final int assetSize;
  final int versionCode;
}

class AppUpdateService {
  static const MethodChannel _channel = MethodChannel(
    'com.eshokfix.mobile/app_updates',
  );
  static const String _releaseApi =
      'http://127.0.0.1:8787/api/v1/apps/eshokfix/updates/latest';

  Future<int> installedVersionCode() async =>
      await _channel.invokeMethod<int>('getInstalledVersionCode') ?? 0;

  Future<AppUpdateRelease> latestRelease() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(Uri.parse(_releaseApi));
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile-Updater');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        final detail = await response.transform(utf8.decoder).join();
        throw HttpException(
          'App Manager respondió HTTP ${response.statusCode} al consultar actualizaciones. '
          '${detail.isEmpty ? '' : detail}',
        );
      }
      final payload = jsonDecode(await response.transform(utf8.decoder).join());
      if (payload is! Map<String, dynamic>) {
        throw const FormatException('La respuesta de actualización no es válida.');
      }
      final version = payload['version'];
      final downloadPath = payload['download_url'];
      final size = payload['asset_size'];
      final versionCode = payload['version_code'];
      if (version is! String ||
          downloadPath is! String ||
          !downloadPath.startsWith('/api/v1/apps/eshokfix/updates/') ||
          size is! num ||
          size <= 1024 ||
          versionCode is! num ||
          versionCode <= 0) {
        throw const FormatException('App Manager devolvió metadatos de actualización incompletos.');
      }
      return AppUpdateRelease(
        version: version,
        assetUrl: Uri.parse(_releaseApi).resolve(downloadPath).toString(),
        assetSize: size.toInt(),
        versionCode: versionCode.toInt(),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<File> download(AppUpdateRelease release) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    try {
      final uri = Uri.parse(release.assetUrl);
      if (uri.scheme != 'http' ||
          uri.host != '127.0.0.1' ||
          uri.port != 8787 ||
          !uri.path.startsWith('/api/v1/apps/eshokfix/updates/')) {
        throw const FormatException('La dirección de descarga no pertenece a App Manager.');
      }
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile-Updater');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('No se pudo descargar el APK desde App Manager (HTTP ${response.statusCode}).');
      }
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/eShokFix-update.apk');
      if (await file.exists()) await file.delete();
      final sink = file.openWrite();
      await response.pipe(sink);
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
