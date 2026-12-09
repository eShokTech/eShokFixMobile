import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

typedef AppUpdateServerUrlLoader = Future<String?> Function();

class AppUpdateRelease {
  const AppUpdateRelease({required this.version, required this.versionCode, required this.downloadUrl, required this.assetSize});
  final String version;
  final int versionCode;
  final Uri downloadUrl;
  final int assetSize;
}

class AppUpdateService {
  AppUpdateService({required AppUpdateServerUrlLoader serverUrlLoader}) : _serverUrlLoader = serverUrlLoader;
  static const MethodChannel _channel = MethodChannel('com.eshokfix.mobile/app_updates');
  static const String _latestPath = '/api/v1/apps/eshokfix/updates/latest';
  static const String _downloadPath = '/api/v1/apps/eshokfix/updates/latest/apk';
  final AppUpdateServerUrlLoader _serverUrlLoader;

  static Uri _baseUri(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty || uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('La URL de App Manager no es válida.');
    }
    final host = uri.host.toLowerCase();
    final ip = InternetAddress.tryParse(host);
    final loopback = host == 'localhost' || (ip?.isLoopback ?? false);
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && loopback)) {
      throw const FormatException('Las actualizaciones remotas requieren HTTPS.');
    }
    return uri.replace(path: '', query: null, fragment: null);
  }

  static Uri latestEndpointFor(String serverUrl) => _baseUri(serverUrl).resolve(_latestPath);
  static Uri downloadEndpointFor(String serverUrl, String path) {
    if (path != _downloadPath) throw const FormatException('Ruta de descarga no autorizada.');
    return _baseUri(serverUrl).resolve(_downloadPath);
  }

  Future<String> _serverUrl() async {
    final value = await _serverUrlLoader();
    if (value == null || value.trim().isEmpty) throw const FormatException('Primero guarda la URL de App Manager.');
    return value;
  }

  Future<int> installedVersionCode() async => await _channel.invokeMethod<int>('getInstalledVersionCode') ?? 0;
  Future<bool> canInstallPackages() async => await _channel.invokeMethod<bool>('canInstallPackages') ?? false;
  Future<void> requestInstallPermission() => _channel.invokeMethod<void>('requestInstallPermission');
  Future<void> installApk(File apk) => _channel.invokeMethod<void>('installApk', {'path': apk.path});

  Future<AppUpdateRelease> checkLatest() async {
    final base = await _serverUrl();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(latestEndpointFor(base));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) throw HttpException('App Manager respondió HTTP ${response.statusCode}.');
      final payload = jsonDecode(body);
      if (payload is! Map<String, dynamic>) throw const FormatException('Manifiesto inválido.');
      final version = payload['version'], code = payload['version_code'], path = payload['download_url'], size = payload['asset_size'];
      if (version is! String || code is! num || path is! String || size is! num || code <= 0 || size <= 1024) {
        throw const FormatException('App Manager devolvió metadatos incompletos.');
      }
      return AppUpdateRelease(version: version, versionCode: code.toInt(),
        downloadUrl: downloadEndpointFor(base, path), assetSize: size.toInt());
    } finally { client.close(force: true); }
  }

  Future<File> download(AppUpdateRelease release) async {
    final expected = downloadEndpointFor(await _serverUrl(), _downloadPath);
    if (release.downloadUrl != expected) throw const FormatException('El enlace no corresponde al servidor guardado.');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    try {
      final response = await (await client.getUrl(expected)).close();
      if (response.statusCode != HttpStatus.ok) throw HttpException('Falló la descarga (HTTP ${response.statusCode}).');
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/eshokfix-update.apk');
      if (await file.exists()) await file.delete();
      final sink = file.openWrite();
      await response.pipe(sink);
      if (await file.length() != release.assetSize || await file.length() <= 1024) {
        await file.delete(); throw const FileSystemException('APK incompleto.');
      }
      final handle = await file.open();
      final header = await handle.read(4);
      await handle.close();
      if (header.length != 4 || header[0] != 0x50 || header[1] != 0x4b) {
        await file.delete(); throw const FormatException('El archivo no es un APK válido.');
      }
      return file;
    } finally { client.close(force: true); }
  }
}
