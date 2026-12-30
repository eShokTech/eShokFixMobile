import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

class PrinterBridgeDownloadService {
  static const String _releaseApi =
      'https://api.github.com/repos/eShokTech/eShokFixMobile/releases/tags/printer-bridge-latest';
  static const String _assetName = 'eShokFix-printer-bridge-win-x64.zip';
  static const String _assetPath =
      '/eShokTech/eShokFixMobile/releases/download/printer-bridge-latest/eShokFix-printer-bridge-win-x64.zip';

  Future<File> download({
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..maxConnectionsPerHost = 2;

    try {
      final metadataRequest = await client.getUrl(Uri.parse(_releaseApi));
      metadataRequest.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile');
      final metadataResponse = await metadataRequest.close();
      if (metadataResponse.statusCode != HttpStatus.ok) {
        await metadataResponse.drain<void>();
        throw const HttpException('No se pudo consultar la versión del instalador.');
      }
      final metadataText = await metadataResponse.transform(utf8.decoder).join();
      final decoded = jsonDecode(metadataText);
      if (decoded is! Map<String, dynamic> || decoded['draft'] == true) {
        throw const FormatException('La información del instalador no es válida.');
      }

      final assets = decoded['assets'];
      if (assets is! List) {
        throw const FormatException('No se encontró el instalador de Printer Bridge.');
      }
      Map<String, dynamic>? asset;
      for (final candidate in assets) {
        if (candidate is Map && candidate['name'] == _assetName) {
          asset = Map<String, dynamic>.from(candidate);
          break;
        }
      }
      if (asset == null) {
        throw const FormatException('El instalador de Printer Bridge todavía no está disponible.');
      }

      final url = asset['browser_download_url'];
      final uri = url is String ? Uri.tryParse(url) : null;
      final size = asset['size'];
      final rawDigest = asset['digest'];
      final digest = rawDigest is String && rawDigest.startsWith('sha256:')
          ? rawDigest.substring('sha256:'.length).toLowerCase()
          : '';
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'github.com' ||
          uri.path != _assetPath ||
          uri.hasQuery ||
          uri.hasFragment ||
          size is! num ||
          size <= 1024 ||
          size > 250 * 1024 * 1024 ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
        throw const FormatException('El instalador publicado no superó la validación.');
      }

      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'eShokFix-Mobile');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw const HttpException('No se pudo descargar el instalador.');
      }

      final directory = await getTemporaryDirectory();
      final file = File('\${directory.path}/eShokFix-printer-bridge-download.zip');
      if (await file.exists()) await file.delete();
      final sink = file.openWrite();
      var received = 0;
      try {
        await for (final chunk in response) {
          received += chunk.length;
          if (received > size.toInt()) {
            throw const FileSystemException('El instalador recibido supera el tamaño publicado.');
          }
          sink.add(chunk);
          onProgress?.call(received, size.toInt());
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (received != size.toInt() || await file.length() != size.toInt()) {
        await file.delete();
        throw const FileSystemException('La descarga del instalador está incompleta.');
      }
      final actualDigest = await sha256.bind(file.openRead()).first;
      if (actualDigest.toString() != digest) {
        await file.delete();
        throw const FileSystemException('La verificación del instalador falló.');
      }
      onProgress?.call(received, size.toInt());
      return file;
    } catch (error) {
      if (error is FormatException || error is HttpException ||
          error is FileSystemException) {
        rethrow;
      }
      throw const HttpException('No se pudo descargar Printer Bridge. Comprueba tu conexión e inténtalo de nuevo.');
    } finally {
      client.close(force: true);
    }
  }
}
