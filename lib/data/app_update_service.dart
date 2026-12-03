import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'multibranch_license_service.dart';

typedef AppUpdateServerUrlLoader = Future<String> Function();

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
  AppUpdateService({AppUpdateServerUrlLoader? serverUrlLoader})
      : _serverUrlLoader = serverUrlLoader ?? _loadSavedServerUrl;

  static const MethodChannel _channel = MethodChannel(
    'com.eshokfix.mobile/app_updates',
  );
  static const String _latestPath = '/api/v1/apps/eshokfix/updates/latest';
  static const String _downloadPath =
      '/api/v1/apps/eshokfix/updates/latest/apk';

  final AppUpdateServerUrlLoader _serverUrlLoader;

  static Future<String> _loadSavedServerUrl() async {
    final licensing = MultibranchLicenseService.shared;
    final state = await licensing.restore();
    if (state != null && state.serverUrl.trim().isNotEmpty) {
      return state.serverUrl;
    }
    return licensing.savedServerUrl();
  }

  static Uri _baseUri(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('La dirección de App Manager no es válida.');
    }

    final host = uri.host.toLowerCase();
    final address = InternetAddress.tryParse(host);
    final loopback = host == 'localhost' || (address?.isLoopback ?? false);
    final privateIpv4 = address?.type == InternetAddressType.IPv4 &&
        _isPrivateIpv4(host);
    final localName = host.endsWith('.local');
    if (uri.scheme != 'https' &&
        !(uri.scheme == 'http' && (loopback || privateIpv4 || localName))) {
      throw const FormatException(
        'App Manager remoto debe usar HTTPS para consultar actualizaciones.',
      );
    }
    final gatewayUri = uri.scheme == 'http' && (loopback || privateIpv4 || localName) && uri.port == 8787
        ? uri.replace(port: 8788)
        : uri;
    return gatewayUri.replace(path: '', query: null, fragment: null);
  }

  static bool _isPrivateIpv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = parts.map(int.tryParse).toList();
    if (octets.any((part) => part == null || part < 0 || part > 255)) {
      return false;
    }
    final first = octets[0]!;
    final second = octets[1]!;
    return first == 10 ||
        (first == 192 && second == 168) ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 169 && second == 254);
  }

  /// Public for focused tests: update checks must use the configured PC server,
  /// never Android's own 127.0.0.1 loopback by default.
  static Uri latestEndpointFor(String serverUrl) =>
      _baseUri(serverUrl).resolve(_latestPath);

  /// Accept only the APK download path exposed by App Manager.
  static Uri downloadEndpointFor(String serverUrl, String downloadPath) {
    if (downloadPath != _downloadPath) {
      throw const FormatException(
        'App Manager devolvió una ruta de descarga no autorizada.',
      );
    }
    return _baseUri(serverUrl).resolve(_downloadPath);
  }

  Future<int> installedVersionCode() async =>
      await _channel.invokeMethod<int>('getInstalledVersionCode') ?? 0;

  Future<AppUpdateRelease> latestRelease() async {
    final serverUrl = await _serverUrlLoader();
    final endpoint = latestEndpointFor(serverUrl);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(endpoint);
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
          size is! num ||
          size <= 1024 ||
          versionCode is! num ||
          versionCode <= 0) {
        throw const FormatException(
          'App Manager devolvió metadatos de actualización incompletos.',
        );
      }
      final downloadUri = downloadEndpointFor(serverUrl, downloadPath);
      return AppUpdateRelease(
        version: version,
        assetUrl: downloadUri.toString(),
        assetSize: size.toInt(),
        versionCode: versionCode.toInt(),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<File> download(AppUpdateRelease release) async {
    final expectedUri = downloadEndpointFor(
      await _serverUrlLoader(),
      _downloadPath,
    );
    final uri = Uri.tryParse(release.assetUrl);
    if (uri == null ||
        uri.scheme != expectedUri.scheme ||
        uri.host != expectedUri.host ||
        uri.port != expectedUri.port ||
        uri.userInfo.isNotEmpty ||
        uri.path != expectedUri.path ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException(
        'La dirección de descarga no corresponde al App Manager configurado.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile-Updater');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'No se pudo descargar el APK desde App Manager (HTTP ${response.statusCode}).',
        );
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
